#!/usr/bin/env bash
# L'identifiant de l'image scannée transite par GITHUB_OUTPUT avant d'être vérifié après docker load.
# Le builder docker-container reproduit le --load du runner GitHub, sans Grype ni login.
# À exécuter depuis la racine du repo : bash tests/build-scan-push/image-identity.sh
set -euo pipefail
cd "$(git rev-parse --show-toplevel)"

wf=.github/workflows/build-scan-push.yml
fail=0
err() { echo "FAIL: $*" >&2; fail=1; }

[ -f "$wf" ] || { echo "FAIL: $wf absent" >&2; exit 1; }
tag=$(yq '.jobs."build-scan".steps[] | select(.id == "build") | .with.tags' "$wf")
prune_run=$(yq '.jobs."build-scan".steps[] | select(.id == "prune") | .run' "$wf")
[ -n "$prune_run" ] || { echo "FAIL: nettoyage du cache BuildKit absent" >&2; exit 1; }
export_run=$(yq '.jobs."build-scan".steps[] | select((.run // "") | test("docker +save")) | .run' "$wf")
load_run=$(yq '.jobs.push.steps[] | select((.run // "") | test("docker +load")) | .run' "$wf")
identity_run=$(yq '.jobs."build-scan".steps[] | select(.id == "identity") | .run // ""' "$wf")
check_step='.jobs.push.steps[] | select((.run // "") | test("docker +image +inspect"))'
check_run=$(yq "$check_step | .run" "$wf")
[ -n "$export_run" ] && [ -n "$load_run" ] || { echo "FAIL: export (docker save) ou chargement (docker load) absent de $wf" >&2; exit 1; }
[ -n "$identity_run" ] || { err "étape de production de l'identité absente de $wf"; exit "$fail"; }
[ -n "$check_run" ] || { echo "FAIL: étape de vérification de l'identité de l'image (docker image inspect) absente de $wf" >&2; exit 1; }

[ "$(yq '.jobs."build-scan".outputs.imageid' "$wf")" = "\${{ steps.identity.outputs.imageid }}" ] &&
  [ "$(yq "$check_step | .env.EXPECTED_ID" "$wf")" = "\${{ needs.build-scan.outputs.imageid }}" ] ||
  err "l'identifiant produit par identity n'arrive pas au contrôle du job push"

work=$(mktemp -d)
trap 'rm -rf "$work"; docker rmi -f "$tag" >/dev/null 2>&1 || true; docker buildx rm bsp-identity-builder >/dev/null 2>&1 || true' EXIT

echo "Docker storage driver: $(docker info --format '{{.Driver}}')"
echo "Docker driver status: $(docker info --format '{{json .DriverStatus}}')"

docker buildx create --name bsp-identity-builder --driver docker-container >/dev/null
docker buildx build --builder bsp-identity-builder --load --iidfile "$work/iid" -t "$tag" -q tests/fixtures/image/clean >/dev/null || err "build buildx --load échoue"
imageid=$(cat "$work/iid" 2>/dev/null || true)
[ -n "$imageid" ] || { echo "FAIL: le build --load ne produit aucun imageid" >&2; exit 1; }
scanned_id=$(docker image inspect -f '{{.Id}}' "$tag")
BUILDER=bsp-identity-builder bash -eu -c "$prune_run"
[ "$(docker image inspect -f '{{.Id}}' "$tag")" = "$scanned_id" ] || err "le nettoyage a modifié l’image chargée"
: >"$work/identity"
GITHUB_OUTPUT="$work/identity" bash -eo pipefail -c "$identity_run" || err "la production de l'identité de l'image échoue"
published_id=$(sed -n 's/^imageid=//p' "$work/identity")
[ "$published_id" = "$scanned_id" ] || err "identity : imageid attendu $scanned_id, reçu ${published_id:-<vide>}"
RUNNER_TEMP="$work" bash -e -c "$export_run" || err "l'export de l'image buildx échoue"
docker rmi -f "$tag" >/dev/null
RUNNER_TEMP="$work" bash -e -c "$load_run" >/dev/null || err "le chargement de l'image buildx exportée échoue"
echo "imageid du build : $imageid ; Id après docker load : $(docker image inspect -f '{{.Id}}' "$tag")"
EXPECTED_ID="$published_id" bash -e -c "$check_run" 2>"$work/check" \
  || err "l'image rechargée n'a pas l'identifiant transmis ($published_id) : $(cat "$work/check")"
! EXPECTED_ID="sha256:$(printf '0%.0s' {1..64})" bash -e -c "$check_run" >/dev/null 2>&1 \
  || err "la vérification de l'identité accepte un autre identifiant"

exit "$fail"
