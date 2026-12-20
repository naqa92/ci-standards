#!/usr/bin/env bash
# Rejoue les étapes du workflow avec les vrais gestionnaires et des copies des projets verrouillés.
set -euo pipefail
source "$(dirname "${BASH_SOURCE[0]}")/../static/lib.sh"

workflow=.github/workflows/lint-node.yml
fixtures=tests/fixtures/lint-node
selected=${1:-}
matched=false
[ -f "$workflow" ] || { err "parité lint-node : $workflow absent"; exit "$fail"; }

work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
repo=$work/repo
mkdir -p "$repo"

install -m 0600 /dev/null "$work/log"

while read -r manager lock; do
  scenarios=(clean badformat stale)
  if [ "$manager" = npm ]; then scenarios+=(badformat-allowed prettier-error); fi
  if [ "$manager" = yarn ]; then scenarios+=(clean-pnp); fi
  for scenario in "${scenarios[@]}"; do
    fixture="$fixtures/$manager"
    label="$manager/$scenario"
    if [ -n "$selected" ] && [ "$selected" != "$label" ]; then continue; fi
    matched=true
    rm -rf "$repo/tests"
    mkdir -p "$repo/$fixtures"
    if [ "$scenario" = clean-pnp ]; then
      mkdir "$repo/$fixture"
      cp "$fixture"/{app.js,package.json,yarn.lock} "$repo/$fixture/"
    else
      cp -R "$fixture" "$repo/$fixtures/"
    fi
    finding_policy=default
    case $scenario in
      badformat|badformat-allowed)
        cp "$fixtures/npm-badformat/app.js" "$repo/$fixture/app.js"
        if [ "$scenario" = badformat-allowed ]; then finding_policy=false; fi
        ;;
      stale)
        jq '.devDependencies.prettier = "2.8.7"' "$fixture/package.json" >"$repo/$fixture/package.json"
        finding_policy=false
        ;;
      prettier-error)
        printf 'const broken = ;\n' >"$repo/$fixture/app.js"
        finding_policy=false
        ;;
    esac
    cp "$repo/$fixture/app.js" "$work/app.js"
    inputs=$(jq -cn --arg dir "$fixture" --arg policy "$finding_policy" '
      {"working-directory": $dir} + (if $policy == "false" then {"fail-on-findings": false} else {} end)')
    replay=$(CI=false GITHUB_ACTIONS=false node tests/checks/replay.mjs "$PWD" "$repo" "$work" lint-node "$inputs" 2>"$work/log") || {
      cat "$work/log" >&2
      err "$label : le rejeu du workflow a échoué"
      continue
    }
    verdict=$(jq -r '.result + ":" + (.outputs.findings // "")' <<<"$replay")
    case $scenario in
      clean|clean-pnp) expected='success:false' ;;
      badformat) expected='failure:true' ;;
      badformat-allowed) expected='success:true' ;;
      stale|prettier-error)
        expected='failure:false'
        if [ "$verdict" = 'failure:' ]; then verdict='failure:false'; fi
        ;;
    esac
    if [ "$verdict" != "$expected" ]; then
      cat "$work/log" >&2
      err "$label : verdict findings attendu $expected, obtenu $verdict"
    fi
    case $scenario in
      badformat|badformat-allowed|prettier-error)
        grep -Fq app.js "$work/log" || err "$label : Prettier n'a pas signalé app.js"
        ;;
    esac
    cmp -s "$fixture/$lock" "$repo/$fixture/$lock" || err "$label : le lockfile a été réécrit"
    cmp -s "$work/app.js" "$repo/$fixture/app.js" || err "$label : le fichier JavaScript a été réécrit"
  done
done <<'MANAGERS'
npm package-lock.json
pnpm pnpm-lock.yaml
yarn yarn.lock
MANAGERS

[ "$matched" = true ] || err "scénario lint-node inconnu : $selected"
exit "$fail"
