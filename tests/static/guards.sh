#!/usr/bin/env bash
# Chaque job d'un workflow propre à ci-standards porte la garde de dépôt ; les workflow_call seuls en sont exemptés.
# À exécuter depuis la racine du repo : devbox run -- bash tests/static/guards.sh
set -euo pipefail
source "$(dirname "${BASH_SOURCE[0]}")/lib.sh"

# Workflows propres attendus : tout workflow propre ajouté figure dans cette liste.
required=(lint self-test-secrets-scan self-test-lint-python self-test-lint-go self-test-lint-rust self-test-lint-dotnet self-test-version self-test-conformance self-test-build-scan-push self-test-terraform-check self-test-gitops-validate self-test-argocd-diff-preview)


for name in "${required[@]}"; do
  [ -f ".github/workflows/$name.yml" ] || err ".github/workflows/$name.yml absent"
done

for f in .github/workflows/*.yml; do
  [ -e "$f" ] || continue
  [ "$(yq "$is_call" "$f")" = true ] && continue
  for job in $(yq '.jobs | keys | .[]' "$f"); do
    if [[ "$f" = .github/workflows/self-test-argocd-diff-preview.yml ]]; then
      case "$job" in
        preview-synthetic-*|capture-synthetic-*)
          expect_if "$f" ".jobs.\"$job\".if" "github.repository == 'naqa92/ci-standards' && github.event_name == 'pull_request' && github.event.pull_request.head.repo.full_name == github.repository"
          continue
          ;;
        replay-diff-preview-push)
          expect_if "$f" ".jobs.\"$job\".if" "github.repository == 'naqa92/ci-standards' && github.event_name == 'push'"
          continue
          ;;
      esac
    fi
    expect_if "$f" ".jobs.\"$job\".if" "github.repository == 'naqa92/ci-standards'" "always() && github.repository == 'naqa92/ci-standards'"
  done
done

exit "$fail"
