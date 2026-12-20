#!/usr/bin/env bash
# .test-suite.json déclare le runner et les scripts de tests/static (hors lib.sh) que lance scripts/static-tests.sh :
# chaque script déclaré existe, aucun test lancé par static-tests.sh n'est omis, lib.sh est exclu.
# À exécuter depuis la racine du repo : devbox run -- bash tests/static/test-suite-config.sh
set -euo pipefail
source "$(dirname "${BASH_SOURCE[0]}")/lib.sh"

cfg=.test-suite.json
[ -f "$cfg" ] || { echo "FAIL: $cfg absent" >&2; exit 1; }

runner=$(jq -r '.runner // ""' "$cfg")
[ "$runner" = "devbox run -- bash" ] || err "$cfg : runner '$runner' au lieu de 'devbox run -- bash'"

mapfile -t patterns < <(jq -r '.tests // [] | .[]' "$cfg")
[ "${#patterns[@]}" -gt 0 ] || err "$cfg : aucune clé \"tests\" déclarée"

# Scripts déclarés : motifs positifs développés, motifs préfixés par ! retirés.
shopt -s nullglob
declared=()
excluded=()
for p in "${patterns[@]}"; do
  if [[ "$p" == '!'* ]]; then
    for f in ${p#!}; do excluded+=("$f"); done
    continue
  fi
  matches=($p)
  [ "${#matches[@]}" -gt 0 ] || err "$cfg : le motif '$p' ne désigne aucun script"
  declared+=("${matches[@]}")
done
shopt -u nullglob

is_excluded() { local x; for x in "${excluded[@]}"; do [ "$x" = "$1" ] && return 0; done; return 1; }
is_declared() { local d; for d in "${declared[@]}"; do [ "$d" = "$1" ] && ! is_excluded "$d" && return 0; done; return 1; }

# Tests que lance scripts/static-tests.sh : tests/static/*.sh sauf lib.sh.
for t in tests/static/*.sh; do
  [ "$(basename "$t")" = lib.sh ] && continue
  is_declared "$t" || err "$t est lancé par scripts/static-tests.sh mais absent de $cfg"
done

for d in "${declared[@]}"; do
  is_excluded "$d" && continue
  [ -f "$d" ] || err "$cfg déclare $d, qui n'existe pas"
done

is_declared tests/static/lib.sh && err "$cfg déclare tests/static/lib.sh, helper sourcé qui n'est pas un test"

exit "$fail"
