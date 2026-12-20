#!/usr/bin/env bash
# Le lint local échoue sur une violation actionlint seule, puis sur une violation zizmor seule (détecteur inopérant : rouge).
# Sans l'ignore de `$/` : `uses: $/.github/workflows/<nom>.yml` passe, `uses: $/x@ref` et une erreur shellcheck d'un `run:` échouent.
# Puis sur un preset Renovate (`default.json`) invalide seul : type faux, option inconnue, option à migrer, option réservée à la configuration globale (renovate-config-validator --strict --no-global).
# À exécuter depuis la racine du repo : devbox run -- bash tests/static/lint-negatives.sh
set -euo pipefail
cd "$(git rev-parse --show-toplevel)"

[ -x scripts/lint.sh ] || { echo "FAIL: scripts/lint.sh absent ou non exécutable" >&2; exit 1; }

work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT

fresh_copy() {
  local dst=$1
  mkdir -p "$dst"
  git init -q "$dst"
  git ls-files -co --exclude-standard -z | xargs -0 -I{} cp --parents {} "$dst"
  mkdir -p "$dst/.github/workflows"
}

fail=0
err() { echo "FAIL: $*" >&2; fail=1; }

fresh_copy "$work/base"
scripts/lint.sh "$work/base" >/dev/null 2>&1 || err "base propre refusée par scripts/lint.sh : les cas négatifs ne prouveraient rien"

# actionlint seul : job requis inexistant (zizmor ne le signale pas).
fresh_copy "$work/actionlint"
cat >"$work/actionlint/.github/workflows/injected.yml" <<'YML'
name: injected
on: workflow_dispatch
permissions: {}
jobs:
  a:
    runs-on: ubuntu-latest
    needs: [ghost]
    steps:
      - run: echo hi
YML
if scripts/lint.sh "$work/actionlint" >/dev/null 2>&1; then err "violation actionlint non détectée"; fi

# zizmor seul : action non épinglée par SHA et identifiants persistés (actionlint ne le signale pas).
fresh_copy "$work/zizmor"
cat >"$work/zizmor/.github/workflows/injected.yml" <<'YML'
name: injected
on: pull_request
permissions: {}
jobs:
  a:
    runs-on: ubuntu-latest
    steps:
      - uses: actions/checkout@v4
      - run: echo hi
YML
if scripts/lint.sh "$work/zizmor" >/dev/null 2>&1; then err "violation zizmor non détectée"; fi

# M12, sans ignore de `$/` : l'appel bien formé d'un reusable workflow du dépôt passe, la référence `$/x@ref` et une variable non protégée d'un `run:` (shellcheck) échouent.
command -v shellcheck >/dev/null || err "shellcheck absent du PATH (devbox.json doit le fournir : jactionlint ne l'embarque pas) : le cas shellcheck ne prouverait rien"
fresh_copy "$work/self-ok"
cat >"$work/self-ok/.github/workflows/injected.yml" <<'YML'
name: injected
on: pull_request
permissions: {}
jobs:
  a:
    permissions:
      contents: read
    uses: $/.github/workflows/secrets-scan.yml
YML
scripts/lint.sh "$work/self-ok" >/dev/null 2>&1 || err "uses: \$/.github/workflows/<nom>.yml bien formé refusé par scripts/lint.sh"

fresh_copy "$work/self-ref"
cat >"$work/self-ref/.github/workflows/injected.yml" <<'YML'
name: injected
on: pull_request
permissions: {}
jobs:
  a:
    permissions:
      contents: read
    uses: $/x@ref
YML
if scripts/lint.sh "$work/self-ref" >/dev/null 2>&1; then err "uses: \$/x@ref (référence sur le self-repository) non détecté"; fi

fresh_copy "$work/shellcheck"
cat >"$work/shellcheck/.github/workflows/injected.yml" <<'YML'
name: injected
on: pull_request
permissions: {}
jobs:
  a:
    runs-on: ubuntu-latest
    steps:
      - run: echo $FOO
        env:
          FOO: x
YML
if scripts/lint.sh "$work/shellcheck" >/dev/null 2>&1; then err "erreur shellcheck d'un run: non détectée"; fi

# renovate-config-validator seul : workflows propres, `default.json` invalide (actionlint et zizmor ne lisent pas le preset).
i=0
while IFS= read -r bad; do
  i=$((i + 1))
  fresh_copy "$work/preset$i"
  printf '%s\n' "$bad" >"$work/preset$i/default.json"
  if scripts/lint.sh "$work/preset$i" >/dev/null 2>&1; then err "preset Renovate invalide non détecté : $bad"; fi
done <<'JSON'
{"updateNotScheduled": "no"}
{"schedulee": ["* 0-5 * * 1"]}
{"automerge": "false"}
{"platform": "github"}
JSON

exit "$fail"
