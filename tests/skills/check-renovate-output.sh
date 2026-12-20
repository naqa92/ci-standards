#!/usr/bin/env bash
# Délégateur : le juge vit dans l'action composite conformance, seule source de sa logique.
exec bash "$(dirname "${BASH_SOURCE[0]}")/../../.github/actions/conformance/check-renovate-output.sh" "$@"
