#!/usr/bin/env bash
# Lance chaque script de tests/static.
set -euo pipefail
for t in tests/static/*.sh; do bash "$t"; done
