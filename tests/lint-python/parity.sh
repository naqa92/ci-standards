#!/usr/bin/env bash
# lint-python : le verdict local des étapes `Install dependencies` et `ruff` de lint-python.yml, rejouées telles que le workflow les déclare sur
# chaque fixture, est celui que le self-test attend du job ; la fixture ruff-version prouve que la version compte (la dernière ruff publiée
# donne l'autre verdict).
# À exécuter depuis la racine du repo : devbox run -- bash tests/lint-python/parity.sh
set -euo pipefail
cd "$(git rev-parse --show-toplevel)"
source tests/static/lib.sh
use_ci_uv

st=.github/workflows/self-test-lint-python.yml
wf=.github/workflows/lint-python.yml
fail=0
err() { echo "FAIL: $*" >&2; fail=1; }

# fixture -> verdict attendu du job lint-python (pass|fail)
declare -A expected=([clean]=pass [badformat]=fail [badcheck]=fail [ruff-version]=pass)

[ -f "$wf" ] || { echo "FAIL: $wf absent" >&2; exit 1; }
install=$(query_workflow_steps "$wf" 'select(.name == "Install dependencies") | .run // ""')
ruff=$(query_workflow_steps "$wf" 'select(.id == "ruff") | .run // ""')
[ -n "$install" ] || err "$wf : étape 'Install dependencies' absente"
[ -n "$ruff" ] || err "$wf : étape id 'ruff' absente"

env_dir=$(mktemp -d)
trap 'rm -rf "$env_dir"' EXIT
prepare_uv_replay "$env_dir"

# Rejoue un `run` de workflow dans le dossier de la fixture (shell par défaut de GitHub : bash -e).
replay() { # <dossier> <script>
  (cd "$1" && bash -e -c "$2")
}
verdict() { if "$@" >/dev/null 2>&1; then echo pass; else echo fail; fi; }

for name in "${!expected[@]}"; do
  dir="tests/fixtures/lint/$name"
  export UV_PROJECT_ENVIRONMENT="$env_dir/$name"

  called=$(yq ".jobs[] | select(.uses == \"\$/.github/workflows/lint-python.yml\") | .with.\"working-directory\"" "$st" | grep -cx "$dir" || true)
  [ "$called" -ge 1 ] || err "self-test n'appelle pas lint-python.yml sur $dir"

  # Le ruff exécuté est celui du lock de la fixture : un ruff du PATH (poste ou runner) ne doit jamais le remplacer.
  [ "$(verdict replay "$dir" "uv sync --frozen && test -x \"\$(uv run --no-sync python -c 'import sys; print(sys.prefix)')/bin/ruff\"")" = pass ] || err "$name : ruff absent du lock de la fixture (bin/ruff manquant dans le venv)"

  [ "$(verdict replay "$dir" "$install")" = pass ] || err "$name : l'étape 'Install dependencies' échoue"
  got=$(verdict replay "$dir" "$ruff")
  [ "$got" = "${expected[$name]}" ] || err "$name : l'étape ruff donne $got, le self-test attend ${expected[$name]}"
done

# Sans verrou la version change : la fixture ruff-version doit alors donner le verdict inverse.
latest=$(verdict uvx --no-cache ruff format --check --no-cache tests/fixtures/lint/ruff-version)
[ "$latest" = fail ] || err "ruff-version : la dernière ruff publiée doit refuser la fixture (verdict $latest) : la fixture ne distingue plus la version"

exit "$fail"
