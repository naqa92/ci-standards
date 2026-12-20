#!/usr/bin/env bash
set -euo pipefail
source "$(dirname "${BASH_SOURCE[0]}")/lib.sh"

work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
repo=$work/repo
mkdir -p "$repo/worker" "$work/outside" "$work/home" "$work/bin"

deploy=.github/workflows/deploy-cloudflare.yml
chart=.github/workflows/publish-chart.yml
yq -o=json "$deploy" >"$work/workflow.json"
install=$(yq -r '.jobs[].steps[] | select((.run // "") | contains("npm ci")) | .run' "$deploy")
package=$(yq -r '.jobs[].steps[] | select((.run // "") | contains("helm package")) | .run' "$chart")
token=$(yq -r '.jobs[].steps[].env.GH_TOKEN | select(. != null)' "$chart" | norm_if)
[ -n "$install" ] && [ -n "$package" ] && [ -n "$token" ]

# npm exec refuse un paquet absent du cache avec yes=false dans .npmrc, même sous CI.
# Source : npm 11.21.3, workspaces/libnpmexec/lib/index.js (branche if (add.length)).
cat >"$work/bin/npm" <<'NPM'
#!/usr/bin/env bash
set -euo pipefail
case "$1" in
  ci) [[ -f package-lock.json ]];;
  exec)
    [[ -f pnpm-lock.yaml && " $* " == *' --frozen-lockfile '* ]]
    if grep -qx 'yes=false' .npmrc && [[ " $* " != *' --yes '* ]]; then
      printf '%s\n' 'npx canceled due to missing packages and no YES option' >&2
      exit 1
    fi;;
  *) exit 1;;
esac
printf '%s %s\n' "$1" "$PWD" >>"$TRACE"
NPM
cp tests/fixtures/cloudflare/cf "$work/bin/cf"
chmod +x "$work/bin/npm" "$work/bin/cf"

install_case() {
  local scenario=$1 dir=$2 want=$3 expected=$4 status=0
  : >"$work/trace"
  : >"$work/path"
  (cd "$dir" && timeout 2s env -i PATH="$work/bin:$PATH" HOME="$work/home" TRACE="$work/trace" \
    GITHUB_WORKSPACE="$repo" GITHUB_PATH="$work/path" bash -eo pipefail -c "$install") >"$work/result" 2>&1 || status=$?
  [[ $status == "$want" && $(cat "$work/trace") == "$expected" ]] ||
    err "installation Worker — $scenario : code $status, npm appelé dans $(cat "$work/trace")"
}

mkdir -p "$repo/node_modules/.bin" "$work/outside/node_modules/.bin"
ln -s "$work/bin/cf" "$repo/node_modules/.bin/cf"
ln -s "$work/bin/cf" "$work/outside/node_modules/.bin/cf"
touch "$repo/package-lock.json" "$work/outside/package-lock.json"
install_case 'racine jointe depuis le sous-projet' "$repo/worker" 0 "ci $repo"
install_case 'répertoire hors dépôt' "$work/outside" 1 ''
mv "$repo/node_modules/.bin/cf" "$work/unused-cf"
install_case 'dépendance cf absente' "$repo/worker" 1 "ci $repo"
mkdir -p "$repo/worker/node_modules/.bin"
mv "$work/unused-cf" "$repo/worker/node_modules/.bin/cf"
install_case 'cf installé dans le sous-projet' "$repo/worker" 0 "ci $repo"
touch "$repo/worker/package-lock.json"
install_case 'lockfile du sous-projet prioritaire' "$repo/worker" 0 "ci $repo/worker"
unlink "$repo/worker/package-lock.json"
unlink "$repo/package-lock.json"
printf '%s\n' '{"packageManager":"pnpm@12.23.0"}' >"$repo/package.json"
touch "$repo/pnpm-lock.yaml"
printf '%s\n' 'yes=false' >"$repo/.npmrc"
install_case 'Corepack absent du cache avec yes=false' "$repo/worker" 0 "exec $repo"

cf_case() {
  local scenario=$1 event=$2 ref=$3 dry=$4 version=$5 databases=$6 want=$7 expected=$8 status=0
  : >"$work/trace"
  env -i PATH="$work/bin:$PATH" HOME="$work/home" TRACE="$work/trace" CF_VERSION="$version" \
    node tests/deploy-cloudflare/replay.mjs "$work" worker "$event" "$ref" "$dry" "$databases" \
    >"$work/result" 2>&1 || status=$?
  [[ $status == "$want" && $(cat "$work/trace") == "$expected" ]] ||
    err "déploiement Worker — $scenario : code $status, opérations $(cat "$work/trace")"
}

db=11111111-1111-4111-8111-111111111111
expected_cf=$(printf 'migration\t%s\ndeploy\tworker-release\ntags\tworker\tbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbb\tprojet-fixture\tfixture/worker\tactive' "$db")
cf_case 'UUID et ligne vide, ancien CLI' push refs/heads/main false beta.12 "$db"$'\n\n' 0 "$expected_cf"
cf_case 'UUID et ligne vide, nouveau CLI' push refs/heads/main false rc.6 "$db"$'\n\n' 0 "$expected_cf"
cf_case 'lot D1 invalide' push refs/heads/main false rc.6 "$db"$'\ninvalide' 1 ''
cf_case 'dry-run sur main' push refs/heads/main true rc.6 "$db" 0 dry-run
cf_case 'PR' pull_request refs/pull/42/merge false rc.6 "$db" 0 dry-run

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
