#!/usr/bin/env bash
# Un run du self-test sur PR ne laisse aucun effet : mêmes tags v*, releases et paquets GHCR qu'avant, et aucune
# PR ouverte en plus de celle de la branche courante (la PR qui déclenche le run).
# Usage : self-test-no-effect.sh before > baseline   (avant d'ouvrir la PR)
#         self-test-no-effect.sh after baseline      (après le run)
set -euo pipefail
cd "$(git rev-parse --show-toplevel)"
repo=naqa92/ci-standards
branch=$(git rev-parse --abbrev-ref HEAD)

state() {
  echo "tags: $(gh api "repos/$repo/git/matching-refs/tags/v" --jq '[.[].ref] | sort | join(",")')"
  echo "releases: $(gh api "repos/$repo/releases" --jq '[.[].tag_name] | sort | join(",")')"
  echo "packages: $(gh api "users/${repo%%/*}/packages?package_type=container" --jq "[.[] | select(.repository.full_name == \"$repo\") | .name] | sort | join(\",\")")"
  echo "prs: $(gh pr list -R "$repo" --state open --json number,headRefName --jq "[.[] | select(.headRefName != \"$branch\") | .number] | sort | join(\",\")")"
}

case ${1:-} in
  before) state ;;
  after)
    base=${2:?usage: self-test-no-effect.sh after <baseline>}
    if diff <(cat "$base") <(state); then echo "ok: aucun effet hors PR de la branche $branch"; else echo "FAIL: le self-test a laissé un effet" >&2; exit 1; fi ;;
  *) echo "usage: self-test-no-effect.sh before|after <baseline>" >&2; exit 2 ;;
esac
