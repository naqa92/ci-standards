#!/usr/bin/env bash
# Tests statiques : chaque tests/static/*.sh sauf lib.sh, via devbox, 6 à la fois, dans <dir> (défaut : racine du repo).
set -euo pipefail

dir=${1:-.}
cd "$dir"

run_one() {
  local out rc=0
  out=$(devbox run -- bash "$1" 2>&1) || rc=$?
  printf '%s\n' "$out"
  [ "$rc" = 0 ] || echo "FAIL: $1 (code $rc)"
  return "$((rc != 0))"
}
export -f run_one

# xargs sort en erreur dès qu'un test échoue, après les avoir tous lancés.
printf '%s\0' tests/static/*.sh | grep -zv '/lib\.sh$' | xargs -0 -P 6 -I{} bash -c 'run_one "$1"' _ {}
