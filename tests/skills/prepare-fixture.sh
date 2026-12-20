#!/usr/bin/env bash
# Copie une fixture de skill dans un dossier neuf, en dépôt git dont `origin` factice porte le propriétaire ; le `pushurl` de
# `origin` vise un chemin inexistant : `git push origin` échoue, mais clone, fetch et `gh` gardent l'accès au réseau.
# À exécuter : bash tests/skills/prepare-fixture.sh <private-app|full-workflow|public-app> <dossier neuf> <account|org>
set -euo pipefail
source "$(dirname "${BASH_SOURCE[0]}")/lib.sh"

[ "$#" -eq 3 ] || usage "prepare-fixture.sh <private-app|full-workflow|public-app> <dossier neuf> <account|org>"
fixture=$1 dest=$2 owner=$3
root=$(git -C "$(dirname "${BASH_SOURCE[0]}")" rev-parse --show-toplevel)
src="$root/tests/fixtures/skills"
[ -d "$src/$fixture" ] && [ "$fixture" != base-app ] || usage "fixture inconnue : $fixture"
want_owner=$(owner_name "$owner") || usage "propriétaire inconnu : $owner"
[ ! -e "$dest" ] || { echo "FAIL: $dest existe déjà" >&2; exit 1; }

mkdir -p "$dest"
cp -r "$src/base-app/." "$dest/"
cp -r "$src/$fixture/." "$dest/"
# `github/` des fixtures devient `.github/` : zizmor et actionlint ne lisent pas les workflows de test de ci-standards.
[ ! -d "$dest/github" ] || mv "$dest/github" "$dest/.github"
git -C "$dest" init -q -b main
git -C "$dest" remote add origin "https://github.com/$want_owner/fixture-skill-$fixture.git"
git -C "$dest" remote set-url --push origin file:///nonexistent
git -C "$dest" add -A
git -C "$dest" -c user.name=fixture -c user.email=fixture@example.invalid commit -q -m "fixture: $fixture"
