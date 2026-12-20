#!/usr/bin/env bash
# Les tags de l’archive peuvent dater du premier téléchargement du SHA, avant la release.
set -euo pipefail
source "$(dirname "${BASH_SOURCE[0]}")/lib.sh"

[ "$#" -eq 3 ] || usage "check-release.sh <release.txt> <vX.Y.Z> <sha 40 hex>"
file=$1 tag=$2 sha=$3
check_release_args "$tag" "$sha"
[ -f "$file" ] || { echo "FAIL: $file absent" >&2; exit 1; }

commit=$(sed -n 's/^commit: //p' "$file")
if ! [[ "$commit" =~ ^[0-9a-f]{40}$ ]]; then
  echo "FAIL: $file sans SHA de commit valide, vérifier export-subst" >&2
  exit 1
fi
[ "$commit" = "$sha" ] || { echo "FAIL: SHA épinglé $sha différent du commit $commit de l’action" >&2; exit 1; }

ref="refs/tags/$tag"
refs=$(git ls-remote --tags https://github.com/naqa92/ci-standards.git "$ref" "$ref^{}") ||
  { echo "FAIL: lecture du tag $tag impossible" >&2; exit 1; }
# Pour un tag annoté, seule la ligne ^{} contient le commit.
target=$(awk -v ref="$ref" '$2 == ref {direct=$1} $2 == ref "^{}" {peeled=$1} END {print peeled ? peeled : direct}' <<<"$refs")
[ "$target" = "$sha" ] || err "tag $tag attendu sur $sha, obtenu ${target:-aucun commit}"
exit "$fail"
