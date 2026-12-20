#!/usr/bin/env bash
# Extract Renovate local du même arbre (celui d'après) avec le renovate.json d'avant, puis avec celui d'après : seule la réduction
# du fichier est jugée, un changement voulu des fichiers de dépendances n'entre pas dans la comparaison.
# Ensemble comparé = (manager, fichier, dépendance) de chaque dépendance extraite ; celui d'avant doit être contenu dans celui d'après.
# Le preset local est servi par HTTP pour vérifier les modifications avant publication.
# Un `enabled: false` placé dans packageRules n'agit qu'au
# lookup : cet extract attrape un manager retiré ou désactivé (enabledManagers, `<manager>.enabled`), un `ignorePaths`, une dépendance qui sort du périmètre.
# À exécuter depuis le poste : devbox run -- bash tests/renovate/extract-superset.sh <dépôt pilote> [--base <rév>] [--after <rév>] [--renovate-json <fichier>]
#   --base : révision du renovate.json d'avant (défaut : merge-base de main et HEAD) ; --after : révision de l'arbre et du renovate.json d'après (défaut : HEAD) ;
#   --renovate-json : renovate.json d'après remplacé par ce fichier (contrôle).
set -euo pipefail
source "$(dirname "${BASH_SOURCE[0]}")/../static/lib.sh"
root=$PWD

usage() { echo "usage: extract-superset.sh <dépôt pilote> [--base <rév>] [--after <rév>] [--renovate-json <fichier>]" >&2; exit 2; }
[ $# -ge 1 ] || usage
repo=$(cd "$1" && pwd) || usage
shift
base=; after=HEAD; override=
while [ $# -gt 0 ]; do
  case "$1" in
    --base) base=${2:?}; shift 2 ;;
    --after) after=${2:?}; shift 2 ;;
    --renovate-json) override=$(realpath "${2:?}"); shift 2 ;;
    *) usage ;;
  esac
done
[ -n "$base" ] || base=$(git -C "$repo" merge-base main HEAD)
[ -f default.json ] || { err "default.json absent : le preset partagé n'existe pas"; exit "$fail"; }

work=$(mktemp -d)
server=
cleanup() { [ -z "$server" ] || kill "$server" 2>/dev/null || true; rm -rf "$work"; }
trap cleanup EXIT

mkdir "$work/serve"
cp default.json "$work/serve/default.json"
(cd "$work/serve" && exec python3 -u -m http.server 0 --bind 127.0.0.1 >"$work/server.log" 2>&1) &
server=$!
port=
for _ in $(seq 1 100); do
  port=$(sed -n 's/^Serving HTTP on 127.0.0.1 port \([0-9]*\) .*/\1/p' "$work/server.log")
  [ -n "$port" ] && break
  sleep 0.1
done
[ -n "$port" ] || { echo "FAIL: serveur HTTP du preset non démarré" >&2; cat "$work/server.log" >&2; exit 1; }

# extract <nom> <fichier renovate.json> : extrait l'arbre $after avec ce renovate.json ; écrit $work/<nom>.deps, une ligne
# `manager<TAB>fichier<TAB>dépendance` par dépendance extraite.
extract() {
  local name=$1 config=$2 dir="$work/$1"
  mkdir "$dir"
  git -C "$repo" archive "$after" | tar -x -C "$dir"
  cp "$config" "$dir/renovate.json"
  sed -i -E "s#github>naqa92/ci-standards#http://127.0.0.1:$port/default.json#" "$dir/renovate.json"
  (
    cd "$dir"
    git init -q .
    git add -A
    git -c user.email=t@example.test -c user.name=test commit -q -m tree
    LOG_LEVEL=debug LOG_FORMAT=json renovate --platform=local --dry-run=extract >"$work/$name.log" 2>&1
  ) || { echo "FAIL: renovate a échoué ($name)" >&2; tail -20 "$work/$name.log" >&2; exit 1; }
  grep -h '^{' "$work/$name.log" | jq -r 'select(.msg == "Extracted dependencies") | .packageFiles
         | to_entries[] | .key as $m | .value[] | .packageFile as $f | .deps[]? | [$m, $f, (.depName // .packageName // "")] | @tsv' | sort -u >"$work/$name.deps"
  [ -s "$work/$name.deps" ] || { echo "FAIL: aucune dépendance extraite ($name)" >&2; exit 1; }
}
git -C "$repo" show "$base:renovate.json" >"$work/before-renovate.json"
if [ -n "$override" ]; then cp "$override" "$work/after-renovate.json"; else git -C "$repo" show "$after:renovate.json" >"$work/after-renovate.json"; fi
extract before "$work/before-renovate.json"
extract after "$work/after-renovate.json"

lost=$(comm -23 "$work/before.deps" "$work/after.deps")
[ -z "$lost" ] || err "dépendances extraites avec le renovate.json d'avant, absentes avec celui d'après :
$lost"

echo "avant : $(wc -l <"$work/before.deps") dépendances ; après : $(wc -l <"$work/after.deps")"
exit "$fail"
