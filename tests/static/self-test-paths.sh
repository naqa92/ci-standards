#!/usr/bin/env bash
# self-test-<bloc>.yml : chaque self-test ne se déclenche que sur les fichiers qu'il éprouve, et ses runs de PR périmés s'annulent.
# À exécuter depuis la racine du repo : devbox run -- bash tests/static/self-test-paths.sh
set -euo pipefail
source "$(dirname "${BASH_SOURCE[0]}")/lib.sh"

# Fichiers du dépôt lus par une action composite hors de son dossier : le juge de conformance lit le preset à la racine.
declare -A reads_outside=([conformance]=default.json)

group='${{ github.workflow }}-${{ github.ref }}'
cancel="\${{ github.event_name == 'pull_request' }}"

# covered <chemin> : le chemin est l'un des filtres, ou se trouve sous un filtre `<dossier>/**`.
covered() {
  local x=$1 p
  for p in "${paths[@]}"; do
    case $p in
      */'**') [[ $x == "${p%/\*\*}" || $x == "${p%/\*\*}"/* ]] && return 0 ;;
      *) [ "$x" = "$p" ] && return 0 ;;
    esac
  done
  return 1
}

target=${1:-}
if [ -n "$target" ]; then
  selftest_files=(".github/workflows/self-test-$target.yml")
  [ -f "${selftest_files[0]}" ] || { err "${selftest_files[0]} absent"; exit "$fail"; }
fi

[ -f "${selftest_files[0]}" ] || { echo "FAIL: aucun .github/workflows/self-test-*.yml" >&2; exit 1; }

for f in "${selftest_files[@]}"; do
  name=$(basename "$f" .yml)
  [ "$(yq '.name' "$f")" = "$name" ] || err "$f : name '$(yq '.name' "$f")' au lieu de '$name'"
  [ "$(yq -o=json '.on.pull_request.paths' "$f")" = "$(yq -o=json '.on.push.paths' "$f")" ] || err "$f : filtres paths différents entre pull_request et push"
  [ "$(yq '.concurrency.group' "$f")" = "$group" ] || err "$f : concurrency.group '$(yq '.concurrency.group' "$f")' au lieu de '$group'"
  [ "$(yq '.concurrency.cancel-in-progress' "$f")" = "$cancel" ] || err "$f : cancel-in-progress '$(yq '.concurrency.cancel-in-progress' "$f")' au lieu de '$cancel'"

  mapfile -t paths < <(yq '.on.pull_request.paths[]' "$f")
  [ "${#paths[@]}" -gt 0 ] || { err "$f : aucun filtre paths"; continue; }

  needed=("$f")
  for wf in $(yq '.jobs[].uses // ""' "$f" | sed -n 's#^\$/##p' | sort -u); do
    needed+=("$wf")
    for action in $(yq '.jobs[].steps[].uses // ""' "$wf" | sed -n 's#^\$/\.github/actions/##p' | sort -u); do
      needed+=(".github/actions/$action/action.yml")
      while IFS= read -r dependency; do needed+=("$dependency"); done < <(git ls-files -- ".github/actions/$action")
      [ -z "${reads_outside[$action]:-}" ] || needed+=("${reads_outside[$action]}")
    done
  done
  for dir in $(yq '.jobs[].with // {} | to_entries | .[].value' "$f" | grep '^tests/' || true); do needed+=("$dir"); done
  for input in $(yq '.jobs[].strategy.matrix.include[] | .[] | select(tag == "!!str")' "$f" | grep '^tests/' || true); do needed+=("$input"); done
  if [ "$name" = self-test-build-scan-push ]; then
    for unrelated in README.md tests/fixtures/version/build-branches.sh .github/workflows/lint-python.yml; do
      if covered "$unrelated"; then err "$f : un changement de '$unrelated' déclenche le self-test image"; fi
    done
  fi
  if [ "$name" = self-test-publish-chart ]; then
    needed+=(.github/workflows/publish-chart.yml devbox.json devbox.lock tests/static/lib.sh
      tests/fixtures/chart/api/Chart.yaml tests/fixtures/chart/worker/Chart.yaml
      tests/fixtures/chart/invalid/Chart.yaml tests/fixtures/chart/invalid/templates/configmap.yaml)
    for unrelated in README.md tests/fixtures/image/clean/Dockerfile .github/workflows/lint-python.yml; do
      if covered "$unrelated"; then err "$f : un changement de '$unrelated' déclenche le self-test chart"; fi
    done
  fi
  if [ "$name" = self-test-argocd-diff-preview ]; then
    needed+=(.github/workflows/argocd-diff-preview.yml .github/workflows/gitops-validate.yml devbox.json devbox.lock
      tests/static/lib.sh tests/checks/expressions.mjs tests/checks/replay.mjs tests/argocd-diff-preview/parity.sh)
    while IFS= read -r fixture; do needed+=("$fixture"); done < <(git ls-files -- tests/fixtures/argocd-diff-preview)
    for unrelated in README.md tests/fixtures/lint/clean/app.py .github/workflows/lint-python.yml; do
      if covered "$unrelated"; then err "$f : un changement de '$unrelated' déclenche le self-test de diff"; fi
    done
  fi
  if [ "$name" = self-test-gitops-validate ]; then
    needed+=(.github/workflows/gitops-validate.yml devbox.json devbox.lock
      tests/static/lib.sh tests/checks/replay.mjs tests/checks/expressions.mjs tests/gitops-validate/parity.sh
      .github/actions/terraform-check/pyproject.toml .github/actions/terraform-check/uv.lock)
    while IFS= read -r fixture; do needed+=("$fixture"); done < <(git ls-files -- tests/fixtures/gitops-validate)
    for unrelated in README.md tests/fixtures/lint/clean/app.py .github/workflows/lint-python.yml; do
      if covered "$unrelated"; then err "$f : un changement de '$unrelated' déclenche le self-test GitOps"; fi
    done
  fi
  if [ "$name" = self-test-terraform-check ]; then
    needed+=(.github/workflows/terraform-check.yml tests/fixtures/terraform/clean/main.tf tests/fixtures/terraform/badformat/main.tf
      tests/fixtures/terraform/badformat/modules/x/main.tf tests/fixtures/terraform/invalid/main.tf tests/fixtures/terraform/misconfig/main.tf
      .github/actions/terraform-check/pyproject.toml .github/actions/terraform-check/uv.lock)
    for unrelated in README.md tests/fixtures/lint/clean/app.py .github/workflows/lint-python.yml; do
      if covered "$unrelated"; then err "$f : un changement de '$unrelated' déclenche le self-test Terraform"; fi
    done
  fi
  if [ "$name" = self-test-lint-node ]; then
    needed+=(.github/workflows/lint-node.yml tests/fixtures/lint-node/*/* tests/fixtures/lint-node/pnpm/.prettierignore tests/fixtures/lint-node/yarn/.yarnrc.yml)
    for unrelated in README.md tests/fixtures/lint/clean/app.py .github/workflows/lint-python.yml; do
      if covered "$unrelated"; then err "$f : un changement de '$unrelated' déclenche le self-test Node"; fi
    done
  fi
  if [ "$name" = self-test-deploy-cloudflare ]; then
    needed+=(.github/workflows/deploy-cloudflare.yml tests/fixtures/cloudflare/worker/*)
    cloudflare_replay=$(yq '[.jobs[].steps[].run // "" | select(test("tests/deploy-cloudflare/parity"))] | length > 0' "$f")
    if [ "$cloudflare_replay" = true ]; then
      needed+=(devbox.json devbox.lock tests/static/lib.sh tests/deploy-cloudflare/replay.mjs)
    fi
    for unrelated in README.md tests/fixtures/lint/clean/app.py .github/workflows/lint-node.yml; do
      if covered "$unrelated"; then err "$f : un changement de '$unrelated' déclenche le self-test Cloudflare"; fi
    done
  fi
  for script in $(yq '.jobs[].steps[].run // ""' "$f" | grep -oE 'tests/[A-Za-z0-9_./-]+\.sh' || true); do needed+=("$script"); done

  if [ "$name" = self-test-checks ]; then
    needed+=(.github/workflows/checks.yml default.json)
    for path in $(yq '.jobs[].with // {} | to_entries | .[].value' "$f" | grep '^tests/fixtures/' || true); do
      while IFS= read -r fixture; do needed+=("$fixture"); done < <(git ls-files -- "$path")
    done
    for unrelated in README.md .github/workflows/deploy-cloudflare.yml tests/fixtures/chart/api/Chart.yaml; do
      if covered "$unrelated"; then err "$f : un changement de '$unrelated' déclenche le self-test checks"; fi
    done
  fi

  for x in "${needed[@]}"; do covered "$x" || err "$f : '$x' n'est couvert par aucun filtre paths"; done
done

[ -z "$target" ] || exit "$fail"

dups=$(for f in "${selftest_files[@]}"; do yq '.jobs | keys | .[]' "$f"; done | sort | uniq -d)
[ -z "$dups" ] || err "nom de job présent dans plusieurs self-test : $dups"

lint=.github/workflows/lint.yml
[ "$(yq '.concurrency.group' "$lint")" = "$group" ] || err "$lint : concurrency.group attendu '$group'"
[ "$(yq '.concurrency.cancel-in-progress' "$lint")" = "$cancel" ] || err "$lint : cancel-in-progress attendu '$cancel'"

exit "$fail"
