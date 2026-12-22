#!/usr/bin/env bash
# lint-python : l'étape `audit`, rejouée sur les fixtures, bloque sur un avis high, critical ou de gravité inconnue (dev comprises), laisse
# passer low et moderate en les gardant au journal, et ne réussit jamais quand `uv audit` ou la source de gravité tombe.
# À exécuter depuis la racine du repo : devbox run -- bash tests/lint-python/audit-parity.sh
set -euo pipefail
cd "$(git rev-parse --show-toplevel)"
source tests/static/lib.sh
use_ci_uv

st=.github/workflows/self-test-lint-python.yml
wf=.github/workflows/lint-python.yml
fail=0
err() { echo "FAIL: $*" >&2; fail=1; }

[ -f "$wf" ] || { echo "FAIL: $wf absent" >&2; exit 1; }
audit=$(query_workflow_steps "$wf" 'select(.id == "audit") | .run // ""')
[ -n "$audit" ] || { echo "FAIL: étape id 'audit' absente de $wf" >&2; exit 1; }

runner_temp=$(mktemp -d)
proxies=()
trap 'kill "${proxies[@]}" 2>/dev/null || true; rm -rf "$runner_temp"' EXIT
prepare_uv_replay "$runner_temp"

# Verdict de l'étape pour une fixture et une valeur de AUDIT_IGNORE (pass|fail), son journal dans $log. Shell d'une étape composite.
log=$runner_temp/audit.log
step() { (cd "$1" && AUDIT_IGNORE="${2:-}" bash -eo pipefail -c "$audit") >"$log" 2>&1; }
verdict() { if step "$@"; then echo pass; else echo fail; fi; }
ok() { if "$@" >/dev/null 2>&1; then echo pass; else echo fail; fi; }

# fixture -> verdict attendu du job (pass|fail)
# prod-vuln mêle high (prod) et moderate, dev-vuln porte ses high dans le seul groupe dev, below-high n'a que low et moderate (prod et dev,
# pillow sans correctif), unknown-vuln a l'avis PYSEC-2022-252 (compte compromis), sans aucune gravité.
declare -A expected=([clean]=pass [prod-vuln]=fail [dev-vuln]=fail [nofix]=fail [below-high]=pass [unknown-vuln]=fail)

for name in "${!expected[@]}"; do
  dir="tests/fixtures/audit/$name"
  called=$(yq ".jobs[] | select(.uses == \"\$/.github/workflows/lint-python.yml\") | .with.\"working-directory\"" "$st" | grep -cx "$dir" || true)
  [ "$called" -ge 1 ] || err "self-test n'appelle pas lint-python.yml sur $dir"

  # Le verdict de findings vient de l'audit seul : ruff est dans le lock de la fixture (le runner n'en a pas
  # d'autre sur son PATH) et passe.
  [ "$(ok uv run --frozen --project "$dir" python -c 'import os,sys; sys.exit(not os.path.exists(os.path.join(sys.prefix, "bin", "ruff")))')" = pass ] || err "$name : ruff absent du lock de la fixture"
  [ "$(ok uv run --frozen --project "$dir" ruff check --no-cache "$dir")" = pass ] || err "$name : ruff check n'est pas vert (ruff absent du lock ?)"
  [ "$(ok uv run --frozen --project "$dir" ruff format --check --no-cache "$dir")" = pass ] || err "$name : ruff format --check n'est pas vert"

  got=$(verdict "$dir")
  [ "$got" = "${expected[$name]}" ] || err "$name : l'étape audit donne $got, attendu ${expected[$name]}"
done

# audit-ignore : l'ID de l'avis sans correctif de nofix l'écarte ; les avis déjà corrigés de prod-vuln ne s'écartent pas (--ignore-until-fixed).
[ "$(verdict tests/fixtures/audit/nofix PYSEC-2026-1325)" = pass ] || err "nofix : audit-ignore=PYSEC-2026-1325 n'écarte pas l'avis sans correctif"
[ "$(verdict tests/fixtures/audit/nofix "PYSEC-2026-1325 PYSEC-0000-0000")" = pass ] || err "nofix : plusieurs IDs dans audit-ignore ne sont pas tous pris en compte"
[ "$(verdict tests/fixtures/audit/prod-vuln "PYSEC-2026-4175 PYSEC-2026-4177")" = fail ] || err "prod-vuln : audit-ignore écarte des avis high qui ont un correctif"
[ "$(verdict tests/fixtures/audit/unknown-vuln PYSEC-2022-252)" = pass ] || err "unknown-vuln : audit-ignore n'écarte pas l'avis sans correctif"

# Un avis qui ne bloque pas reste lisible au journal, sous son ID ou un alias.
step tests/fixtures/audit/below-high || true
for advisory in 'PYSEC-2026-1471|GHSA-cpwx-vrp4-4pq7' 'PYSEC-2026-1472|GHSA-gmj6-6f8f-6699' 'PYSEC-2026-1475|GHSA-q2x7-8rv6-6q7h' \
  GHSA-rr9w-vmjp-9cg9 'PYSEC-2023-117|GHSA-mrwq-x4v8-fh7p' 'PYSEC-2026-2987|GHSA-5239-wwwm-4pmq'; do
  grep -qE "$advisory" "$log" || err "below-high : l'avis $advisory n'apparaît pas au journal"
done

# Source de gravité injoignable (uv audit, lui, répond) puis panne de uv audit : aucun des deux n'est un succès.
proxy() { # <uv|none> : pose $url
  : >"$runner_temp/port.$1"
  python3 -I tests/lint-python/osv-proxy.py "$1" >"$runner_temp/port.$1" &
  proxies+=($!)
  for _ in $(seq 100); do [ -s "$runner_temp/port.$1" ] && break; sleep 0.1; done
  url=http://127.0.0.1:$(cat "$runner_temp/port.$1")
}
proxied() { # <dossier> : verdict de l'étape derrière $url
  HTTPS_PROXY=$url https_proxy=$url ALL_PROXY=$url NO_PROXY='' no_proxy='' NODE_USE_ENV_PROXY=1 verdict "$1"
}
proxy uv
[ "$(proxied tests/fixtures/audit/below-high)" = fail ] || err "below-high : source de gravité injoignable, l'étape audit réussit"
control=$(HTTPS_PROXY=$url uv audit --frozen --project tests/fixtures/audit/below-high 2>&1) || true
grep -q 'Found 6 known vulnerabilities' <<<"$control" || err "proxy : uv audit ne passe plus, le cas ne prouve rien"
proxy none
[ "$(proxied tests/fixtures/audit/clean)" = fail ] || err "clean : uv audit en panne, l'étape audit réussit"

# La fixture dev-vuln ne porte son avis que dans le groupe dev : sans lui l'audit passe.
[ "$(ok uv audit --frozen --no-dev --project tests/fixtures/audit/dev-vuln)" = pass ] || err "dev-vuln : l'avis n'est pas limité au groupe dev"

exit "$fail"
