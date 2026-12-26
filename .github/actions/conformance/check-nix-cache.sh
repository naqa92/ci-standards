#!/usr/bin/env bash
# Chaque outil de devbox.lock est fourni compilé pour Linux par cache.nixos.org : sinon chaque CI sans cache le compile.
# Un flake (`github:`, `path:`) ou un paquet `runx:` n'a pas de chemin dans le lock et n'est pas jugé.
set -euo pipefail
source "$(dirname "${BASH_SOURCE[0]}")/lib.sh"

[ "$#" -eq 1 ] || usage "check-nix-cache.sh <repo>"
repo=$1

locks=$(git -C "$repo" ls-files --cached --others --exclude-standard -- devbox.lock '*/devbox.lock') || { echo "FAIL: $repo n'est pas un dépôt git" >&2; exit 1; }
while IFS= read -r lock; do
  [[ -n "$lock" && "/$lock" != */fixtures/* && "/$lock" != */node_modules/* ]] || continue
  paths=$(jq -r '.packages | to_entries[] | .key as $name | .value.systems["x86_64-linux"].outputs[]? | select(.default) | "\($name) \(.path | ltrimstr("/nix/store/") | split("-")[0])"' "$repo/$lock") \
    || { err "$lock illisible par jq"; continue; }
  while read -r name hash; do
    [ -n "$name" ] || continue
    code=$(curl -sS --head --retry 3 --max-time 20 -o /dev/null -w '%{http_code}' "https://cache.nixos.org/$hash.narinfo") || true
    case "$code" in
      200) ;;
      404) err "$lock : $name n'est pas fourni compilé par cache.nixos.org, chaque CI sans cache le compilerait" ;;
      *) err "$lock : cache.nixos.org répond $code pour $name, contrôle impossible" ;;
    esac
  done <<<"$paths"
done <<<"$locks"

exit "$fail"
