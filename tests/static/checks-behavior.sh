#!/usr/bin/env bash
set -euo pipefail

yq -o=json . .github/workflows/checks.yml | node tests/checks/behavior.mjs
