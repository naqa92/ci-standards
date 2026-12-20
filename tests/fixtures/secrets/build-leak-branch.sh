#!/usr/bin/env bash
# Builds the orphan branch fixtures/secrets-leak whose history holds a fake secret
# added in one commit and removed in the next; the head tree is clean.
# Usage: build-leak-branch.sh <repo-dir>   (local branch only, never pushes)
set -euo pipefail
# The fake secret must reach a commit: a global gitleaks hook would refuse it.
export GIT_CONFIG_GLOBAL=/dev/null
repo=${1:?usage: build-leak-branch.sh <repo-dir>}
branch=fixtures/secrets-leak
fake="Zq8wLk3mVt9xRb2nYp5cHd7sFg4jAe6u"
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
git init -q "$work"
git -C "$work" config user.name fixture
git -C "$work" config user.email fixture@example.invalid
printf 'api_key = "%s"\n' "$fake" >"$work/settings.toml"
git -C "$work" add settings.toml
git -C "$work" commit -q -m "add settings"
git -C "$work" rm -q settings.toml
printf 'nothing here\n' >"$work/README.md"
git -C "$work" add README.md
git -C "$work" commit -q -m "remove settings"
git -C "$repo" fetch -q "$work" "HEAD:refs/heads/$branch" --force
