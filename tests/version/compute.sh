#!/usr/bin/env bash
# Le calcul de version de version.yml, extrait du workflow et rejoué dans des dépôts jetables : série `X.Y` ou `X.Y.Z` du manifeste
# (la partie patch est ignorée), patch = plus haut tag de la série comparé numériquement, préfixe de tag quelconque (`/` compris).
# Les branches de la fixture du self-test (build-branches.sh) donnent la même sortie que le job `version-series`.
# À exécuter depuis la racine du repo : devbox run -- bash tests/version/compute.sh
set -euo pipefail
source "$(dirname "${BASH_SOURCE[0]}")/../static/lib.sh"

wf=.github/workflows/version.yml
step=$(query_workflow_steps "$wf" 'select(.id == "version") | .run')
[ -n "$step" ] || { echo "FAIL: étape id 'version' introuvable dans $wf" >&2; exit 1; }

work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT

# repo <nom> <version du manifeste> <tag>... : dépôt jetable avec le manifeste et les tags donnés.
repo() {
  local dir="$work/$1" manifest=$2; shift 2
  git init -q "$dir"
  git -C "$dir" config user.name t
  git -C "$dir" config user.email t@example.invalid
  printf '[project]\nname = "x"\nversion = "%s"\n' "$manifest" >"$dir/pyproject.toml"
  git -C "$dir" add pyproject.toml
  git -C "$dir" commit -q -m manifest
  for t in "$@"; do git -C "$dir" commit -q --allow-empty -m "release $t"; git -C "$dir" tag "$t"; done
}

# expect <dossier> <préfixe de tag> <version attendue> <libellé>
expect() {
  local out="$work/out" got rc=0
  : >"$out"
  (cd "$work/$1" && MANIFEST=pyproject.toml TAG_PREFIX=$2 GITHUB_OUTPUT="$out" bash -e -c "$step") >"$work/log" 2>&1 || rc=$?
  got=$(sed -n 's/^version=//p' "$out")
  [ "$rc" = 0 ] && [ "$got" = "$3" ] || err "$4 : version '$got' (code $rc), attendu $3 ($(tail -n 1 "$work/log"))"
}

if [ "${1:-}" = checks ]; then
  repo node 8.6 v1.4.0 v1.4.9 v1.5.0
  printf '{"name":"example","version":"1.4.7"}\n' >"$work/node/package.json"
  out="$work/out"; rc=0
  (cd "$work/node" && MANIFEST=package.json TAG_PREFIX=v GITHUB_OUTPUT="$out" bash -e -c "$step") >"$work/log" 2>&1 || rc=$?
  got=$(sed -n 's/^version=//p' "$out" 2>/dev/null || true)
  [ "$rc" = 0 ] && [ "$got" = 1.4.10 ] || err "version Node : version '$got' (code $rc), attendu 1.4.10"
  exit "$fail"
fi

repo xy 1.4 v1.4.0 v1.4.1 v1.4.2 v1.5.0 v1.4.3-rc1
expect xy v 1.4.3 "manifeste 1.4 : tag d'une autre série et pré-release v1.4.3-rc1 ignorés"

repo xyz 1.4.7 v1.4.0 v1.4.1 v1.4.2 v1.5.0
expect xyz v 1.4.3 "manifeste 1.4.7 : la partie patch du manifeste est ignorée"

# Un tag sans le préfixe de tag, même entièrement numérique (`7`), n'appartient à aucune série.
repo bare 1.4 7 v1.4.0
expect bare v 1.4.1 "tag numérique sans préfixe ignoré"

# Un manifeste qui n'est ni X.Y ni X.Y.Z fait échouer l'étape sans rien écrire.
repo badver 1.4.0rc1 v1.4.0
out="$work/out"; : >"$out"; rc=0
(cd "$work/badver" && MANIFEST=pyproject.toml TAG_PREFIX=v GITHUB_OUTPUT="$out" bash -e -c "$step") >"$work/log" 2>&1 || rc=$?
{ [ "$rc" != 0 ] && [ ! -s "$out" ]; } || err "manifeste 1.4.0rc1 : l'étape réussit (code $rc) ou écrit une version ($(cat "$out"))"

repo slash 1.4 app/v1.4.0 app/v1.4.1
expect slash app/v 1.4.2 "préfixe app/v contenant un /"

# La fixture du self-test : mêmes branches que celles que le job `version-series` lit.
repo fx 1.4 x
bash tests/fixtures/version/build-branches.sh "$work/fx"
git -C "$work/fx" checkout -q fixtures/version-series
expect fx fxs-v 1.4.11 "fixture version-series : 1.4.9 et 1.4.10 comparés numériquement"
git -C "$work/fx" checkout -q fixtures/version-first
expect fx fxf-v 1.4.0 "fixture version-first : aucun tag de la série"

exit "$fail"
