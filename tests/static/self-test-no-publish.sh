#!/usr/bin/env bash
# self-test-<bloc>.yml : ensemble, ils appellent chaque reusable workflow testable par `$/.github/workflows/<nom>.yml`, sans rien publier.
# À exécuter depuis la racine du repo : devbox run -- bash tests/static/self-test-no-publish.sh
set -euo pipefail
source "$(dirname "${BASH_SOURCE[0]}")/lib.sh"

# Reusable workflows qui n'ont d'effet que sur `main` d'un appelant réel : validés statiquement, jamais appelés.
not_callable=(release update-gitops)

target=${1:-}
chart_test=.github/workflows/self-test-publish-chart.yml
node_test=.github/workflows/self-test-lint-node.yml
cloudflare_test=.github/workflows/self-test-deploy-cloudflare.yml
checks_test=.github/workflows/self-test-checks.yml
if [ -n "$target" ]; then
  selftest_files=(".github/workflows/self-test-$target.yml")
  [ -f "${selftest_files[0]}" ] || { err "${selftest_files[0]} absent"; exit "$fail"; }
fi

[ -f "${selftest_files[0]}" ] || { echo "FAIL: aucun .github/workflows/self-test-*.yml" >&2; exit 1; }
[ ! -e .github/workflows/self-test.yml ] || err ".github/workflows/self-test.yml présent : le self-test est découpé par bloc"

for f in "${selftest_files[@]}"; do
  [ "$(yq "$on_pr" "$f")" = true ] || err "$f ne se déclenche pas sur pull_request"
  [ "$(yq '.on.push.branches | contains(["main"])' "$f")" = true ] || err "$f ne se déclenche pas sur push de main"
  [ "$(yq '.on | keys | length' "$f")" = 2 ] || err "$f a d'autres déclencheurs que pull_request et push"
  [ "$(yq '.permissions.contents' "$f")" = read ] || err "$f : permissions de premier niveau : contents: read attendu"
  [ "$(yq '.permissions | length' "$f")" = 1 ] || err "$f : permissions de premier niveau : contents: read seul attendu"
done

argo_test=.github/workflows/self-test-argocd-diff-preview.yml
if [[ -f "$argo_test" && ( -z "$target" || "$target" = argocd-diff-preview ) ]]; then
  yq -o=json '.' "$argo_test" | jq -e '
    [.jobs[] | select(.uses == "$/.github/workflows/argocd-diff-preview.yml")] as $calls
    | ($calls | length == 2 and ([.[].with."file-regex"] | all(type == "string" and contains("tests/fixtures/argocd-diff-preview")) and (unique | length == 2)))
      and all(.jobs[]; .secrets == null and
        if has("uses") then
          .uses == "$/.github/workflows/argocd-diff-preview.yml" and ."continue-on-error" != true and
          .permissions == {"contents":"read","pull-requests":"write"}
        else
          (.permissions // {}) as $p | all($p | to_entries[]; .value == "read")
        end)
  ' >/dev/null || err "$argo_test : deux appels synthétiques distincts sans secret, et droit de commentaire limité à ces appels, attendus"
  replay=.jobs.replay-diff-preview-push
  expect_if "$argo_test" "$replay.if" "github.repository == 'naqa92/ci-standards' && github.event_name == 'push'"
  yq -o=json "$replay" "$argo_test" | jq -e '
    .permissions == {"contents":"read"} and ."continue-on-error" != true and
    any(.steps[]; ."continue-on-error" != true and .if == null and
      .run == "devbox run -- bash tests/argocd-diff-preview/parity.sh push-no-comment")
  ' >/dev/null || err "$argo_test : rejeu bloquant du push de main en lecture seule attendu"
  yq -o=json "$replay" "$argo_test" | jq -e '
    any(.steps[]; ."continue-on-error" != true and .if == null and
      .run == "devbox run -- bash tests/argocd-diff-preview/parity.sh repo-credentials")
  ' >/dev/null || err "$argo_test : rejeu bloquant des identifiants synthétiques absent du push de main"
fi
[ "$target" != argocd-diff-preview ] || exit "$fail"

st=$(mktemp)
trap 'rm -f "$st"' EXIT
selftest_merged "$st"

if [[ -f "$checks_test" && ( -z "$target" || "$target" = checks ) ]]; then
  allowed_calls='^\$/[.]github/workflows/(checks|secrets-scan|lint-python|lint-node|version|conformance)[.]yml$'
  calls=$(yq '.jobs[].uses | select(. != null)' "$checks_test")
  grep -qxF '$/.github/workflows/checks.yml' <<<"$calls" ||
    err "$checks_test : aucun appel de checks"
  if grep -qvE "$allowed_calls" <<<"$calls"; then
    err "$checks_test : appel hors des blocs de vérification"
  fi
  yq -e '[.jobs[] | select(.secrets != null)] | length == 0' "$checks_test" >/dev/null ||
    err "$checks_test : appel avec des secrets"
  yq -e '[.jobs[].permissions | .. | select(. == "write")] | length == 0' "$checks_test" >/dev/null ||
    err "$checks_test : permission en écriture"
fi
[ "$target" != checks ] || exit "$fail"

gitops_test=.github/workflows/self-test-gitops-validate.yml
if [[ -f "$gitops_test" && ( -z "$target" || "$target" = gitops-validate ) ]]; then
  calls=$(yq -o=json -I=0 '[.jobs[] | select(.uses == "$/.github/workflows/gitops-validate.yml")]' "$gitops_test")
  for fixture in raw kustomize helm; do
    jq -e --arg dir "tests/fixtures/gitops-validate/$fixture" '
      any(.[]; .with."working-directory" == $dir and ."continue-on-error" != true)
    ' <<<"$calls" >/dev/null || err "$gitops_test : aucun appel bloquant sur la fixture $fixture"
  done
  yq -e '[.jobs[] | select(.secrets != null)] | length == 0' "$gitops_test" >/dev/null ||
    err "$gitops_test : appel avec des secrets"
  yq -e '[.jobs[].permissions | .. | select(. == "write" or . == "write-all")] | length == 0' "$gitops_test" >/dev/null ||
    err "$gitops_test : permission en écriture"
  blocking_runs=$(yq '.jobs[] | select(."continue-on-error" != true) | .steps[] |
    select(."continue-on-error" != true) | .run // ""' "$gitops_test")
  for scenario in lint-config invalid-schema mixed locked-helm checkov; do
    grep -Eq "^[[:blank:]]*devbox run -- bash tests/gitops-validate/parity[.]sh ${scenario}[[:blank:]]*$" <<<"$blocking_runs" ||
      err "$gitops_test : aucun rejeu bloquant de $scenario"
  done
fi
[ "$target" != gitops-validate ] || exit "$fail"

terraform_test=.github/workflows/self-test-terraform-check.yml
if [[ -z "$target" || "$target" = terraform-check ]]; then
  [ -f "$terraform_test" ] || err "$terraform_test absent"
fi
if [[ -f "$terraform_test" && ( -z "$target" || "$target" = terraform-check ) ]]; then
  calls=$(yq -o=json -I=0 '[.jobs[] | select(.uses == "$/.github/workflows/terraform-check.yml")]' "$terraform_test")
  jq -e 'length >= 2 and all(.[]; (.with."working-directory" | startswith("tests/fixtures/terraform/")) and .secrets == null)' <<<"$calls" >/dev/null ||
    err "$terraform_test : chaque appel de terraform-check vise une fixture et ne passe aucun secret"
  jq -e 'all(.[]; .with."fail-on-findings" == false and ."continue-on-error" != true)' <<<"$calls" >/dev/null ||
    err "$terraform_test : chaque appel doit passer fail-on-findings: false, sans continue-on-error (les refus sont prouvés en local)"
  jq -e 'any(.[]; .with."working-directory" | endswith("/misconfig"))' <<<"$calls" >/dev/null ||
    err "$terraform_test : aucun appel sur la fixture misconfig"
  yq -e '[.jobs[].permissions | .. | select(. == "write")] | length == 0' "$terraform_test" >/dev/null ||
    err "$terraform_test : permission en écriture"
fi
[ "$target" != terraform-check ] || exit "$fail"

if [[ -f "$cloudflare_test" && ( -z "$target" || "$target" = deploy-cloudflare ) ]]; then
  calls=$(yq -o=json -I=0 '
    [.jobs[] | select(.uses == "$/.github/workflows/deploy-cloudflare.yml")]
  ' "$cloudflare_test")
  jq -e 'any(.[]; .with."working-directory" == "tests/fixtures/cloudflare/worker")' <<<"$calls" >/dev/null ||
    err "$cloudflare_test : aucun appel de deploy-cloudflare sur le Worker fixture"
  jq -e 'all(.[]; .with."dry-run" == true and .secrets == null and ."continue-on-error" != true)' <<<"$calls" >/dev/null ||
    err "$cloudflare_test : chaque appel doit faire un dry-run bloquant sans secret"
  for condition in $(jq -r '.[] | select(.with."working-directory" == "tests/fixtures/cloudflare/worker") | (.if // "") | @base64' <<<"$calls"); do
    condition=$(base64 -d <<<"$condition" | norm_if)
    [[ -z "$condition" || "$condition" == "github.repository == 'naqa92/ci-standards'" ]] ||
      err "$cloudflare_test : le dry-run doit être exercé sur pull_request et push de main"
  done
fi
[ "$target" != deploy-cloudflare ] || exit "$fail"

if [[ "$target" != lint-node && -f "$chart_test" ]]; then
  calls=$(yq -o=json -I=0 '
    [.jobs[] | select(.uses == "$/.github/workflows/publish-chart.yml")]
  ' "$chart_test")
  jq -e 'any(.[]; (.with.charts // "" | contains("tests/fixtures/chart/api")))' <<<"$calls" >/dev/null ||
    err "$chart_test : aucun appel de publish-chart sur le chart valide"
  jq -e 'all(.[]; .with.push == false and .secrets == null)' <<<"$calls" >/dev/null ||
    err "$chart_test : chaque appel doit désactiver la publication et omettre les secrets"
  yq -e '[.jobs[] | select(."continue-on-error" != true) | .steps[] |
    select(."continue-on-error" != true and ((.run // "") | test("tests/publish-chart/parity\\.sh")))] | length > 0' "$chart_test" >/dev/null ||
    err "$chart_test : aucun rejeu bloquant ne vérifie le refus du chart invalide"
fi

if [[ "$target" != publish-chart && -f "$node_test" ]]; then
  calls=$(yq -o=json -I=0 '
    [.jobs | to_entries[] | select(.value.uses == "$/.github/workflows/lint-node.yml")]
  ' "$node_test")
  for fixture in npm pnpm yarn npm-badformat; do
    jq -e --arg dir "tests/fixtures/lint-node/$fixture" '
      any(.[]; .value.with."working-directory" == $dir and .value.secrets == null)
    ' <<<"$calls" >/dev/null || err "$node_test : aucun appel sans secret sur la fixture $fixture"
  done

  node_jobs=$(yq -o=json "$node_test")
  for job in $(jq -r '.[].key' <<<"$calls"); do
    jq -e --arg job "$job" '
      [.jobs[] | select(."continue-on-error" != true) |
        select((.needs | if type == "string" then [.] else . // [] end) | index($job)) |
        select([.. | strings] | any(contains("needs." + $job + ".outputs.findings") or contains("needs." + $job + ".result"))) |
        .steps[] | select(."continue-on-error" != true and has("run"))] | length > 0
    ' <<<"$node_jobs" >/dev/null ||
      err "$node_test : aucun contrôle bloquant du verdict de $job"
  done
fi

[ -z "$target" ] || exit "$fail"

called=$(yq '.jobs[] | select(has("uses")) | .uses' "$st")
for f in .github/workflows/*.yml; do
  [ "$(yq "$is_call" "$f")" = true ] || continue
  name=$(basename "$f" .yml)
  skip=0; for n in "${not_callable[@]}"; do [ "$n" = "$name" ] && skip=1; done
  [ "$skip" = 1 ] && continue
  grep -qxF "\$/.github/workflows/$name.yml" <<<"$called" || err "self-test n'appelle pas $name par \$/.github/workflows/$name.yml"
done

bad=$(echo "$called" | grep -vF '$/.github/workflows/' || true)
[ -z "$bad" ] || err "appel hors self-repository (\$/.github/workflows/) : $bad"
if grep -q 'zizmor: ignore' "${selftest_files[@]}"; then err "self-test : suppression zizmor encore présente"; fi

truthy=$(yq '.jobs[] | select(has("with")) | .with | to_entries | .[] | select(.key | test("^(push|publish)")) | select(.value != false and .value != "false") | .key' "$st")
[ -z "$truthy" ] || err "input de publication non faux dans le self-test : $truthy"

# build-scan-push publie par défaut sur main : le self-test, qui tourne aussi sur push de main, passe `push: false` à chaque appel, ne lui donne
# aucun secret et n'accorde que `contents: read` et `packages: write` (que le job de publication, jamais atteint, demande).
for job in $(yq '.jobs | to_entries | .[] | select(.value.uses == "$/.github/workflows/build-scan-push.yml") | .key' "$st"); do
  [ "$(yq ".jobs.\"$job\".with.push" "$st")" = false ] || err "self-test : le job '$job' appelle build-scan-push sans push: false explicite"
  [ "$(yq ".jobs.\"$job\" | has(\"secrets\")" "$st")" = false ] || err "self-test : le job '$job' passe des secrets à build-scan-push"
  [ "$(yq ".jobs.\"$job\".permissions | keys | sort | join(\",\")" "$st")" = "contents,packages" ] || err "self-test : le job '$job' : permissions contents: read et packages: write seules attendues"
  [ "$(yq ".jobs.\"$job\".permissions.contents" "$st")" = read ] || err "self-test : le job '$job' : contents: read attendu"
done

# Un appel matriciel doit exercer les deux fixtures sur chacun des déclencheurs du self-test image.
image_test=.github/workflows/self-test-build-scan-push.yml
matrix=$(yq '.jobs[] | select(.uses == "$/.github/workflows/build-scan-push.yml") | .strategy.matrix.include // [] | .[]' "$image_test")
for fixture in clean high-cve; do
  grep -qE ":[[:space:]]+tests/fixtures/image/$fixture(/|$)" <<<"$matrix" || err "$image_test : la matrice ne construit pas la fixture $fixture"
done

# Le job qui rejoue l'identité de l'image sur le runner (build-scan-push ne s'y exécute que par son job `push`, que `push: false` saute) :
# contents: read seul, aucun login ni appel de workflow.
ident=$(yq '.jobs | to_entries | .[] | select([.value.steps[].run // ""] | join("\n") | test("tests/build-scan-push/image-identity\\.sh")) | .key' "$st")
[ "$(echo "$ident" | grep -c .)" = 1 ] || err "self-test : un job et un seul doit exécuter tests/build-scan-push/image-identity.sh"
if [ "$(echo "$ident" | grep -c .)" = 1 ]; then
  [ "$(yq ".jobs.\"$ident\".permissions | keys | join(\",\")" "$st")" = contents ] && [ "$(yq ".jobs.\"$ident\".permissions.contents" "$st")" = read ] || err "self-test : le job '$ident' : contents: read seul attendu"
  [ "$(yq ".jobs.\"$ident\" | has(\"uses\")" "$st")" = false ] || err "self-test : le job '$ident' appelle un workflow"
  [ "$(yq "[.jobs.\"$ident\".steps[] | select(((.uses // \"\") | test(\"^docker/login-action@\")) or ((.run // \"\") | test(\"docker +(login|push)\")))] | length" "$st")" = 0 ] || err "self-test : le job '$ident' se connecte à un registre ou pousse"
fi

exit "$fail"
