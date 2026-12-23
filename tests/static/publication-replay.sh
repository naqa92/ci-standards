#!/usr/bin/env bash
set -euo pipefail
source "$(dirname "${BASH_SOURCE[0]}")/lib.sh"

work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
repo=$work/repo
mkdir -p "$repo" "$work/outside" "$work/home" "$work/bin"

chart=.github/workflows/publish-chart.yml
package=$(yq -r '.jobs[].steps[] | select((.run // "") | contains("helm package")) | .run' "$chart")
token=$(yq -r '.jobs[].steps[].env.GH_TOKEN | select(. != null)' "$chart" | norm_if)
[ -n "$package" ] && [ -n "$token" ]

real_helm=$(command -v helm)
# Options de connexion attestées par helm registry login --help (4.3.3).
cat >"$work/bin/helm" <<'HELM'
#!/usr/bin/env bash
set -euo pipefail
case "$1" in
  lint|package|show) exec "$REAL_HELM" "$@";;
  registry)
    [[ "$2 $3" == 'login ghcr.io' && " $* " == *' --username fixture '* && " $* " == *' --password-stdin '* ]]
    [[ $(cat) == fixture-token ]]
    printf 'login\n' >>"$TRACE" ;;
  push)
    chart=$("$REAL_HELM" show chart "$2")
    printf '%s %s %s\n' "$(yq '.version' <<<"$chart")" "$(yq '.appVersion' <<<"$chart")" "$3" >>"$TRACE" ;;
  *) exit 1;;
esac
HELM
chmod +x "$work/bin/helm"
cp -R tests/fixtures/chart/api "$repo/api"
cp -R tests/fixtures/chart/worker "$work/outside/worker"

chart_case() {
  local scenario=$1 event=$2 ref=$3 push=$4 charts=$5 want=$6 expected=$7 status=0 gh_token
  : >"$work/trace"
  gh_token=$(node -e '
    const [expression, event_name, ref, push] = process.argv.slice(1);
    const github = { event_name, ref, token: "fixture-token" };
    const inputs = { push: push === "true" };
    process.stdout.write(require("node:vm").runInNewContext(expression, { github, inputs }, { timeout: 100 }));
  ' "$token" "$event" "$ref" "$push")
  (cd "$repo" && env -i PATH="$work/bin:$PATH" HOME="$work/home" TRACE="$work/trace" REAL_HELM="$real_helm" \
    GITHUB_WORKSPACE="$repo" RUNNER_TEMP="$work" GITHUB_EVENT_NAME="$event" GITHUB_REF="$ref" \
    GITHUB_ACTOR=fixture GITHUB_REPOSITORY_OWNER=Fixture-Owner GH_TOKEN="$gh_token" PUSH="$push" \
    CHARTS="$charts" VERSION=2.3.4 bash -eo pipefail -c "$package") >"$work/result" 2>&1 || status=$?
  [[ $status == "$want" && $(cat "$work/trace") == "$expected" ]] ||
    err "publication Helm — $scenario : code $status, opérations $(cat "$work/trace")"
  if [[ -z "$expected" && $want == 0 && -n "$gh_token" ]]; then
    err "publication Helm — $scenario : jeton de publication transmis"
  fi
}

chart_case 'push sur main' push refs/heads/main true api 0 $'login\n2.3.4 2.3.4 oci://ghcr.io/fixture-owner/charts'
chart_case 'PR' pull_request refs/pull/42/merge true api 0 ''
chart_case 'push hors main' push refs/heads/feature true api 0 ''
chart_case 'publication désactivée' push refs/heads/main false api 0 ''
chart_case 'chart hors dépôt dans un lot valide' push refs/heads/main true $'api\n../outside/worker' 1 ''
chart_case 'répertoire absent dans un lot valide' push refs/heads/main true $'api\nabsent' 1 ''
chart_case 'lot vide' push refs/heads/main true '' 1 ''
exit "$fail"
