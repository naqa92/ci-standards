#!/usr/bin/env bash
# Grype factice, mesuré sur le binaire v0.122.1 et lu dans cmd/grype/cli/commands/db_{check,update}.go du même tag :
# `db check` rend 0 (à jour), 100 (mise à jour disponible) ou 1 (liste injoignable, stdout vide) ; `db update` rend 0 ou 1.
set -euo pipefail

db="${GRYPE_DB_CACHE_DIR:-$HOME/.cache/grype/db}/6/vulnerability.db"
had=none
[ ! -f "$db" ] || had=$(cat "$db")

# Deux bases du même jour : seule leur identité les distingue.
describe() {
  case "$1" in
    A) built=2026-12-23T00:18:35Z checksum=sha256:aaaa66784f60a71d5f4137e0f2cbb8b8e53798a3ccbe85f587c7d8de7c7a4b77 ;;
    B) built=2026-12-23T06:20:21Z checksum=sha256:bbbb66784f60a71d5f4137e0f2cbb8b8e53798a3ccbe85f587c7d8de7c7a4b77 ;;
    *) built=2026-12-23T12:21:07Z checksum=sha256:cccc66784f60a71d5f4137e0f2cbb8b8e53798a3ccbe85f587c7d8de7c7a4b77 ;;
  esac
}

args=()
format=text
while [ "$#" -gt 0 ]; do
  case "$1" in
    -q | --quiet | -v | -vv) ;;
    -o | --output) format=$2; shift ;;
    --output=*) format=${1#*=} ;;
    *) args+=("$1") ;;
  esac
  shift
done

case "${args[*]}" in
  'db check')
    echo "check had=$had" >>"$FAKE_LOG"
    if [ -n "${FAKE_CHECK_FAIL:-}" ]; then
      echo 'ERROR unable to check for vulnerability database update' >&2
      exit 1
    fi
    current=null candidate=null available=false status=0
    if [ "$had" != none ]; then
      describe "$had"
      current="{\"schemaVersion\":\"v6.1.11\",\"built\":\"$built\"}"
    fi
    if [ "$had" != "$FAKE_LATEST" ]; then
      describe "$FAKE_LATEST"
      candidate="{\"schemaVersion\":\"v6.1.11\",\"built\":\"$built\",\"path\":\"vulnerability-db_v6.1.11_${built}.tar.zst\",\"checksum\":\"$checksum\"}"
      available=true status=100
    fi
    if [ "$format" = json ]; then
      printf '{\n "currentDB": %s,\n "candidateDB": %s,\n "updateAvailable": %s\n}\n' "$current" "$candidate" "$available"
    elif "$available"; then
      echo "Updated DB version v6.1.11 was built on $built"
    else
      echo 'No update available'
    fi
    [ "$status" = 0 ] || echo 'ERROR db upgrade available' >&2
    exit "$status"
    ;;
  'db update')
    echo "update had=$had" >>"$FAKE_LOG"
    # curator.go crée le dossier de la base avant de télécharger : un téléchargement raté le laisse en place.
    mkdir -p "${db%/*}"
    if [ -n "${FAKE_UPDATE_FAIL:-}" ]; then
      echo 'ERROR unable to update vulnerability database' >&2
      exit 1
    fi
    printf '%s' "$FAKE_LATEST" >"$db"
    echo 'Vulnerability database updated to latest version!'
    ;;
  'build-scan-push:scan --only-fixed --fail-on high')
    echo "scan had=$had" >>"$FAKE_LOG"
    [ "$had" != none ] || exit 1
    ;;
  *)
    echo "grype factice : commande non prévue : ${args[*]}" >&2
    exit 98
    ;;
esac
