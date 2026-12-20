#!/usr/bin/env bash
# Rejoue les étapes Cloudflare du reusable sur un Worker jetable.
set -euo pipefail
source "$(dirname "${BASH_SOURCE[0]}")/../static/lib.sh"

workflow=.github/workflows/deploy-cloudflare.yml
[ -f "$workflow" ] || { err "parité Cloudflare : $workflow absent"; exit "$fail"; }

work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
fixture=tests/fixtures/cloudflare/worker
mkdir -p "$work/repo/$fixture" "$work/home" "$work/bin"
cp "$fixture/"* "$work/repo/$fixture/"
yq -o=json "$workflow" >"$work/workflow.json"
if ! (cd "$work/repo/$fixture" && npm ci --no-audit --no-fund); then
  err "parité Cloudflare : installation de la fixture"
  exit "$fail"
fi
export REAL_CF
REAL_CF=$(realpath "$work/repo/$fixture/node_modules/.bin/cf")

cp tests/fixtures/cloudflare/cf "$work/bin/cf"
chmod +x "$work/bin/cf"
ln -sf "$work/bin/cf" "$work/repo/$fixture/node_modules/.bin/cf"

expected_main=$'migration\t11111111-1111-4111-8111-111111111111\nmigration\t22222222-2222-4222-8222-222222222222\ndeploy\tworker-release\ntags\tworker\tbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbb\tprojet-fixture\tfixture/worker\tactive'
replay() {
  local event=$1 ref=$2 dry_run=$3 expected=$4 version=${5:-beta.12}
  local label="$event $ref dry-run=$dry_run cf=1.0.0-$version"
  : >"$work/trace"
  rm -rf "$work/repo/$fixture/.cloudflare"
  if ! env -i PATH="$work/bin:$PATH" HOME="$work/home" CI=true REAL_CF="$REAL_CF" TRACE="$work/trace" CF_VERSION="$version" \
      node tests/deploy-cloudflare/replay.mjs "$work" "$fixture" "$event" "$ref" "$dry_run"; then
    err "parité Cloudflare : le rejeu échoue pour $label"
  fi
  diff -u <(printf '%s\n' "$expected") <(printf '%s\n' "$(cat "$work/trace")") ||
    err "parité Cloudflare : opérations D1, déploiement ou tags inattendus pour $label"
  if [ "$expected" = dry-run ]; then
    [ -s "$work/repo/$fixture/.cloudflare/output/v1/config.json" ] ||
      err "parité Cloudflare : le dry-run n'a pas construit le Worker pour $label"
  fi
}

replay push refs/heads/main false "$expected_main"
replay push refs/heads/main false "$expected_main" rc.6
replay push refs/heads/feature false ''
replay pull_request refs/pull/42/merge false dry-run
replay push refs/heads/main true dry-run
exit "$fail"
