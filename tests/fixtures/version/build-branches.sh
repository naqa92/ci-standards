#!/usr/bin/env bash
# Builds the orphan branches the `version` self-test reads, each with its own tags under a private prefix
# (never `v`, which would skew the releases of ci-standards).
#   fixtures/version-series : manifest 1.4.7 (the patch part is ignored), tags fxs-v1.4.0 fxs-v1.4.1 fxs-v1.4.2 fxs-v1.4.9 fxs-v1.4.10 fxs-v1.5.0
#   fixtures/version-first  : manifest 1.4, tags fxf-v1.3.0 fxf-v1.5.0 (no tag of the 1.4 series)
# Usage: build-branches.sh <repo-dir>   (local branches and tags only, never pushes)
set -euo pipefail
repo=${1:?usage: build-branches.sh <repo-dir>}

build() { # branch manifest-version prefix tag...
  local branch=$1 manifest=$2 prefix=$3; shift 3
  local work; work=$(mktemp -d)
  git init -q "$work"
  git -C "$work" config user.name fixture
  git -C "$work" config user.email fixture@example.invalid
  printf '[project]\nname = "fixture-version"\nversion = "%s"\n' "$manifest" >"$work/pyproject.toml"
  git -C "$work" add pyproject.toml
  git -C "$work" commit -q -m "manifest"
  for v in "$@"; do
    git -C "$work" commit -q --allow-empty -m "release $v"
    git -C "$work" tag "${prefix}${v}"
  done
  git -C "$repo" fetch -q "$work" "HEAD:refs/heads/$branch" "refs/tags/${prefix}*:refs/tags/${prefix}*" --force
  rm -rf "$work"
}

build fixtures/version-series 1.4.7 fxs-v 1.4.0 1.4.1 1.4.2 1.4.9 1.4.10 1.5.0
build fixtures/version-first 1.4 fxf-v 1.3.0 1.5.0
