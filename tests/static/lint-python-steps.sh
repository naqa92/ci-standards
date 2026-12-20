#!/usr/bin/env bash
# Rejoue l'installation d'uv depuis une archive locale au format de la release astral-sh/uv.
# Chaque étape Python doit utiliser cet uv même quand un autre figure déjà sur le PATH.
# Les fixtures vérifient aussi les verdicts de ruff et de l'audit sur le lock figé.
set -euo pipefail
source "$(dirname "${BASH_SOURCE[0]}")/lib.sh"
use_ci_uv

wf=.github/workflows/lint-python.yml
step() { query_workflow_steps "$wf" "select($1) | .run"; }
install_uv=$(step '.name == "Install uv"')
install_deps=$(step '.name == "Install dependencies"')
ruff=$(step '.id == "ruff"')
audit=$(step '.id == "audit"')
for s in "$install_uv" "$install_deps" "$ruff" "$audit"; do [ -n "$s" ] && [ "$s" != null ] || { echo "FAIL: $wf : étape à rejouer introuvable" >&2; exit 1; }; done

work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT

pkg="$work/pkg/uv-x86_64-unknown-linux-gnu"
mkdir -p "$pkg" "$work/bin" "$work/rt"
cp "$(command -v uv)" "$(command -v uvx)" "$pkg/"
printf '#!/bin/sh\necho "uv concurrent invoqué" >&2\nexit 97\n' >"$work/bin/uv"
chmod +x "$work/bin/uv"
tar -czf "$work/uv.tgz" -C "$work/pkg" uv-x86_64-unknown-linux-gnu
printf '#!/usr/bin/env bash\nwhile [ $# -gt 0 ]; do [ "$1" = -o ] && out=$2; shift; done\ncp "%s" "$out"\n' "$work/uv.tgz" >"$work/bin/curl"
chmod +x "$work/bin/curl"
: >"$work/github-path"
install -m 0600 /dev/null "$work/out"
rc=0
env PATH="$work/bin:$PATH" RUNNER_TEMP="$work/rt" GITHUB_PATH="$work/github-path" UV_VERSION=0.0.0 UV_SHA256="$(sha256sum "$work/uv.tgz" | cut -d' ' -f1)" \
  bash -eo pipefail -c "$install_uv" >"$work/out" 2>&1 || rc=$?
if [ "$rc" != 0 ]; then
  err "Install uv échoue sur une archive à la disposition de la release (code $rc) : $(tail -2 "$work/out" | tr '\n' ' ')"
  exit "$fail"
fi

# fixture <nom du dossier source> <nom de la copie> : copie jetable d'une fixture.
fixture() { mkdir -p "$work/$2"; cp -r "tests/fixtures/$1/." "$work/$2/"; }
# replay <copie> <script> : le `run` rejoué dans la copie, venv à part ; rend son code de sortie.
replay() {
  local rc=0
  (cd "$work/$1" && env PATH="$work/bin:$PATH" RUNNER_TEMP="$work/rt" GITHUB_PATH="$work/github-path" \
    UV_PROJECT_ENVIRONMENT="$work/venv-$1" AUDIT_IGNORE="" bash -eo pipefail -c "$2") >"$work/out" 2>&1 || rc=$?
  return "$rc"
}

fixture lint/clean clean
fixture audit/clean audit-clean
replay clean "$install_deps" || err "lint/clean : Install dependencies échoue : $(tail -2 "$work/out" | tr '\n' ' ')"
replay clean "$ruff" || err "lint/clean : l'étape ruff échoue : $(tail -2 "$work/out" | tr '\n' ' ')"
replay audit-clean "$audit" || err "audit/clean : l'étape audit échoue : $(tail -2 "$work/out" | tr '\n' ' ')"

# Un défaut de sélection d'uv invalide aussi les contrôles d'échec qui suivent.
[ ! -s "$work/github-path" ] || err "lint-python : le composite écrit dans GITHUB_PATH"
[ "$fail" = 0 ] || exit "$fail"

# Un projet dont le lock n'a pas ruff : l'installation échoue, un ruff du PATH ne prend pas le relais.
mkdir "$work/noruff"
printf '[project]\nname = "noruff"\nversion = "0.1.0"\nrequires-python = ">=3.12"\ndependencies = []\n' >"$work/noruff/pyproject.toml"
(cd "$work/noruff" && uv lock -q) >/dev/null 2>&1 || { echo "FAIL: uv lock du projet sans ruff échoue" >&2; exit 1; }
if replay noruff "$install_deps"; then err "ruff absent du lock : Install dependencies réussit"; fi

# Lock périmé : pyproject déclare ruff mais le lock non. Un `uv run` qui resynchroniserait installerait ruff hors du lock et le contrôle passerait.
cp -r "$work/noruff" "$work/stalelock"
printf '[dependency-groups]\ndev = ["ruff"]\n' >>"$work/stalelock/pyproject.toml"
if replay stalelock "$install_deps"; then err "ruff déclaré mais absent du lock : Install dependencies réussit (ruff installé hors du lock)"; fi

# Mal formatée : ruff refuse sans toucher au fichier.
fixture lint/badformat badformat
cp "$work/badformat/app.py" "$work/app.before"
replay badformat "$install_deps" || err "lint/badformat : Install dependencies échoue : $(tail -2 "$work/out" | tr '\n' ' ')"
if replay badformat "$ruff"; then err "lint/badformat : l'étape ruff réussit sur un fichier mal formaté"; fi
cmp -s "$work/app.before" "$work/badformat/app.py" || err "lint/badformat : l'étape ruff a réécrit le fichier"

# audit : le lock est audité tel quel. Un lock périmé (jinja2 3.1.4 verrouillé, pyproject exige >=3.1.6) garde ses avis ; sans verrou figé uv le recalculerait en 3.1.6 et l'audit passerait.
fixture audit/prod-vuln stale
sed -i 's/jinja2==3.1.4/jinja2>=3.1.6/' "$work/stale/pyproject.toml"
cp "$work/stale/uv.lock" "$work/lock.before"
if replay stale "$audit"; then err "lock périmé : l'audit réussit au lieu d'auditer le lock tel quel"; fi
cmp -s "$work/lock.before" "$work/stale/uv.lock" || err "lock périmé : l'audit a modifié uv.lock"

[ ! -s "$work/github-path" ] || err "lint-python : le composite écrit dans GITHUB_PATH"
exit "$fail"
