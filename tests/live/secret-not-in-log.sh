#!/usr/bin/env bash
# Le log du run self-test du commit courant ne contient pas la valeur du secret factice, alors que le scan du
# dépôt qui fuit a bien trouvé le secret (job en succès, agrégat vert : il exige findings = true ; sans cela
# l'absence de la valeur ne prouverait rien).
# Lit un run existant, ne déclenche rien. Usage : tests/live/secret-not-in-log.sh [run-id]
set -euo pipefail
cd "$(git rev-parse --show-toplevel)"

repo=naqa92/ci-standards
fake=$(sed -n 's/^fake="\(.*\)"$/\1/p' tests/fixtures/secrets/build-leak-branch.sh)
[ -n "$fake" ] || { echo "FAIL: valeur factice introuvable dans build-leak-branch.sh" >&2; exit 1; }

run=${1:-$(gh run list -R "$repo" --commit "$(git rev-parse HEAD)" --json databaseId,workflowName --jq 'map(select(.workflowName == "self-test-secrets-scan")) | .[0].databaseId // empty')}
[ -n "$run" ] || { echo "FAIL: aucun run self-test pour $(git rev-parse --short HEAD)" >&2; exit 1; }

jobs=$(gh run view "$run" -R "$repo" --json jobs --jq '.jobs[] | "\(.name)\t\(.conclusion)"')
leak_job=$(echo "$jobs" | awk -F'\t' '$1 ~ /secrets-scan-leak/ { print $2 }')
[ "$leak_job" = success ] || { echo "FAIL: le job secrets-scan-leak n'est pas en succès (conclusion: ${leak_job:-absent})" >&2; exit 1; }
aggregate=$(echo "$jobs" | awk -F'\t' '$1 == "secrets-scan" { print $2 }')
[ "$aggregate" = success ] || { echo "FAIL: le job agrégat secrets-scan n'est pas en succès : findings propre=false / fuite=true non établi (conclusion: ${aggregate:-absent})" >&2; exit 1; }

log=$(gh run view "$run" -R "$repo" --log 2>&1) || { echo "FAIL: gh run view --log échoue pour le run $run" >&2; exit 1; }
[ -n "$log" ] || { echo "FAIL: log vide pour le run $run" >&2; exit 1; }
if grep -qF "$fake" <<<"$log"; then
  echo "FAIL: la valeur du secret factice apparaît dans le log du run $run" >&2
  exit 1
fi
echo "ok: run $run, valeur absente du log"
