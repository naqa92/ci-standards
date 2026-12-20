#!/usr/bin/env bash
# Self-test terraform-check rejoué sans runner GitHub : verdict du YAML exécuté tel qu'écrit, chaque valeur déformée refusée.
# Usage : bash tests/terraform/act-selftest.sh
set -euo pipefail
source "$(dirname "${BASH_SOURCE[0]}")/../static/lib.sh"

selftest=.github/workflows/self-test-terraform-check.yml
[ -f "$selftest" ] || { err "$selftest absent"; exit "$fail"; }
[ -f .github/workflows/terraform-check.yml ] || { err ".github/workflows/terraform-check.yml absent"; exit "$fail"; }

# Verdict : tous les jobs attendus verts et les findings attendus passent ; chaque valeur déformée, une à une, doit faire échouer l'étape.
verdict=$(yq '.jobs."terraform-check".steps[0].run' "$selftest")
env_names=$(yq '.jobs."terraform-check".env | keys | .[]' "$selftest")
good() {
  case $1 in
    CLEAN_FINDINGS) echo false ;; MISCONFIG_FINDINGS) echo true ;; *) echo success ;;
  esac
}
bad() {
  case $1 in
    CLEAN_FINDINGS) echo true ;; MISCONFIG_FINDINGS) echo false ;; *) echo failure ;;
  esac
}
run_verdict() { # run_verdict <variable déformée ou rien>
  local name
  for name in $env_names; do
    if [ "$name" = "${1:-}" ]; then export "$name=$(bad "$name")"; else export "$name=$(good "$name")"; fi
  done
  bash --noprofile --norc -eo pipefail -c "$verdict" >/dev/null 2>&1
}
[ -n "$env_names" ] || err "$selftest : le job terraform-check ne lit aucun résultat"
run_verdict || err "verdict : les résultats attendus sont refusés"
for name in $env_names; do
  if run_verdict "$name"; then err "verdict : $name déformé ($(bad "$name")) accepté"; fi
done

exit "$fail"
