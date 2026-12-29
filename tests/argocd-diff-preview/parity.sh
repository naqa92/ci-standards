#!/usr/bin/env bash
set -euo pipefail
source "$(dirname "${BASH_SOURCE[0]}")/../static/lib.sh"

name=argocd-diff-preview
case "${1:-repo-credentials}" in
  repo-credentials|push-no-comment|publish-revision|render-comparison|artifact-scope|enable-helm) ;;
  *) echo "Usage : $0 {repo-credentials|push-no-comment|publish-revision|render-comparison|artifact-scope|enable-helm}" >&2; exit 2 ;;
esac
[ -f ".github/workflows/$name.yml" ] || { err "${1:-repo-credentials} : workflow $name absent"; exit "$fail"; }

if [ "${1:-}" = push-no-comment ]; then
  yq -o=json '.' ".github/workflows/$name.yml" | node --input-type=module -e '
    import { readFileSync } from "node:fs";
    import { expressions } from "./tests/checks/expressions.mjs";

    const workflow = JSON.parse(readFileSync(0, "utf8"));
    const github = {
      event_name: "push",
      ref: "refs/heads/main",
      repository: "naqa92/ci-standards",
      event: { repository: { private: false } },
    };
    const { evaluate } = expressions({}, {}, github);
    const jobs = Object.entries(workflow.jobs);
    const writers = jobs.filter(([, job]) =>
      Object.values(job.permissions ?? workflow.permissions ?? {}).includes("write") ||
      (job.permissions ?? workflow.permissions) === "write-all");
    if (writers.length === 0) throw new Error("push-no-comment : aucun job de publication à éprouver");
    for (const [name, job] of writers) {
      const condition = (job.if ?? "true").replace(/^\$\{\{\s*|\s*\}\}$/g, "");
      if (evaluate(condition)) throw new Error(`push-no-comment : le job ${name} est accessible sur main`);
    }
  '
  exit
fi

tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
mkdir "$tmp/bin"

if [ "${1:-}" = artifact-scope ]; then
  mkdir -p "$tmp/repo/.github/workflows" "$tmp/workspace"
  workflow="$tmp/repo/.github/workflows/gitops-validate.yml"
  # Copie jetable du workflow réel avec la même action d’envoi placée avant ses autres étapes.
  upload=$(yq -r '.jobs.render.steps[] | select(.id == "upload") | .uses' ".github/workflows/$name.yml")
  UPLOAD="$upload" yq '.jobs.*.steps |= [{"uses": strenv(UPLOAD)}] + .' \
    .github/workflows/gitops-validate.yml > "$workflow"
  if node tests/checks/replay.mjs "$tmp/repo" "$tmp/workspace" "$tmp" gitops-validate '{}' >"$tmp/result" 2>&1 ||
     ! grep -Fq 'Action hors rejeu : actions/upload-artifact@' "$tmp/result"; then
    err 'artifact-scope : le rejeu de gitops-validate doit refuser actions/upload-artifact'
  fi
  exit "$fail"
fi

if [ "${1:-}" = publish-revision ]; then
  # Contrat REST (pulls/get et issues/comments) et mise en forme de gh api.
  cat > "$tmp/bin/gh" <<'GH'
#!/usr/bin/env bash
set -euo pipefail
[ "$1" = api ]
shift
method=GET endpoint= filter= slurp=false silent=false
while (($#)); do
  case "$1" in
    --method|-X) method=$2; shift ;;
    --jq|-q) filter=$2; shift ;;
    --input) [ "$2" = - ]; shift ;;
    --paginate) ;;
    --slurp) slurp=true ;;
    --silent) silent=true ;;
    repos/*) endpoint=${1%%\?*} ;;
    *) exit 2 ;;
  esac
  shift
done
case "$method $endpoint" in
  "GET repos/naqa92/ci-standards/pulls/42")
    response=$(jq -nc --arg sha "$CURRENT_HEAD" '{head:{sha:$sha}}')
    ;;
  "GET repos/naqa92/ci-standards/issues/42/comments")
    response='[{"id":7,"user":{"login":"other","type":"User"},"body":"<!-- argocd-diff-preview -->\nThird-party comment"}]'
    if [ "$COMMENT_EXISTS" = true ]; then
      response=$(jq -c '. + [{"id":13,"user":{"login":"github-actions[bot]","type":"Bot"},
        "body":"<!-- argocd-diff-preview -->\nEarlier diff"}]' <<<"$response")
    fi
    if $slurp; then response=$(jq -c '[.]' <<<"$response"); fi
    ;;
  "POST repos/naqa92/ci-standards/issues/42/comments"|"PATCH repos/naqa92/ci-standards/issues/comments/"*)
    jq -ce --arg method "$method" --arg endpoint "$endpoint" \
      '{method:$method,endpoint:$endpoint,body:.body}' >>"$GH_WITNESS"
    response='{"id":13}'
    ;;
  *) exit 2 ;;
esac
if $silent; then exit 0; fi
if [ -n "$filter" ]; then jq -r "$filter" <<<"$response"; else printf '%s\n' "$response"; fi
GH
  chmod +x "$tmp/bin/gh"
  expected_head=bbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbb
  event=$(jq -nc --arg sha "$expected_head" '{
    token:"synthetic-write-value", event:{number:42, pull_request:{number:42,
      head:{sha:$sha,repo:{full_name:"naqa92/ci-standards"}}}}}')
  mkdir "$tmp/comment"
  printf '## Synthetic current diff\n' >"$tmp/comment/diff.md"
  for existing in false true; do
    method=POST
    endpoint=repos/naqa92/ci-standards/issues/42/comments
    if [ "$existing" = true ]; then
      method=PATCH
      endpoint=repos/naqa92/ci-standards/issues/comments/13
    fi
    for head in "$expected_head" cccccccccccccccccccccccccccccccccccccccc; do
      : >"$tmp/writes"
      result=$(PATH="$tmp/bin:$PATH" GH_WITNESS="$tmp/writes" COMMENT_EXISTS="$existing" \
        CURRENT_HEAD="$head" REPLAY_GITHUB="$event" \
        node tests/checks/replay.mjs "$PWD" "$tmp/comment" "$tmp" "$name" '{}' comment)
      [ "$(jq -r '.result' <<<"$result")" = success ] ||
        err "publish-revision : échec du job de publication ($method, tête $head)"
      if [ "$head" = "$expected_head" ]; then
        jq -es --arg method "$method" --arg endpoint "$endpoint" '
          . == [{method:$method, endpoint:$endpoint,
            body:"<!-- argocd-diff-preview -->\n\n## Synthetic current diff\n"}]
        ' "$tmp/writes" >/dev/null || err "publish-revision : $method attendu pour la tête courante"
      else
        [ ! -s "$tmp/writes" ] || err "publish-revision : une révision périmée déclenche $method"
      fi
    done
  done
  exit "$fail"
fi

# Contrat v0.2.20 : docs/getting-started/github-actions-workflow.md, cmd/options.go et Dockerfile.
cat > "$tmp/bin/docker" <<'DOCKER'
#!/usr/bin/env bash
set -euo pipefail
[ "$1" = run ]
image=dagandersen/argocd-diff-preview:v0.2.20@sha256:856e34d30b02509adabd24f05af1a12e7e66c561dbb0807f8346e9b3aea3b795
previous=
for arg in "$@"; do
  case "$previous:$arg" in
    -e:ARGOCD_CHART_VERSION=*|--env:ARGOCD_CHART_VERSION=*)
      printf '%s\n' "${arg#*=}" >> "$DOCKER_WITNESS/chart-version"
      ;;
    -e:DIFF_IGNORE=*)
      printf '%s\n' "${arg#*=}" >> "$DOCKER_WITNESS/diff-ignore"
      ;;
    -v:*:/argocd-config/values.yaml|-v:*:/argocd-config/values.yaml:*|--volume:*:/argocd-config/values.yaml|--volume:*:/argocd-config/values.yaml:*)
      values=${arg%%:/argocd-config/values.yaml*}
      path=$(realpath -e -- "$values" 2>/dev/null) || path=
      if [[ "$arg" == "$values:/argocd-config/values.yaml:ro" && -f "$path" &&
        "$path" == "$(realpath -- "$RUNNER_TEMP")/"* && "$path" != "$(realpath -- "$GITHUB_WORKSPACE")/"* ]]; then
        yq ea -o=json '.' "$path" >> "$DOCKER_WITNESS/argo-values.json"
      else
        touch "$DOCKER_WITNESS/invalid-argo-values-mount"
      fi
      ;;
  esac
  previous=$arg
  case "$arg" in
    "$image") touch "$DOCKER_WITNESS/rendered"; break ;;
    *:/secrets|*:/secrets:ro)
      directory=${arg%%:/secrets*}
      yq ea -o=json '.' "$directory"/*.y*ml | jq -s '.' > "$DOCKER_WITNESS/credentials.json"
      ;;
    *:/output|*:/output:rw)
      directory=${arg%%:/output*}
      mkdir -p "$directory"
      printf '# Argo CD Diff Preview\n\n### synthetic-application\n' > "$directory/diff.md"
      ;;
    *:/base-branch:ro) base=${arg%%:/base-branch*} ;;
    *:/target-branch:ro) target=${arg%%:/target-branch*} ;;
  esac
done
if [ -n "${DOCKER_APP:-}" ]; then
  for side in base target; do
    checkout=${!side}
    application="$checkout/$DOCKER_APP"
    [ -f "$application" ] || continue
    source=$(yq '.spec.source.path' "$application")
    # La fixture est dans le checkout PR, comme le dépôt source distant au ref de PR.
    yq -o=json '.data.fixture' "$target/$source/configmap.yaml" >"$DOCKER_WITNESS/$side.json"
  done
fi
DOCKER
chmod +x "$tmp/bin/docker"

if [ "${1:-}" = enable-helm ]; then
  event='{"server_url":"https://github.com","event":{"repository":{"private":false},
    "pull_request":{"base":{"sha":"aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa"}}}}'
  for enable in true false; do
    workspace="$tmp/$enable"
    mkdir "$workspace"
    inputs=$(jq -nc --argjson enable "$enable" '{"enable-helm":$enable}')
    result=$(PATH="$tmp/bin:$PATH" DOCKER_WITNESS="$workspace" REPLAY_GITHUB="$event" \
      node tests/checks/replay.mjs "$PWD" "$workspace" "$tmp" "$name" "$inputs")
    [[ $(jq -r '.result' <<<"$result") == success && -f "$workspace/rendered" &&
      -f "$workspace/argo-values.json" && ! -e "$workspace/invalid-argo-values-mount" ]] ||
      { err "enable-helm=$enable : le conteneur ne reçoit pas les valeurs éphémères en lecture seule"; continue; }
    jq -es --argjson enable "$enable" '
      . == [{redis:{image:{repository:"docker.io/library/redis"}}}
        + (if $enable then {configs:{cm:{"kustomize.buildOptions":"--enable-helm"}}} else {} end)]
    ' "$workspace/argo-values.json" >/dev/null ||
      err "enable-helm=$enable : les valeurs Argo CD transmises au conteneur ne correspondent pas à l’option"
  done
  exit "$fail"
fi

if [ "${1:-}" = render-comparison ]; then
  fixture=tests/fixtures/argocd-diff-preview
  event='{"server_url":"https://github.com","event":{"repository":{"private":false},
    "pull_request":{"base":{"sha":"aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa"}}}}'
  for state in first second; do
    workspace="$tmp/$state"
    mkdir -p "$workspace/base-branch" "$workspace/target-branch/$fixture"
    cp -R "$fixture/$state" "$workspace/target-branch/$fixture/"
    if [ "$state" = first ]; then
      mkdir -p "$workspace/base-branch/$fixture"
      cp -R "$fixture/first" "$workspace/base-branch/$fixture/"
    fi
    filter=$(yq ".jobs.preview-synthetic-$state.with.file-regex" .github/workflows/self-test-argocd-diff-preview.yml)
    inputs=$(jq -nc --arg regex "$filter" '{"file-regex":$regex}')
    result=$(PATH="$tmp/bin:$PATH" DOCKER_APP="$fixture/$state/application.yaml" \
      DOCKER_WITNESS="$workspace" REPLAY_GITHUB="$event" \
      node tests/checks/replay.mjs "$PWD" "$workspace" "$tmp" "$name" "$inputs")
    [ "$(jq -r '.result' <<<"$result")" = success ] || err "render-comparison : échec du rendu $state"
    jq -e --arg value "rendered-value-$state" '. == $value' "$workspace/target.json" >/dev/null ||
      err "render-comparison : valeur cible $state absente"
    if [ "$state" = first ]; then
      [ ! -f "$workspace/base.json" ] || err 'render-comparison : le premier appel doit présenter un ajout'
    else
      { [ -f "$workspace/base.json" ] && jq -e '. == "rendered-value-before"' "$workspace/base.json" >/dev/null; } ||
        err 'render-comparison : le second appel ne transmet pas la valeur antérieure au conteneur'
    fi
  done
  exit "$fail"
fi

for private in false true; do
  workspace="$tmp/$private"
  mkdir "$workspace"
  event=$(jq -nc --argjson private "$private" '{
    token: "synthetic-read-value", server_url: "https://github.com",
    head_ref: "synthetic-change", base_ref: "main", event: {
      number: 42, repository: {private: $private},
      pull_request: {number: 42, base: {ref: "main", sha: "aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa"},
        head: {ref: "synthetic-change", sha: "bbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbb"}}
    }
  }')
  result=$(PATH="$tmp/bin:$PATH" DOCKER_WITNESS="$workspace" REPLAY_GITHUB="$event" \
    node tests/checks/replay.mjs "$PWD" "$workspace" "$tmp" "$name" '{}')
  [ "$(jq -r '.result' <<<"$result")" = success ] || err "repo-credentials : le rendu a échoué (private=$private)"
  [ -f "$workspace/rendered" ] || err "repo-credentials : image épinglée jamais exécutée (private=$private)"
  if [ "$private" = true ]; then
    if [ ! -s "$workspace/credentials.json" ] || ! jq -e 'any(.[]; .apiVersion == "v1" and .kind == "Secret"
      and .metadata.namespace == "argocd" and .metadata.labels."argocd.argoproj.io/secret-type" == "repo-creds"
      and .stringData.url == "https://github.com/naqa92/ci-standards"
      and (.stringData.username | type == "string" and length > 0) and .stringData.password == "synthetic-read-value")' \
      "$workspace/credentials.json" >/dev/null; then
      err "repo-credentials : le conteneur ne reçoit pas les identifiants du dépôt privé"
    fi
  else
    [ ! -e "$workspace/credentials.json" ] || err "repo-credentials : le conteneur public reçoit des identifiants"
  fi
  { [ -f "$workspace/chart-version" ] && [ "$(cat "$workspace/chart-version")" = 10.20.12 ]; } ||
    err "repo-credentials : ARGOCD_CHART_VERSION=10.20.12 absent ou différent (private=$private)"
  if [ ! -f "$workspace/argo-values.json" ] || [ -e "$workspace/invalid-argo-values-mount" ]; then
    err "repo-credentials : montage du fichier temporaire sur /argocd-config/values.yaml en lecture seule absent ou invalide (private=$private)"
  elif ! jq -es '. == [{redis:{image:{repository:"docker.io/library/redis"}}}]' "$workspace/argo-values.json" >/dev/null; then
    err "repo-credentials : seule la source officielle de Redis doit être surchargée (private=$private)"
  fi
done

mkdir "$tmp/override"
inputs='{"argocd-chart-version":"10.20.11","diff-ignore":"(updated at:|nonce/)"}'
result=$(PATH="$tmp/bin:$PATH" DOCKER_WITNESS="$tmp/override" REPLAY_GITHUB="$event" \
  node tests/checks/replay.mjs "$PWD" "$tmp/override" "$tmp" "$name" "$inputs")
[ "$(jq -r '.result' <<<"$result")" = success ] || err "repo-credentials : échec du rendu personnalisé"
[[ $(cat "$tmp/override/chart-version") == 10.20.11 && $(cat "$tmp/override/diff-ignore") == '(updated at:|nonce/)' ]] ||
  err "repo-credentials : options de rendu personnalisées perdues"

inputs='{"argocd-chart-version":"latest"}'
result=$(PATH="$tmp/bin:$PATH" DOCKER_WITNESS="$tmp" REPLAY_GITHUB="$event" \
  node tests/checks/replay.mjs "$PWD" "$tmp" "$tmp" "$name" "$inputs")
[[ $(jq -r '.result' <<<"$result") == failure && ! -e "$tmp/rendered" ]] ||
  err "repo-credentials : une version flottante doit échouer avant Docker"

exit "$fail"
