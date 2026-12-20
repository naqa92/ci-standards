#!/usr/bin/env bash
# Release d'un appel central : le tag `# vX.Y.Z` du ci.yml jugé désigne le SHA épinglé dans le dépôt ci-standards qui sert l'appelant.
# `release.txt` est expansé par `export-subst` dans l'archive que le runner télécharge au SHA du workflow appelé : commit de l'archive et tags qui le désignent.
# À exécuter : devbox run -- bash .github/actions/conformance/check-release.sh <release.txt> <tag> <sha>
set -euo pipefail
source "$(dirname "${BASH_SOURCE[0]}")/lib.sh"

[ "$#" -eq 3 ] || usage "check-release.sh <release.txt> <vX.Y.Z> <sha 40 hex>"
file=$1 tag=$2 sha=$3
check_release_args "$tag" "$sha"
[ -f "$file" ] || { echo "FAIL: $file absent" >&2; exit 1; }

commit=$(sed -n 's/^commit: //p' "$file")
refs=$(sed -n 's/^refs: //p' "$file")
if [[ "$commit" == *'$Format:'* || "$refs" == *'$Format:'* ]] || ! [[ "$commit" =~ ^[0-9a-f]{40}$ ]]; then
  echo "FAIL: $file non expansé (commit '$commit') : l'action n'a pas été téléchargée par archive, export-subst n'a rien résolu" >&2
  exit 1
fi

tags=$(tr ',' '\n' <<<"$refs" | sed -n 's/^[[:space:]]*tag: //p')
listed=$(tr '\n' ' ' <<<"$tags" | sed 's/ $//')
[ "$commit" = "$sha" ] || err "SHA épinglé $sha différent du commit $commit servi par le dépôt ci-standards de cet appel"
grep -qxF -- "$tag" <<<"$tags" || err "tag $tag ne désigne pas le commit $sha du dépôt ci-standards de cet appel (tags de ce commit : ${listed:-aucun})"
exit "$fail"
