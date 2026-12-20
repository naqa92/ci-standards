#!/usr/bin/env bash
# build-scan-push : l'étape `scan` de build-scan-push.yml, rejouée telle que déclarée avec le Grype de la CI sur les images construites depuis les
# fixtures, donne le verdict que le self-test attend du job : tests/fixtures/image/clean passe (elle porte des HIGH sans correctif, qu'`--only-fixed`
# écarte), tests/fixtures/image/high-cve échoue sur la HIGH corrigée de werkzeug 2.2.2 (GHSA-xg9f-g7g7-2323, corrigée en 2.2.3).
# À exécuter depuis la racine du repo : devbox run -- bash tests/build-scan-push/parity.sh
set -euo pipefail
cd "$(git rev-parse --show-toplevel)"
source tests/static/lib.sh

st=.github/workflows/self-test-build-scan-push.yml
wf=.github/workflows/build-scan-push.yml
fail=0
err() { echo "FAIL: $*" >&2; fail=1; }

[ -f "$wf" ] || { echo "FAIL: $wf absent" >&2; exit 1; }
scan_step='.jobs."build-scan".steps[] | select(.id == "scan")'
scan=$(yq "$scan_step | .run // \"\"" "$wf")
scan_env=$(yq -o=json -I=0 "$scan_step | .env" "$wf")
[ -n "$scan" ] || { echo "FAIL: étape id 'scan' absente de $wf" >&2; exit 1; }

call=$(yq -o=json -I=0 '.jobs[] | select(.uses == "$/.github/workflows/build-scan-push.yml" and .strategy.matrix.include != null)' "$st")
[ -n "$call" ] || { err "parité image : aucun appel matriciel de build-scan-push"; exit "$fail"; }

# Une ligne de la matrice fournit les valeurs des expressions matrix.<clé> de l'appel.
matrix_inputs() {
  jq -c --argjson row "$1" '.with | map_values(
    if type == "string" and test("^\\$\\{\\{[[:space:]]*matrix\\.") then
      capture("matrix\\.(?<key>[A-Za-z0-9_-]+)").key as $key | $row[$key]
    else . end
  )' <<<"$call"
}

build=$(yq -o=json -I=0 '.jobs."build-scan".steps[] | select(.id == "build") | .with' "$wf")
# Les entrées Docker sont lues dans le bloc livré, ce qui exerce la liaison workflow_call → build.
build_inputs() {
  jq -c --argjson inputs "$1" 'map_values(
    if type == "string" and test("^\\$\\{\\{[[:space:]]*inputs\\.") then
      capture("inputs\\.(?<key>[A-Za-z0-9_-]+)").key as $key | $inputs[$key]
    else . end
  )' <<<"$build"
}

declare -A configs=() names=()
while IFS= read -r row; do
  inputs=$(matrix_inputs "$row")
  name=$(jq -er '."image-name" | strings | select(length > 0)' <<<"$inputs") \
    || { err "parité image : une ligne de la matrice ne renseigne pas image-name"; continue; }
  opts=$(build_inputs "$inputs")
  [ "$(jq -r '.platforms // ""' <<<"$opts")" = "$(jq -r '.platforms // ""' <<<"$inputs")" ] &&
    [ -n "$(jq -r '.platforms // ""' <<<"$opts")" ] || err "$name : les plateformes demandées n'arrivent pas au build"
  [ "$(jq -r '.context // ""' <<<"$opts")" = "$(jq -r '.context // ""' <<<"$inputs")" ] || err "$name : le contexte demandé n'arrive pas au build"
  context=$(jq -r '.context // ""' <<<"$opts")
  file=$(jq -r '.file // ""' <<<"$opts")
  [ "$file" = "$(jq -r '.dockerfile // ""' <<<"$inputs")" ] || err "$name : le Dockerfile demandé n'arrive pas au build"
  case ${file:-$context/Dockerfile} in
    tests/fixtures/image/clean/*) fixture=clean ;;
    tests/fixtures/image/high-cve/*) fixture=high-cve ;;
    *) err "$name : le build ne reçoit aucun des Dockerfiles des fixtures"; continue ;;
  esac
  configs[$fixture]=$opts
  names[$fixture]=$name
done < <(jq -c '.strategy.matrix.include[]' <<<"$call")

[ -n "${configs[clean]:-}" ] && [ -n "${configs[high-cve]:-}" ] || err "parité image : les scénarios propre et CVE ne sont pas tous les deux construits"
[ "${names[clean]:-}" != "${names[high-cve]:-}" ] || err "parité image : les lignes propre et CVE ont le même nom d'image"
if [ "$fail" != 0 ]; then exit "$fail"; fi
jq -e '.file != null and .file != "" and .file != (.context + "/Dockerfile")' <<<"${configs[clean]}" >/dev/null ||
  jq -e '.file != null and .file != "" and .file != (.context + "/Dockerfile")' <<<"${configs[high-cve]}" >/dev/null ||
  { err "parité image : aucune ligne n'éprouve un chemin Dockerfile non implicite"; exit "$fail"; }

use_ci_grype
scan_grype=$(command -v grype)
tag=$(jq -r '.tags' <<<"$build")
work=$(mktemp -d)
trap 'rm -rf "$work"; docker rmi -f bsp-parity-clean bsp-parity-high-cve "$tag" >/dev/null 2>&1 || true' EXIT
grype db update >/dev/null

verdict() {
  local image=$1 inputs=$2 rc=0 env_json
  local -a scan_vars
  env_json=$(jq -er --argjson inputs "$inputs" --arg image "$image" --arg grype "$scan_grype" '
    map_values(
      if . == "${{ steps.grype.outputs.cmd }}" then $grype
      elif type == "string" and test("^\\$\\{\\{[[:space:]]*inputs\\.") then
        capture("inputs\\.(?<key>[A-Za-z0-9_-]+)").key as $key | $inputs[$key]
      else . end
    ) | .IMAGE = $image | to_entries | map("\(.key)=\(.value // "")") | .[]
  ' <<<"$scan_env") || return
  mapfile -t scan_vars <<<"$env_json"
  : >"$work/scan-output"
  env -u PLATFORMS "${scan_vars[@]}" GITHUB_OUTPUT="$work/scan-output" \
    bash --noprofile --norc -eo pipefail -c "$scan" >"$work/out" 2>&1 || rc=$?
  case "$rc:$(cat "$work/scan-output")" in
    0:) echo pass ;;
    2:findings=true) echo fail ;;
    *) echo "erreur (code $rc, sortie : $(cat "$work/scan-output"))" ;;
  esac
}

declare -A expected=([clean]=pass [high-cve]=fail)
for fixture in clean high-cve; do
  opts=${configs[$fixture]}
  context=$(jq -r '.context' <<<"$opts")
  file=$(jq -r '.file // ""' <<<"$opts")
  platforms=$(jq -r '.platforms' <<<"$opts")
  build_args=(--platform "$platforms")
  [ -z "$file" ] || build_args+=(--file "$file")
  # Sans cache : le runner installe les correctifs disponibles au moment du build.
  image=bsp-parity-$fixture
  docker build --no-cache -q -t "$image" "${build_args[@]}" "$context" >/dev/null ||
    { err "$fixture : le build de la fixture échoue : le verdict du scan ne prouverait rien"; continue; }
  platform=$(docker image inspect -f '{{.Os}}/{{.Architecture}}' "$image")
  [[ ",$platforms," == *",$platform,"* ]] || err "$fixture : image produite pour $platform, demandé $platforms"
  got=$(verdict "$image" '{}')
  [ "$got" = "${expected[$fixture]}" ] || err "$fixture : l'étape scan donne $got, attendu ${expected[$fixture]}"
  [ "$fixture" != high-cve ] || grep -q 'GHSA-xg9f-g7g7-2323' "$work/out" || err "high-cve : l'échec ne vient pas de la HIGH corrigée de werkzeug (GHSA-xg9f-g7g7-2323)"
done

# Le store local peut ne garder qu'une plateforme par tag. À la frontière Docker, chaque demande
# d'archive reçoit une vraie archive mono-plateforme ; seul le second contenu porte la HIGH corrigée.
# shellcheck disable=SC2329
docker() {
  if [[ "$1 $2 $3" != "image save --platform" ]]; then
    command docker "$@"
    return
  fi
  case "$4" in
    linux/amd64) command docker image save -o "$6" bsp-parity-clean ;;
    linux/arm64) command docker image save -o "$6" bsp-parity-high-cve ;;
    *) return 1 ;;
  esac
}
export -f docker
got=$(verdict bsp-parity-clean '{"platforms":"linux/amd64,linux/arm64"}')
unset -f docker
if [ "$got" != fail ] || ! grep -q 'GHSA-xg9f-g7g7-2323' "$work/out"; then
  err "multi-plateforme : la HIGH corrigée sur la seconde plateforme n'est pas détectée (scan : $got)"
fi

# L'export et le chargement livrés restituent sous le même tag l'image qui passe le scan.
export_run=$(yq '.jobs."build-scan".steps[] | select((.run // "") | test("docker +save")) | .run' "$wf")
load_run=$(yq '.jobs.push.steps[] | select((.run // "") | test("docker +load")) | .run' "$wf")
[ -n "$export_run" ] && [ -n "$load_run" ] || err "export (docker save) ou chargement (docker load) absent de $wf"
docker tag bsp-parity-clean "$tag"
RUNNER_TEMP="$work" bash -e -c "$export_run" || err "l'export de l'image échoue"
docker rmi -f "$tag" >/dev/null
RUNNER_TEMP="$work" bash -e -c "$load_run" >/dev/null || err "le chargement de l'image exportée échoue"
[ "$(verdict "$tag" '{}')" = pass ] || err "l'image rechargée sous $tag ne passe pas le scan : l'export ne rend pas l'image scannée"

# Identité de l'image entre les jobs : le même script que le job du self-test sur le runner GitHub.
bash tests/build-scan-push/image-identity.sh || err "l'identité de l'image rechargée n'est pas celle du build (image-identity.sh)"

# La fixture propre porte bien une HIGH sans correctif (sinon elle ne prouverait pas --only-fixed) et aucune HIGH ou CRITICAL corrigée.
[ -n "$(grype bsp-parity-clean -o json -q | jq -r '.matches[] | select(.vulnerability.severity == "High" or .vulnerability.severity == "Critical") | select(.vulnerability.fix.state != "fixed") | .vulnerability.id')" ] \
  || err "clean : aucune HIGH ou CRITICAL sans correctif : la fixture ne prouve plus --only-fixed"
[ -z "$(grype bsp-parity-clean -o json -q | jq -r '.matches[] | select(.vulnerability.severity == "High" or .vulnerability.severity == "Critical") | select(.vulnerability.fix.state == "fixed") | .vulnerability.id')" ] \
  || err "clean : une HIGH ou CRITICAL corrigée est apparue dans l'image propre (nouvel avis Debian ou Python)"

exit "$fail"
