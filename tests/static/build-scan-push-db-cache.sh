#!/usr/bin/env bash
# build-scan-push : la base de Grype vient d'un cache propre à la dernière base publiée, et `db update` reste lancé avant chaque scan.
# À exécuter depuis la racine du repo : devbox run -- bash tests/static/build-scan-push-db-cache.sh
set -euo pipefail
source "$(dirname "${BASH_SOURCE[0]}")/lib.sh"

yq -o=json . .github/workflows/build-scan-push.yml | node tests/build-scan-push/db-cache.mjs
