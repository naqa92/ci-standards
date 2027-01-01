#!/usr/bin/env bash
# Lint : jactionlint (profil correctness) puis zizmor (en ligne si GH_TOKEN est défini, hors ligne sinon), puis le validateur Renovate sur default.json, automerge.json et renovate.json, dans <dir> (défaut : racine du repo).
set -euo pipefail

dir=${1:-.}
cd "$dir"

fail=0
jactionlint --profile correctness || fail=1
zizmor . || fail=1
renovate-config-validator --strict --no-global default.json || fail=1
renovate-config-validator --strict --no-global automerge.json || fail=1
renovate-config-validator --strict --no-global renovate.json || fail=1
exit "$fail"
