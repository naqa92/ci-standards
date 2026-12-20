#!/usr/bin/env bash
set -euo pipefail
source "$(dirname "${BASH_SOURCE[0]}")/../static/lib.sh"

name=argocd-diff-preview
case "${1:-repo-credentials}" in
  repo-credentials) ;;
  *) echo "Usage : $0 repo-credentials" >&2; exit 2 ;;
esac
[ -f ".github/workflows/$name.yml" ] || { err "repo-credentials : workflow $name absent"; exit "$fail"; }

tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
mkdir "$tmp/bin"

# Le contrat du conteneur est celui de docs/getting-started/github-actions-workflow.md au tag v0.2.20.
cat > "$tmp/bin/docker" <<'DOCKER'
#!/usr/bin/env bash
set -euo pipefail
[ "$1" = run ]
image=dagandersen/argocd-diff-preview:v0.2.20@sha256:856e34d30b02509adabd24f05af1a12e7e66c561dbb0807f8346e9b3aea3b795
for arg in "$@"; do
  case "$arg" in
    "$image") touch "$DOCKER_WITNESS/rendered" ;;
    *:/secrets|*:/secrets:ro)
      directory=${arg%%:/secrets*}
      yq ea -o=json '.' "$directory"/*.y*ml | jq -s '.' > "$DOCKER_WITNESS/credentials.json"
      ;;
    *:/output|*:/output:rw)
      directory=${arg%%:/output*}
      mkdir -p "$directory"
      printf '# Argo CD Diff Preview\n\n### synthetic-application\n' > "$directory/diff.md"
      ;;
  esac
done
DOCKER
chmod +x "$tmp/bin/docker"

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
done

exit "$fail"
