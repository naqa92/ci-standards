#!/usr/bin/env bash
# Le dépôt passe le lint local (scripts/lint.sh) et la CI de PR lint.yml lance ce même point d'entrée.
# Contrat : `scripts/lint.sh [dir]` lance jactionlint (profil correctness), zizmor et renovate-config-validator (default.json) sur <dir> (défaut : racine) et sort non nul à la moindre violation.
# À exécuter depuis la racine du repo : devbox run -- bash tests/static/lint-clean.sh
set -euo pipefail
source "$(dirname "${BASH_SOURCE[0]}")/lib.sh"


# Étapes `run` du job lint qui lancent <script> (le motif est lu dans le texte de l'étape).
lint_steps_running() {
  local pattern=$1 i n run
  n=$(yq '.jobs.lint.steps | length' "$wf")
  for ((i = 0; i < n; i++)); do
    run=$(yq ".jobs.lint.steps[$i].run // \"\"" "$wf")
    if grep -q -- "$pattern" <<<"$run"; then printf '%s\n' "$i"; fi
  done
}

# Exécute l'étape <i> du job lint comme le runner (bash -e) dans un arbre de tests factices (avec le vrai scripts/static-tests.sh), `devbox run --` transparent ;
# <failing> est le seul test qui échoue. Rend le code de sortie de l'étape.
run_lint_step() {
  local i=$1 failing=$2 d rc=0 f script
  script=$(yq ".jobs.lint.steps[$i].run" "$wf")
  d=$(mktemp -d)
  mkdir -p "$d/bin" "$d/scripts" "$d/tests/static" "$d/tests/renovate"
  cp scripts/static-tests.sh "$d/scripts/static-tests.sh"
  printf '#!/bin/sh\nshift 2\nexec "$@"\n' >"$d/bin/devbox"
  chmod +x "$d/bin/devbox"
  : >"$d/tests/static/lib.sh"
  for f in tests/static/a.sh tests/static/b.sh tests/renovate/preset-resolved.sh; do
    if [ "$f" = "$failing" ]; then echo 'exit 1' >"$d/$f"; else echo 'exit 0' >"$d/$f"; fi
    chmod +x "$d/$f"
  done
  (cd "$d" && PATH="$d/bin:$PATH" bash -e -c "$script") >/dev/null 2>&1 || rc=$?
  rm -rf "$d"
  return "$rc"
}

# La CI de PR lance les tests statiques et le test du preset Renovate, et l'échec d'un script fait échouer l'étape.
check_ci_runs_tests() {
  local i found
  found=$(lint_steps_running 'scripts/static-tests.sh')
  [ -n "$found" ] || err "aucune étape du job lint ne lance scripts/static-tests.sh"
  for i in $found; do
    if ! run_lint_step "$i" ""; then err "l'étape $i du job lint échoue alors que tous les tests passent"; fi
    if run_lint_step "$i" tests/static/b.sh; then err "l'étape $i du job lint réussit alors qu'un test statique échoue"; fi
  done
  found=$(lint_steps_running 'tests/renovate/preset-resolved.sh')
  [ -n "$found" ] || err "aucune étape du job lint ne lance tests/renovate/preset-resolved.sh"
  for i in $found; do
    if run_lint_step "$i" tests/renovate/preset-resolved.sh; then err "l'étape $i du job lint réussit alors que preset-resolved.sh échoue"; fi
  done
}

wf=.github/workflows/lint.yml
if [ ! -f "$wf" ]; then
  err "$wf absent"
else
  [ "$(yq "$on_pr" "$wf")" = true ] || err "lint.yml ne se déclenche pas sur pull_request"
  [ "$(yq '.jobs | has("lint")' "$wf")" = true ] || err "lint.yml n'a pas de job lint"
  grep -q 'scripts/lint.sh' <<<"$(yq '.jobs.lint.steps[].run' "$wf" 2>/dev/null)" || err "le job lint ne lance pas scripts/lint.sh"
  check_ci_runs_tests
fi

if [ ! -x scripts/lint.sh ]; then
  err "scripts/lint.sh absent ou non exécutable"
else
  scripts/lint.sh . || err "scripts/lint.sh échoue sur le dépôt"
fi

# M12 : jactionlint 2.7.1 (flake nixpkgs épinglé) remplace actionlint, sans ignore ni suppression zizmor pour la forme `$/`.
pkgs=$(jq -r '.packages[]' devbox.json)
grep -qE '^github:NixOS/nixpkgs/[0-9a-f]{40}#jactionlint$' <<<"$pkgs" || err "devbox.json : jactionlint absent (flake github:NixOS/nixpkgs/<sha 40 hex>#jactionlint attendu)"
if grep -qE '^actionlint(@|$)' <<<"$pkgs"; then err "devbox.json fournit encore actionlint"; fi
if command -v actionlint >/dev/null; then err "un binaire actionlint est encore sur le PATH : le lint vert ne prouverait pas jactionlint"; fi
if command -v jactionlint >/dev/null; then
  ver=$(jactionlint --version)
  [ "${ver%%$'\n'*}" = 2.7.1 ] || err "jactionlint ${ver%%$'\n'*} au lieu de 2.7.1"
else
  err "jactionlint absent du PATH (devbox run -- bash tests/static/lint-clean.sh)"
fi
code=$(grep -vE '^[[:space:]]*#' scripts/lint.sh)
grep -qE '(^|[[:space:]])jactionlint --profile correctness([[:space:]]|$)' <<<"$code" || err "scripts/lint.sh ne lance pas 'jactionlint --profile correctness'"
if grep -qE '(^|[^j])actionlint' <<<"$code"; then err "scripts/lint.sh lance encore actionlint"; fi
if [ -f .github/actionlint.yaml ] && [ "$(yq '[.. | select(tag == "!!map") | select(has("ignore"))] | length' .github/actionlint.yaml)" != 0 ]; then
  err ".github/actionlint.yaml contient encore une entrée ignore"
fi
suppr=$(grep -rnF 'zizmor: ignore[self-repository]' .github || true)
[ -z "$suppr" ] || err "suppression zizmor self-repository dans .github : $suppr"

# Un pipe vers grep -q, grep -m ou head sous pipefail échoue selon le timing : grep sort à la première ligne, l'écrivain reçoit SIGPIPE (141). Capturer la sortie puis `grep -q … <<<"$out"`.
if grep -rnE --include='*.sh' '(^|[^|])\|[[:space:]]*(grep[[:space:]]+(-[a-zA-Z]*q|-m)|head([[:space:]]|$))' tests/; then err "pipe vers grep -q/-m ou head sous tests/ (SIGPIPE sous pipefail) : lire la sortie d'une variable ou d'une substitution de processus"; fi

exit "$fail"
