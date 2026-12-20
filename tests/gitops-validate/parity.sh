#!/usr/bin/env bash
# Rejoue les étapes du workflow appelé, avec les vrais outils, sur des copies jetables des fixtures.
set -euo pipefail
# shellcheck source=tests/static/lib.sh
source "$(dirname "${BASH_SOURCE[0]}")/../static/lib.sh"

only=${1:-all}
case "$only" in all|clean|mixed|locked-helm|lint-config|invalid-schema|checkov|checkov-applicationset) ;; *) echo "Scénario inconnu : $only" >&2; exit 2 ;; esac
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
  local scenario=$1 blocking=${2:-false} inputs
  inputs=$(jq -cn --arg dir "$directory" --argjson blocking "$blocking" --arg exclude "${3:-}" '
    {"working-directory": $dir} + (if $blocking then {"fail-on-findings": true} else {} end)
    + (if $exclude != "" then {"exclude-regex": $exclude} else {} end)
  ')
  log=$work/$scenario.log
  touch "$log"
  chmod 0600 "$log"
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

if wanted mixed; then
  prepare mixed raw
  mkdir -p "$workspace/$directory/nested" "$workspace/.github/kubeconform/example.org"
  printf 'replicas: 2\n' >"$workspace/$directory/nested/values.yaml"
  cat >"$workspace/$directory/nested/widget.yml" <<'YAML'
apiVersion: example.org/v1
kind: Widget
metadata:
  name: demo
spec:
  replicas: 2
YAML
  exclude='^nested/values[.]yaml$'
  replay mixed-missing false "$exclude"
  expect_result mixed-missing failure
  grep -Fq 'could not find schema for Widget' "$log" || err "mixed : schéma manquant accepté"

  printf '%s\n' '{"properties":{"spec":{"properties":{"replicas":{"type":"integer"}}}}}' \
    >"$workspace/.github/kubeconform/example.org/widget_v1.json"
  # Un schéma local contradictoire ne doit pas remplacer celui du catalogue Kubernetes.
  mkdir "$workspace/.github/kubeconform/v1"
  printf '%s\n' '{"type":"string"}' >"$workspace/.github/kubeconform/v1/pod_v1.json"
  replay mixed-valid false "$exclude"
  expect_result mixed-valid success
  grep -Fq 'Valid: 2' "$log" || err "mixed : le Pod et le Widget sont attendus"

  sed -i 's/replicas: 2/replicas: invalid/' "$workspace/$directory/nested/widget.yml"
  replay mixed-invalid false "$exclude"
  expect_result mixed-invalid failure
  grep -Fq 'Widget demo is invalid:' "$log" || err "mixed : le schéma local ne rejette pas le Widget invalide"

  replay mixed-empty false '.*'
  expect_result mixed-empty failure
  grep -Fq 'No manifests rendered' "$log" || err "mixed : une sélection vide doit échouer"
  replay mixed-pattern false '['
  expect_result mixed-pattern failure
  grep -Fq 'Invalid exclude-regex' "$log" || err "mixed : expression invalide ignorée"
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

if wanted checkov; then
  prepare checkov kustomize
  printf '  - configmap.yaml\n' >>"$workspace/$directory/kustomization.yaml"
  cat >"$workspace/$directory/configmap.yaml" <<'YAML'
apiVersion: v1
kind: ConfigMap
metadata:
  name: settings
data:
  example: '{{ .Values.image }}'
YAML

  replay checkov-default
  expect_result checkov-default success
  jq -e '.outputs.findings == "true"' "$work/checkov-default.json" >/dev/null ||
    err "checkov-default : le workflow ne signale aucun constat"
  if ! grep -E 'CKV_K8S_21.*Role\.default\.rendered-reader' "$log" >/dev/null; then
    cat "$log" >&2
    err "checkov-default : le constat de namespace du Role rendu est absent"
  fi

  replay checkov-blocking true
  expect_result checkov-blocking failure
  jq -e '.outputs.findings == "true"' "$work/checkov-blocking.json" >/dev/null ||
    err "checkov-blocking : le workflow ne signale aucun constat"

  printf '\nnamespace: demo\n' >>"$workspace/$directory/kustomization.yaml"
  replay checkov-clean true
  expect_result checkov-clean success
  jq -e '.outputs.findings == "false"' "$work/checkov-clean.json" >/dev/null ||
    err "checkov-clean : le workflow doit annoncer l’absence de constat"

  UV_OFFLINE=true UV_NO_CACHE=true replay checkov-unavailable
  expect_result checkov-unavailable failure
  jq -e '(.outputs.findings // "") == ""' "$work/checkov-unavailable.json" >/dev/null ||
    err "checkov-unavailable : une panne d’installation produit un verdict de scan"
fi

if wanted checkov-applicationset; then
  prepare checkov-applicationset applicationset
  cp "$fixtures/kustomize/role.yaml" "$workspace/$directory/"

  replay checkov-applicationset
  expect_result checkov-applicationset success
  jq -e '.outputs.findings == "true"' "$work/checkov-applicationset.json" >/dev/null ||
    err "checkov-applicationset : le workflow ne signale aucun constat"
  grep -E 'CKV_K8S_21.*Role\.default\.reader' "$log" >/dev/null ||
    err "checkov-applicationset : le constat de namespace du Role voisin est absent"

  replay checkov-applicationset-blocking true
  expect_result checkov-applicationset-blocking failure
  jq -e '.outputs.findings == "true"' "$work/checkov-applicationset-blocking.json" >/dev/null ||
    err "checkov-applicationset-blocking : le workflow doit échouer sur le constat"
fi

exit "$fail"
