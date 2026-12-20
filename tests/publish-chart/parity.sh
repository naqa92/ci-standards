#!/usr/bin/env bash
# Rejoue les étapes Helm livrées sur un dépôt jetable, avec le réseau OCI intercepté à la frontière Helm.
set -euo pipefail
source "$(dirname "${BASH_SOURCE[0]}")/../static/lib.sh"

workflow=.github/workflows/publish-chart.yml
[ -f "$workflow" ] || { err "parité chart : $workflow absent"; exit "$fail"; }

steps=$(yq -o=json -I=0 '
  [.jobs[] | . as $job | .steps[] |
    select((.run // "") | test("helm[[:space:]]+(lint|package|push|registry)")) |
    .env = (.env // {} | (. as $step | ($job.env // {}) * $step))]
' "$workflow")
[ "$steps" != '[]' ] || { err "parité chart : aucune étape Helm à rejouer"; exit "$fail"; }
REAL_HELM=$(command -v helm) || { err "parité chart : Helm est requis dans le PATH"; exit "$fail"; }
export REAL_HELM

work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
repo=$work/repo
mkdir -p "$repo/tests/fixtures" "$work/bin"
cp -R tests/fixtures/chart "$repo/tests/fixtures/"
git -C "$repo" init -q
git -C "$repo" add tests
git -C "$repo" -c user.name='Chart fixture' -c user.email=fixture@example.invalid commit -qm 'Chart fixtures'
initial_head=$(git -C "$repo" rev-parse HEAD)

# Syntaxe de la frontière OCI : https://helm.sh/docs/topics/registries/.
cat > "$work/bin/helm" <<'HELM'
#!/usr/bin/env bash
set -euo pipefail
case "$*" in
  'registry login ghcr.io'|'registry login ghcr.io '*) printf 'Login Succeeded\n' ;;
  'push '*)
    printf '%s\t%s\t%s\t%s\n' \
      "$("$REAL_HELM" show chart "$2" | yq '.name')" \
      "$("$REAL_HELM" show chart "$2" | yq '.version')" \
      "$("$REAL_HELM" show chart "$2" | yq '.appVersion')" "$3" >> "$OCI_PUSHES" ;;
  lint\ *)
    if "$REAL_HELM" "$@"; then exit 0; else status=$?; fi
    printf '%s\n' "$status" >> "$LINT_FAILURES"
    exit "$status" ;;
  package\ *|show\ *|version*) exec "$REAL_HELM" "$@" ;;
  *) printf 'Commande Helm inattendue : %s\n' "$1" >&2; exit 1 ;;
esac
HELM
chmod +x "$work/bin/helm"

replay() (
  cd "$repo"
  export PATH="$work/bin:$PATH" GITHUB_WORKSPACE="$repo" RUNNER_TEMP="$work"
  export GITHUB_EVENT_NAME="$1" GITHUB_REF="$2" GITHUB_REPOSITORY_OWNER=Fixture-Owner
  export GITHUB_REPOSITORY=Fixture-Owner/example GITHUB_ACTOR=fixture
  export GH_TOKEN=fixture-token GITHUB_TOKEN=fixture-token HELM_REGISTRY_CONFIG="$work/registry.json"
  export OCI_PUSHES="$work/pushes" LINT_FAILURES="$work/lint-failures" GITHUB_OUTPUT="$work/output"
  local steps_with_inputs step run
  local -a step_env
  steps_with_inputs=$(jq -c --arg charts "$3" --arg push "$4" '
    {charts: $charts, push: $push, version: "2.3.4",
     "github.repository_owner": "Fixture-Owner", "github.actor": "fixture",
     "github.token": "fixture-token", "secrets.GITHUB_TOKEN": "fixture-token"} as $values |
    map((.env // {}) |= with_entries(.value |= (tostring |
        gsub("\\$\\{\\{[[:space:]]*(?:inputs\\.)?(?<key>[A-Za-z0-9._-]+)[[:space:]]*\\}\\}"; $values[.key] // ""))))' <<<"$steps")
  while IFS= read -r step; do
    run=$(jq -r '.run' <<<"$step")
    mapfile -d '' -t step_env < <(jq -j '.env | to_entries[] | (.key + "=" + .value + "\u0000")' <<<"$step")
    env "${step_env[@]}" bash -eo pipefail -c "$run" || return $?
  done < <(jq -c '.[]' <<<"$steps_with_inputs")
)

valid=$'tests/fixtures/chart/api\ntests/fixtures/chart/worker'
invalid=$'tests/fixtures/chart/api\ntests/fixtures/chart/invalid'
expected=$'api\t2.3.4\t2.3.4\toci://ghcr.io/fixture-owner/charts\nworker\t2.3.4\t2.3.4\toci://ghcr.io/fixture-owner/charts'

while read -r event ref push lot verdict; do
  label="$event $ref push=$push $lot"
  : > "$work/pushes"
  : > "$work/lint-failures"
  : > "$work/output"
  got=success
  if [ "$lot" = invalid ]; then charts=$invalid; else charts=$valid; fi
  replay "$event" "$ref" "$charts" "$push" >"$work/log" 2>&1 || got=failure
  if [ "$got" != "$verdict" ]; then
    cat "$work/log" >&2
    err "$label : résultat $got, attendu $verdict"
  fi
  if [ "$lot" = invalid ]; then
    [ -s "$work/lint-failures" ] || err "$label : Helm lint n'a pas refusé le chart invalide"
  fi
  if [ "$label" = 'push refs/heads/main push=true valid' ]; then
    [ "$(sort "$work/pushes")" = "$expected" ] || err "$label : archives, versions ou destination OCI inattendues"
  else
    [ ! -s "$work/pushes" ] || err "$label : le lot déclenche une publication OCI"
  fi
  [ "$(git -C "$repo" rev-parse HEAD)" = "$initial_head" ] || err "$label : le workflow a créé un commit"
  [ -z "$(git -C "$repo" status --porcelain -- tests/fixtures/chart)" ] || err "$label : les sources des charts ont changé"
done <<'CASES'
push refs/heads/main true valid success
pull_request refs/pull/42/merge true valid success
issue_comment refs/heads/main true valid success
push refs/heads/feature true valid success
push refs/heads/main false valid success
push refs/heads/main true invalid failure
CASES

exit "$fail"
