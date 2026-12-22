#!/usr/bin/env bash
# Chaque lockfile de l'app a, dans la config de son gestionnaire, le délai de 3 jours avant une nouvelle version.
set -euo pipefail
source "$(dirname "${BASH_SOURCE[0]}")/lib.sh"

[ "$#" -eq 1 ] || usage "check-age-gate.sh <repo>"
repo=$1

# gate <lockfile> <réglage attendu> <motif de la ligne> <fichier de config>... : un des fichiers porte la ligne.
gate() {
  local lock=$1 want=$2 re=$3 f
  shift 3
  for f in "$@"; do
    if [ -f "$repo/$f" ] && grep -qE "^[[:space:]]*$re[[:space:]]*(#.*)?\$" "$repo/$f"; then return 0; fi
  done
  err "$lock : délai de 3 jours absent, attendu « $want » dans ${1#./}"
}

# Cargo et Yarn lisent aussi la config des dossiers parents, jusqu'à la racine du dépôt.
upward() { # <dossier> <fichier>
  local d=$1
  while [ "$d" != . ]; do
    echo "$d/$2"
    d=$(dirname "$d")
  done
  echo "$2"
}

locks=$(git -C "$repo" ls-files --cached --others --exclude-standard) || { echo "FAIL: $repo n'est pas un dépôt git" >&2; exit 1; }
while IFS= read -r lock; do
  [[ "/$lock" != */fixtures/* && "/$lock" != */node_modules/* ]] || continue
  d=$(dirname "$lock")
  case "${lock##*/}" in
    package-lock.json) gate "$lock" 'min-release-age=3' 'min-release-age[[:space:]]*=[[:space:]]*3' "$d/.npmrc" ;;
    pnpm-lock.yaml) gate "$lock" 'minimumReleaseAge: 4320' 'minimumReleaseAge:[[:space:]]*4320' "$d/pnpm-workspace.yaml" ;;
    yarn.lock)
      mapfile -t files < <(upward "$d" .yarnrc.yml)
      gate "$lock" 'npmMinimalAgeGate: 4320' "npmMinimalAgeGate:[[:space:]]*[\"']?(4320|3d)[\"']?" "${files[@]}" ;;
    bun.lock) gate "$lock" 'minimumReleaseAge = 259200' 'minimumReleaseAge[[:space:]]*=[[:space:]]*(259200|"3d")' "$d/bunfig.toml" ;;
    uv.lock) gate "$lock" 'exclude-newer = "3 days"' 'exclude-newer[[:space:]]*=[[:space:]]*"3 days"' "$d/pyproject.toml" "$d/uv.toml" ;;
    Cargo.lock)
      mapfile -t files < <(upward "$d" .cargo/config.toml)
      gate "$lock" 'global-min-publish-age = "3 days"' 'global-min-publish-age[[:space:]]*=[[:space:]]*"3 days"' "${files[@]}" ;;
  esac
done <<<"$locks"

exit "$fail"
