#!/usr/bin/env bash
# lint-python : l'étape `audit` de lint-python.yml, rejouée telle que le workflow la déclare sur les fixtures, donne le verdict que le self-test
# attend du job, dépendances de dev comprises ; un avis sans correctif disparaît quand son ID est passé dans audit-ignore (env AUDIT_IGNORE),
# un avis corrigé reste un échec.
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
trap 'rm -rf "$runner_temp"' EXIT
prepare_uv_replay "$runner_temp"

# Verdict de l'étape pour une fixture et une valeur de AUDIT_IGNORE (pass|fail).
verdict() { # <dossier> [IDs]
  if (cd "$1" && AUDIT_IGNORE="${2:-}" bash -e -c "$audit") >/dev/null 2>&1; then echo pass; else echo fail; fi
}
ok() { if "$@" >/dev/null 2>&1; then echo pass; else echo fail; fi; }

# fixture -> verdict attendu du job (pass|fail)
declare -A expected=([clean]=pass [prod-vuln]=fail [dev-vuln]=fail [nofix]=fail)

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
[ "$(verdict tests/fixtures/audit/prod-vuln "PYSEC-2026-1472 PYSEC-2026-1471 PYSEC-2026-1475")" = fail ] || err "prod-vuln : audit-ignore écarte des avis qui ont un correctif"

# La fixture dev-vuln ne porte son avis que dans le groupe dev : sans lui l'audit passe.
[ "$(ok uv audit --frozen --no-dev --project tests/fixtures/audit/dev-vuln)" = pass ] || err "dev-vuln : l'avis n'est pas limité au groupe dev"

exit "$fail"
