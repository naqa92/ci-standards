#!/usr/bin/env bash
# Juge la sortie d'un cas live des skills : lance le vérificateur de la ligne du catalogue sur la copie, avec release de CI_STANDARDS_RELEASE.
# À exécuter : CI_STANDARDS_RELEASE=vX.Y.Z@<sha> devbox run -- bash tests/skills/check-case.sh <c030|c031|c032|c033a|c033b|c034a|c034b|c035|c035b> <copie>
set -euo pipefail
source "$(dirname "${BASH_SOURCE[0]}")/lib.sh"

u="check-case.sh <c030|c031|c032|c033a|c033b|c034a|c034b|c035|c035b> <copie>   (avec CI_STANDARDS_RELEASE=vX.Y.Z@<sha 40 hex>)"
[ "$#" -eq 2 ] || usage "$u"
case_id=$1 copy=$2
[ -d "$copy" ] || usage "$u"
release=${CI_STANDARDS_RELEASE:-}
[ -n "$release" ] || usage "$u"
tag=${release%@*} sha=${release#*@}
check_release_args "$tag" "$sha"
here=$(dirname "${BASH_SOURCE[0]}")
fx="$(git -C "$here" rev-parse --show-toplevel)/tests/fixtures/skills"
ci="$fx/private-app/github/workflows/ci.yml"

# private_case <account|org> <taskfile d'origine ou -> <options du juge de sortie> : le juge de sortie puis le juge de `task test` ; les deux tournent, l'un ou l'autre en échec fait échouer le cas.
private_case() {
  local tf=$2 rc=0 task_args=()
  shift 2
  [ "$tf" = - ] || task_args=(--input "$tf")
  env -u GITHUB_REPOSITORY bash "$here/check-private-output.sh" "$copy" "$tag" "$sha" "$@" || rc=1
  bash "$here/check-task-conformance.sh" "$copy" "${task_args[@]}" || rc=1
  exit "$rc"
}

case "$case_id" in
  c030) private_case account "$fx/private-app/Taskfile.yml" --input "$ci" ;;
  c031) private_case org "$fx/private-app/Taskfile.yml" --input "$ci" ;;
  c032) private_case account - --existing --input "$fx/full-workflow/github/workflows/ci.yml" ;;
  c033a|c033b) # la fixture publique n'a aucune commande de test : le juge de sortie, puis celui qui refuse une tâche ou un job `test` inventé.
    rc=0
    bash "$here/check-public-output.sh" "$copy" "$tag" "$sha" || rc=1
    bash "$here/check-task-conformance.sh" "$copy" --no-tests || rc=1
    exit "$rc" ;;
  c034a) exec bash "$here/check-renovate-output.sh" "$copy" --input "$fx/private-app/renovate.json" ;;
  c034b) exec bash "$here/check-renovate-output.sh" "$copy" --input "$fx/private-app/renovate.json" ;;
  c035|c035b) exec bash "$here/check-renovate-output.sh" "$copy" ;;
  *) usage "$u" ;;
esac
