#!/usr/bin/env bash
# Rejoue les étapes du workflow appelé, avec les vrais outils, sur des copies jetables des fixtures.
set -euo pipefail
# shellcheck source=tests/static/lib.sh
source "$(dirname "${BASH_SOURCE[0]}")/../static/lib.sh"

only=${1:-all}
case "$only" in all|clean|locked-helm|lint-config|invalid-schema) ;; *) echo "Scénario inconnu : $only" >&2; exit 2 ;; esac
name=gitops-validate
workflow=.github/workflows/$name.yml
[ -f "$workflow" ] || { err "$only : $workflow absent"; exit "$fail"; }

root=$PWD
fixtures=tests/fixtures/$name
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT

wanted() { [[ "$only" = all || "$only" = "$1" ]]; }
prepare() {
  workspace=$work/$1
  directory=$fixtures/$2
  mkdir -p "$workspace/$fixtures"
  cp -R "$fixtures/$2" "$workspace/$directory"
}
replay() {
  local scenario=$1 inputs
  inputs=$(jq -cn --arg dir "$directory" '{"working-directory": $dir}')
  log=$work/$scenario.log
  if ! node "$root/tests/checks/replay.mjs" "$root" "$workspace" "$work" "$name" "$inputs" >"$work/$scenario.json" 2>"$log"; then
    cat "$log" >&2
    err "$scenario : rejeu interrompu"
    exit "$fail"
  fi
  result=$(jq -er '.result' "$work/$scenario.json")
}
expect_result() {
  if [ "$result" != "$2" ]; then
    cat "$log" >&2
    err "$1 : verdict $result, attendu $2"
  fi
}

if wanted clean; then
  for fixture in raw kustomize helm; do
    prepare "clean-$fixture" "$fixture"
    # Le répertoire désigné est propre même si le reste de l'arbre contient un manifeste invalide.
    printf 'apiVersion: v1\nkind: ConfigMap\nmetadata: [false]\n' >"$workspace/outside.yaml"
    replay "clean-$fixture"
    expect_result "clean-$fixture" success
  done
fi

if wanted locked-helm; then
  prepare locked-helm helm-locked
  cp -R "$fixtures/helm" "$workspace/$fixtures/"
  [ ! -e "$workspace/$directory/charts" ] ||
    { err "locked-helm : les dépendances ne doivent pas être présentes au départ"; exit "$fail"; }
  replay locked-helm
  expect_result locked-helm success
fi

if wanted lint-config; then
  prepare lint-config helm
  printf 'tag: latest\n' >"$workspace/$directory/values.yaml"
  replay lint-default
  expect_result lint-default failure
  grep -F '(check: latest-tag,' "$log" >/dev/null ||
    err "lint-config : kube-linter ne signale pas latest-tag dans le chart rendu"

  cat >"$workspace/.kube-linter.yaml" <<'YAML'
checks:
  exclude:
    - latest-tag
    - no-read-only-root-fs
    - run-as-non-root
    - unset-cpu-requirements
    - unset-memory-requirements
YAML
  replay lint-with-config
  expect_result lint-with-config success
fi

if wanted invalid-schema; then
  prepare invalid-schema kustomize
  sed -i '/verbs:/d' "$workspace/$directory/role.yaml"
  replay invalid-schema
  expect_result invalid-schema failure
  grep -F 'Role rendered-reader is invalid:' "$log" >/dev/null ||
    err "invalid-schema : kubeconform ne signale pas le rôle rendu"

  prepare invalid-raw-schema raw
  mkdir "$workspace/$directory/nested"
  sed -e 's/name: reader/name: nested-reader/' -e '/verbs:/d' \
    "$fixtures/kustomize/role.yaml" >"$workspace/$directory/nested/role.yml"
  replay invalid-raw-schema
  expect_result invalid-raw-schema failure
  grep -F 'Role nested-reader is invalid:' "$log" >/dev/null ||
    err "invalid-raw-schema : kubeconform ne signale pas le rôle nested-reader"
fi

exit "$fail"
