#!/usr/bin/env bash
# Les applications publiques utilisent les mêmes références que les applications privées.
# À exécuter : devbox run -- bash tests/skills/check-public-output.sh <repo> <tag> <sha>
set -euo pipefail
source "$(dirname "${BASH_SOURCE[0]}")/lib.sh"

u="check-public-output.sh <repo> <vX.Y.Z> <sha 40 hex>"
[ "$#" -eq 3 ] || usage "$u"
repo=$1 tag=$2 sha=$3
check_release_args "$tag" "$sha"
dir="$repo/.github/workflows"
[ -d "$dir" ] || { echo "FAIL: $dir absent" >&2; exit 1; }

ci="$dir/ci.yml"
[ -f "$ci" ] || { echo "FAIL: ci.yml absent" >&2; exit 1; }
for block in secrets-scan lint-python; do
  expected="naqa92/ci-standards/.github/workflows/$block.yml@$sha"
  EXPECTED=$expected TAG=$tag yq -e '[.jobs[].uses | select(. == strenv(EXPECTED) and line_comment == strenv(TAG))] | length == 1' "$ci" >/dev/null || err "appel $block absent ou mal épinglé"
  [ ! -e "$dir/$block.yml" ] || err "copie locale de $block"
done
while IFS= read -r line; do
  [ -z "$line" ] || err "uses: ./ au lieu de uses: \$/.github/workflows/<bloc>.yml : $line"
done < <(grep -rhE '^[[:space:]]*(-[[:space:]]+)?uses:[[:space:]]+\./' "$dir" || true)
while IFS= read -r line; do
  err "ignore zizmor self-repository : $line"
done < <(grep -rhF 'zizmor: ignore[self-repository]' "$dir" || true)
w="$repo/docs/WORKAROUNDS.md"
if [ -f "$w" ] && grep -qE 'uses: \./|self-repository' "$w"; then
  err "docs/WORKAROUNDS.md : entrée des appels 'uses: ./' périmée, utiliser les appels épinglés"
fi

# Hook local : `.githooks/pre-commit` exécutable lance gitleaks sur l'index, que `devbox.json` épingle à une version exacte.
# Le comportement est jugé, quelle que soit la forme de l'appel : dans une copie temporaire, des factices de gitleaks, zizmor, uv et devbox
# (sortie 0) passent en tête du PATH ; le hook s'exécute avec un fichier indexé et gitleaks doit avoir reçu `git --pre-commit`.
hook="$repo/.githooks/pre-commit"
if [ ! -f "$hook" ]; then err ".githooks/pre-commit absent"
else
  [ -x "$hook" ] || err ".githooks/pre-commit n'est pas exécutable"
  tmp=$(mktemp -d)
  mkdir "$tmp/bin" "$tmp/repo"
  cp -a "$repo/." "$tmp/repo/"
  printf '#!/bin/sh\nprintf "%%s\\n" "$*" >>"%s/gitleaks.args"\nexit 0\n' "$tmp" >"$tmp/bin/gitleaks"
  printf '#!/bin/sh\nexit 0\n' >"$tmp/bin/zizmor"
  cp "$tmp/bin/zizmor" "$tmp/bin/uv"
  printf '#!/bin/sh\n[ "${1:-}" = run ] && shift\n[ "${1:-}" = -- ] && shift\nexec "$@"\n' >"$tmp/bin/devbox"
  chmod +x "$tmp/bin/"*
  : >"$tmp/gitleaks.args"
  (
    cd "$tmp/repo"
    unset GIT_DIR GIT_WORK_TREE GIT_INDEX_FILE
    [ -d .git ] || git init -q .
    echo "probe" >probe.txt
    git add probe.txt
    PATH="$tmp/bin:$PATH" sh "$hook" >/dev/null 2>&1 || true
  )
  grep -qE '^git( .*)? --pre-commit( |$)' "$tmp/gitleaks.args" \
    || err ".githooks/pre-commit : gitleaks n'est pas appelé avec 'git --pre-commit' à l'exécution du hook"
  rm -rf "$tmp"
fi
if [ ! -f "$repo/devbox.json" ]; then err "devbox.json absent : gitleaks n'est pas épinglé"
else
  [ "$(yq '(.packages // []) | map(select(test("^gitleaks@[0-9]+[.][0-9]+[.][0-9]+$"))) | length > 0' "$repo/devbox.json")" = true ] \
    || err "devbox.json : gitleaks@X.Y.Z absent de packages"
fi

exit "$fail"
