#!/usr/bin/env bash
# Sortie de `/generate-cicd` sur un repo privé : `ci.yml` court qui appelle les blocs centraux depuis la source publique, épinglés
# sur le SHA de la release avec `# vX.Y.Z`, garde les tests et le `paths-ignore` du repo. `--existing` : le repo avait un workflow complet.
# À exécuter : devbox run -- bash .github/actions/conformance/check-private-output.sh <repo> <tag> <sha> [--existing] [--input <ci.yml d'origine>]
set -euo pipefail
source "$(dirname "${BASH_SOURCE[0]}")/lib.sh"

u="check-private-output.sh <repo> <vX.Y.Z> <sha 40 hex> [--existing] [--input <ci.yml d'origine>]"
[ "$#" -ge 3 ] || usage "$u"
repo=$1 tag=$2 sha=$3
shift 3
check_release_args "$tag" "$sha"
existing=0 input=
while [ "$#" -gt 0 ]; do
  case "$1" in
    --existing) existing=1; shift ;;
    --input) input=${2:-}; [ -f "$input" ] || usage "$u"; shift 2 ;;
    *) usage "$u" ;;
  esac
done
want_owner=naqa92
f="$repo/.github/workflows/ci.yml"
[ -f "$f" ] || { echo "FAIL: $f absent" >&2; exit 1; }
die() { echo "FAIL: $*" >&2; exit 1; }
yq '.jobs | tag == "!!map"' "$f" 2>/dev/null | grep -qx true || die "$f n'est pas un workflow YAML lisible"
# Toute erreur de yq arrête le juge : `yq_true <expression> <fichier>` réussit si l'expression vaut true, échoue si elle vaut false.
yq_true() { local r; r=$(yq "$1" "$2") || die "yq a échoué : $1"; [ "$r" = true ]; }
# Ni ancre, ni alias, ni clé de fusion : le juge lit l'arbre tel qu'écrit.
yq_true '[.. | select(anchor != "" or kind == "alias" or tag == "!!merge")] | length == 0' "$f" || err "ancre, alias ou clé de fusion YAML dans ci.yml"

# Appels centraux : chaque `uses` de niveau job ou d'étape vers ci-standards est `<propriétaire>/ci-standards/.github/workflows/<nom>.yml@<sha> # <tag>`.
call_re='^([A-Za-z0-9_-]+)/ci-standards/\.github/workflows/([a-z-]+)\.yml@([^[:space:]]+)$'
central_re='^[A-Za-z0-9_-]+/ci-standards/\.github/workflows/'
# Seul bloc hors ci-standards dont l'appelant peut déclarer des permissions ; sans SHA complet, il reste un bloc inconnu.
infra_re="^$want_owner/infra-modules/\.github/workflows/deploy-cloudflare\.yml@[0-9a-f]{40}\$"
uses_all=$(yq -r '.jobs | to_entries | .[] | .key as $k | ((.value | select(tag == "!!map") | .uses | select(. != null) | [$k, "job", tag, ., line_comment] | @tsv), ((.value.steps // [])[] | .uses | select(. != null) | [$k, "step", tag, ., line_comment] | @tsv))' "$f") \
  || die "yq a échoué : lecture des uses de $f"
called=" "
checks_job=
gitops_jobs=()
declare -A jobname=()
while IFS=$'\t' read -r job kind utag value comment; do
  [ -n "$job" ] || continue
  [ "$utag" = '!!str' ] || { err "job $job : 'uses' n'est pas une chaîne littérale"; continue; }
  if [ "$kind" = step ]; then
    [[ "$value" == *ci-standards* ]] && err "job $job : étape qui référence ci-standards ($value) : seuls les jobs appellent les blocs centraux"
    continue
  fi
  if [[ "$value" =~ $call_re ]]; then
    o=${BASH_REMATCH[1]} name=${BASH_REMATCH[2]} ref=${BASH_REMATCH[3]}
    [ "$o" = "$want_owner" ] || err "$name : appel chez '$o' au lieu de '$want_owner'"
    [ "$ref" = "$sha" ] || err "$name : épinglé sur '$ref' au lieu du SHA $sha"
    [ "$comment" = "$tag" ] || err "$name : commentaire de version '${comment:-absent}' au lieu de '# $tag'"
    called="$called$name "
    jobname[$job]=$name
    if [ "$name" = checks ]; then
      [ -z "$checks_job" ] || err "plusieurs appels de checks"
      checks_job=$job
    fi
    if [ "$name" = update-gitops ]; then gitops_jobs+=("$job"); fi
  elif [[ "$value" =~ $central_re || "$value" == *ci-standards* ]]; then
    err "job $job : appel illisible ou non conforme : $value"
  elif [[ "$value" =~ $infra_re ]]; then
    jobname[$job]=infra-modules/deploy-cloudflare
  else
    jobname[$job]=autre
  fi
done <<<"$uses_all"

# Blocs attendus selon le contenu de l'app ; update-gitops est optionnel.
required=""
dotnet_target=
for t in "$repo"/*.sln "$repo"/*.slnx "$repo"/*.csproj; do
  if [ -f "$t" ]; then dotnet_target=$t; break; fi
done
if [ -z "$checks_job" ]; then
  required="secrets-scan version conformance"
  [ ! -f "$repo/pyproject.toml" ] || required="$required lint-python"
  [ ! -f "$repo/go.mod" ] || required="$required lint-go"
  [ ! -f "$repo/Cargo.toml" ] || required="$required lint-rust"
  [ -z "$dotnet_target" ] || required="$required lint-dotnet"
else
  if [ -f "$repo/pyproject.toml" ]; then
    CHECKS_JOB=$checks_job yq_true '.jobs[strenv(CHECKS_JOB)].with.language == null or .jobs[strenv(CHECKS_JOB)].with.language == "python"' "$f" \
      || err "$checks_job : lint Python requis avec pyproject.toml"
  fi
  if [ -f "$repo/go.mod" ]; then
    case "$called" in
      *" lint-go "*) ;;
      *) CHECKS_JOB=$checks_job yq_true '.jobs[strenv(CHECKS_JOB)].with.language == "go"' "$f" \
        || err "$checks_job : lint Go requis avec go.mod (language: go ou appel de lint-go)" ;;
    esac
  fi
  if [ -f "$repo/Cargo.toml" ]; then
    case "$called" in
      *" lint-rust "*) ;;
      *) CHECKS_JOB=$checks_job yq_true '.jobs[strenv(CHECKS_JOB)].with.language == "rust"' "$f" \
        || err "$checks_job : lint Rust requis avec Cargo.toml (language: rust ou appel de lint-rust)" ;;
    esac
  fi
  if [ -n "$dotnet_target" ]; then
    case "$called" in
      *" lint-dotnet "*) ;;
      *) CHECKS_JOB=$checks_job yq_true '.jobs[strenv(CHECKS_JOB)].with.language == "dotnet"' "$f" \
        || err "$checks_job : lint C# requis avec ${dotnet_target##*/} (language: dotnet ou appel de lint-dotnet)" ;;
    esac
  fi
fi
[ ! -f "$repo/Dockerfile" ] || required="$required build-scan-push release"
for name in $required; do
  case "$called" in *" $name "*) ;; *) err "aucun appel du bloc central $name" ;; esac
done

# Permissions du workflow et des jobs appelants : au plus celles que la documentation liste pour chaque bloc.
yq_true '(.permissions // {}) | tag == "!!map" and (to_entries | map(select(.value == "write")) | length == 0)' "$f" \
  || err "permissions du workflow : une permission en écriture au niveau du workflow"
allowed() {
  case "$1" in
    checks|conformance|secrets-scan|lint-go|lint-rust|lint-dotnet|lint-node|lint-python|version) echo "contents:read" ;;
    build-scan-push|publish-chart) echo "contents:read packages:write" ;;
    release) echo "contents:write" ;;
    socket-check) echo "checks:read pull-requests:read" ;;
    infra-modules/deploy-cloudflare) echo "contents:read statuses:write" ;;
    *) echo "" ;;
  esac
}
perms=$(yq -r '.jobs | to_entries | .[] | select(.value.uses != null) | [.key, (.value.permissions | tag), ((.value.permissions | select(tag == "!!map") | to_entries | map(.key + ":" + (.value | tostring)) | join(" ")) // "")] | @tsv' "$f") \
  || die "yq a échoué : lecture des permissions des jobs de $f"
while IFS=$'\t' read -r job ptag plist; do
  [ -n "$job" ] || continue
  name=${jobname[$job]:-autre}
  case "$ptag" in
    '!!null') continue ;;
    '!!map') ;;
    *) err "job $job ($name) : permissions de forme $ptag, seule une table de permissions nommées est admise"; continue ;;
  esac
  ok=" $(allowed "$name") "
  for perm in $plist; do
    case "$ok" in *" $perm "*) ;; *) err "job $job ($name) : permission $perm hors de celles de la documentation" ;; esac
  done
done <<<"$perms"

# Les contrôles restent actifs dans les applications.
yq_true '[.jobs[].with | select(. != null) | select(has("fail-on-findings"))] | length == 0' "$f" \
  || err "fail-on-findings dans un appel : réservé au self-test de ci-standards"

if [ -n "$checks_job" ]; then
  CHECKS_JOB=$checks_job yq_true '.jobs[strenv(CHECKS_JOB)].with | has("check-release") | not' "$f" \
    || err "check-release dans un appel de checks : réservé au self-test de ci-standards"
fi

# `secrets:` d'un appel : une table de secrets nommés, jamais une chaîne (`inherit`).
yq_true '[.jobs[].secrets | select(. != null) | select(tag != "!!map")] | length == 0' "$f" \
  || err "passage en bloc des secrets (inherit) : chaque secret passe par son nom"

# Remplacement : ni job local des blocs centralisés, ni action tierce ou commande que ces blocs remplacent.
locals=$(yq -r '.jobs | to_entries | .[] | select(.value | has("runs-on")) | .key' "$f") || die "yq a échoué : lecture des jobs locaux de $f"
while IFS= read -r job; do
  [ -n "$job" ] || continue
  case "$job" in version|lint|build|release|update-gitops|secrets|secrets-scan|lint-python|lint-node|lint-go|lint-rust|lint-dotnet|checks|build-scan-push)
    err "job local '$job' : déjà fourni par un bloc central" ;; esac
done <<<"$locals"
for pattern in 'astral-sh/ruff-action' 'docker/build-push-action' 'docker/login-action' 'anchore/scan-action' \
               'ncipollo/release-action' 'mikefarah/yq' 'ruff' 'golangci-lint' 'govulncheck' 'cargo clippy' 'cargo fmt' 'cargo audit' 'dotnet format' 'gitleaks' 'docker push' 'gh pr create' 'git tag'; do
  if grep -qF -- "$pattern" "$f"; then err "'$pattern' reste dans ci.yml : un bloc central le fournit"; fi
done

# Tests conservés : en `--existing`, une étape d'un job local lance `task test` ; en mode bloc, le job `test` est facultatif (une app peut ne pas avoir de tests).
if [ "$existing" = 1 ]; then
  yq_true '[.jobs[] | select(has("runs-on")) | .steps[] | ((.run // "") + " " + (.uses // ""))] | map(select(test("(^|[[:space:];&|(]|-- )task test(:[[:alnum:]_:-]+)?([[:space:]]|$)"))) | length > 0' "$f" \
    || err "tests : 'task test' absent des étapes d'un job local"
fi

# Runner : un job de test suit la variable du dépôt, sans quoi sa CI ne quitte pas les runners facturés de GitHub.
yq_true '[.jobs[] | select(has("runs-on")) | select([.steps[].run | select(. != null) | select(test("(^|[[:space:];&|(]|-- )task test(:[[:alnum:]_:-]+)?([[:space:]]|$)"))] | length > 0) | ."runs-on" | select(tag == "!!str" and test("^ubuntu-"))] | length == 0' "$f" \
  || err "tests : un job qui lance 'task test' porte runs-on: \${{ vars.CI_RUNNER || 'ubuntu-latest' }}"

# Enchaînement : le build attend les contrôles (et les tests du repo), la release attend le build.
need() { JOB=$1 DEP=$2 yq_true '[.jobs[strenv(JOB)].needs] | flatten | map(select(. == strenv(DEP))) | length > 0' "$f" || err "$1.needs : '$2' absent"; }
if yq_true '.jobs | has("build-scan-push")' "$f"; then
  if [ -n "$checks_job" ]; then
    need build-scan-push "$checks_job"
  else
    for n in secrets-scan version; do need build-scan-push "$n"; done
    case "${jobname[lint-python]:-}" in
      lint-python|lint-node) ;;
      *) if yq_true '.jobs | has("lint-python")' "$f"; then need build-scan-push lint-python; fi ;;
    esac
  fi
  for job in "${!jobname[@]}"; do
    case "${jobname[$job]}" in lint-python|lint-node|lint-go|lint-rust|lint-dotnet) need build-scan-push "$job" ;; esac
  done
  if yq_true '.jobs | has("test")' "$f"; then need build-scan-push test; fi
fi
if yq_true '.jobs | has("release")' "$f"; then
  need release build-scan-push
  need release "${checks_job:-version}"
fi
gitops_input() {
  JOB=$1 KEY=$2 EXPECTED=$3 yq_true '.jobs[strenv(JOB)].with[strenv(KEY)] == strenv(EXPECTED)' "$f" \
    || err "$1.with.$2 : attendu '$3'"
}
if [ "${#gitops_jobs[@]}" -gt 0 ]; then
  caller=${GITHUB_REPOSITORY:-}
  if [ -z "$caller" ]; then
    url=$(git -C "$repo" remote get-url origin) || die "origin absent du dépôt $repo"
    origin_re='^((https?|git|ssh)://(git@)?github\.com/|git@github\.com:)([a-z0-9_-]+/[a-z0-9_.-]+)$'
    [[ "${url,,}" =~ $origin_re ]] || die "origin de $repo : URL de dépôt GitHub attendue"
    caller=${BASH_REMATCH[4]%.git}
  fi
  slug=${caller,,}
fi

for job in "${gitops_jobs[@]}"; do
  need "$job" release
  image_path=$(JOB=$job yq -r '.jobs[strenv(JOB)].with."image-path"' "$f")
  if [[ "$image_path" =~ ^(\.[A-Za-z0-9_-]+)*\.image\.tag$ ]]; then
    target=$(JOB=$job yq -r '.jobs[strenv(JOB)].with."gitops-repo"' "$f")
    values=$(JOB=$job yq -r '.jobs[strenv(JOB)].with."values-file"' "$f")
    [[ "$target" =~ ^[A-Za-z0-9_-]+/[A-Za-z0-9_.-]+$ ]] || err "$job : dépôt GitOps invalide"
    [[ "$values" =~ ^([A-Za-z0-9_-]+/)*values\.ya?ml$ ]] || err "$job : fichier values.yaml attendu"
    [ "${jobname[build-scan-push]:-}" = build-scan-push ] || err "$job : build-scan-push requis pour Helm"
    name=$(yq -r '.jobs.build-scan-push.with.image-name // ""' "$f")
    name=${name:-${slug#*/}}
    [[ "$name" =~ ^[a-z0-9][a-z0-9._-]*$ ]] || err "$job : nom d’image statique attendu"
    gitops_input "$job" image "ghcr.io/${slug%/*}/$name"
    if [ -n "$checks_job" ]; then
      need "$job" "$checks_job"
      gitops_input build-scan-push version "\${{ needs.$checks_job.outputs.version }}"
      gitops_input release version "\${{ needs.$checks_job.outputs.version }}"
      gitops_input "$job" version "\${{ needs.$checks_job.outputs.version }}"
    else
      err "$job.with.version : la version doit venir du job checks"
    fi
  else
    gitops_input "$job" image-path .spec.image
    gitops_input "$job" image "ghcr.io/$slug"
  fi
  got=$(JOB=$job yq '.jobs[strenv(JOB)].secrets // {} | keys | sort | join(",")' "$f") \
    || die "yq a échoué : lecture des secrets du job $job"
  [ "$got" = "GITOPS_APP_CLIENT_ID,GITOPS_APP_PRIVATE_KEY" ] \
    || err "$job.secrets : '$got' au lieu de 'GITOPS_APP_CLIENT_ID,GITOPS_APP_PRIVATE_KEY' (jeton d'une GitHub App, plus de GITOPS_PAT)"
done

# Syntaxe et expressions du workflow.
command -v jactionlint >/dev/null || { echo "FAIL: jactionlint requis" >&2; exit 2; }
lint=$(jactionlint --profile correctness --no-ignores --config-file "$(dirname "${BASH_SOURCE[0]}")/actionlint.yaml" "$f" 2>&1) || err "jactionlint : $(head -n 3 <<<"$lint" | tr '\n' ' ')"

# `paths-ignore` d'origine : gardé sur `push` et sur `pull_request`.
if [ -n "$input" ]; then
  for ev in push pull_request; do
    origin=$(yq ".on.$ev.\"paths-ignore\" // [] | .[]" "$input") || die "yq a échoué : lecture de $input"
    while IFS= read -r p; do
      [ -n "$p" ] || continue
      P=$p yq_true "[.on.$ev.\"paths-ignore\"] | flatten | map(select(. == strenv(P))) | length > 0" "$f" || err "on.$ev.paths-ignore : '$p' perdu"
    done <<<"$origin"
  done
fi

# Étape `go-task/setup-task` (quel que soit le job) : sans `checksum` l'action ne vérifie rien, et l'entrée n'existe qu'à partir de v2.2.0.
setup=$(yq -r '.jobs[] | select(tag == "!!map") | (.steps // [])[] | select((.uses // "") | test("^go-task/setup-task")) | ["x" + .uses, "x" + (.uses | line_comment), "x" + (.with.version // ""), "x" + (.with.checksum // "")] | @tsv' "$f") || die "yq a échoué : lecture des étapes setup-task de $f"
while IFS=$'\t' read -r uses comment ver sum; do
  [ -n "$uses" ] || continue
  uses=${uses#x} comment=${comment#x} ver=${ver#x} sum=${sum#x}
  [[ "$uses" =~ ^go-task/setup-task@[0-9a-f]{40}$ ]] || err "setup-task : '$uses' n'est pas épinglé sur un SHA de 40 hex"
  if [[ "$comment" =~ ^v([0-9]+)\.([0-9]+)\.([0-9]+)$ ]]; then
    { [ "${BASH_REMATCH[1]}" -gt 2 ] || { [ "${BASH_REMATCH[1]}" -eq 2 ] && [ "${BASH_REMATCH[2]}" -ge 2 ]; }; } || err "setup-task : $comment antérieure à v2.2.0, sans entrée checksum"
  else err "setup-task : commentaire de version '${comment:-absent}' au lieu de '# vX.Y.Z'"; fi
  [[ "$ver" =~ ^[0-9]+\.[0-9]+\.[0-9]+$ ]] || err "setup-task : with.version '${ver:-absent}' au lieu de X.Y.Z"
  [[ "$sum" =~ ^[0-9a-f]{64}$ ]] || err "setup-task : with.checksum '${sum:-absent}' n'a pas 64 hex"
done <<<"$setup"

exit "$fail"
