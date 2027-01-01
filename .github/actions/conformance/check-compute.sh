#!/usr/bin/env bash
# Aucun workflow de l'app ne laisse filer des minutes : chaque job local est borné, un nouveau commit annule le run de PR dépassé.
set -euo pipefail
source "$(dirname "${BASH_SOURCE[0]}")/lib.sh"

[ "$#" -eq 1 ] || usage "check-compute.sh <repo>"
repo=$1
die() { echo "FAIL: $*" >&2; exit 1; }

shopt -s nullglob
for f in "$repo"/.github/workflows/*.yml "$repo"/.github/workflows/*.yaml; do
  name=${f#"$repo"/.github/workflows/}
  jobs=$(yq -r '.jobs | to_entries | .[] | select(.value | has("runs-on")) | select(.value | has("timeout-minutes") | not) | .key' "$f") || die "$name illisible par yq"
  while IFS= read -r job; do
    [ -z "$job" ] || err "$name : job $job sans timeout-minutes, GitHub le laisserait tourner 6 heures"
  done <<<"$jobs"
  # `on` s'écrit en chaîne, en liste ou en table.
  events=$(yq -r '.on | ((select(tag == "!!str")), (select(tag == "!!seq") | .[]), (select(tag == "!!map") | keys | .[]))' "$f") || die "$name illisible par yq"
  grep -qx pull_request <<<"$events" || continue
  cancel=$(yq -r '.concurrency | select(tag == "!!map") | ."cancel-in-progress" // false' "$f") || die "$name illisible par yq"
  [ -z "$cancel" ] || [ "$cancel" = false ] || continue
  # Un déploiement avec état se met en file (`queue`) au lieu d'être coupé : admis si chaque job règle sa propre concurrence.
  unset_jobs=$(yq -r '.jobs | to_entries | .[] | select((.value.concurrency | select(tag == "!!map") | (."cancel-in-progress" == true or has("queue"))) // false | not) | .key' "$f") || die "$name illisible par yq"
  [ -z "$unset_jobs" ] || err "$name : lancé sur pull_request sans concurrency.cancel-in-progress, un nouveau commit laisserait tourner le run dépassé"
done

exit "$fail"
