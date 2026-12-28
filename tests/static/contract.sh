#!/usr/bin/env bash
# Contrat des reusable workflows : surface publique, inputs/secrets déclarés, permissions par job, jamais `secrets: inherit`.
# À exécuter depuis la racine du repo : devbox run -- bash tests/static/contract.sh
set -euo pipefail
source "$(dirname "${BASH_SOURCE[0]}")/lib.sh"

# Surface publique : un reusable workflow par bloc ; tout nouveau bloc figure dans cette liste.
expected=(conformance publish-chart lint-node secrets-scan lint-python lint-go lint-rust lint-dotnet version build-scan-push release update-gitops checks terraform-check gitops-validate argocd-diff-preview)


for name in "${expected[@]}"; do
  f=".github/workflows/$name.yml"
  if [ ! -f "$f" ]; then err "$f absent"; continue; fi
  [ "$(yq "$is_call" "$f")" = true ] || err "$f n'expose pas on.workflow_call"
done

# Les paramètres de construction d'une image sont des chaînes de l'interface d'appel.
f=.github/workflows/build-scan-push.yml
for input in context dockerfile image-name platforms; do
  [ "$(yq ".on.workflow_call.inputs.\"$input\".type" "$f")" = string ] || err "$f : input '$input' (string) absent"
done

f=.github/workflows/checks.yml
if [ -f "$f" ]; then
  for input in language manifest working-directory tag-prefix audit-ignore; do
    [ "$(yq ".on.workflow_call.inputs.\"$input\".type" "$f")" = string ] || err "$f : input '$input' (string) absent"
  done
  for input in fail-on-findings check-release; do
    [ "$(yq ".on.workflow_call.inputs.\"$input\".type" "$f")" = boolean ] || err "$f : input '$input' (boolean) absent"
    [ "$(yq ".on.workflow_call.inputs.\"$input\".default" "$f")" = true ] || err "$f : input '$input' sans défaut true"
  done
  for output in secrets-findings lint-findings conformance-findings version; do
    [ "$(yq ".on.workflow_call.outputs | has(\"$output\")" "$f")" = true ] || err "$f : sortie '$output' absente"
  done
fi

f=.github/workflows/gitops-validate.yml
if [ -f "$f" ]; then
  [ "$(yq '.on.workflow_call.inputs."working-directory".type' "$f")" = string ] || err "$f : input 'working-directory' (string) absent"
  [ "$(yq '.on.workflow_call | has("secrets")' "$f")" = false ] || err "$f : aucun secret déclaré"
fi

# terraform-check : un répertoire et un mode de blocage en entrée, la présence de trouvailles en sortie, aucun secret.
f=.github/workflows/terraform-check.yml
if [ -f "$f" ]; then
  [ "$(yq '.on.workflow_call.inputs."working-directory".type' "$f")" = string ] || err "$f : input 'working-directory' (string) absent"
  [ "$(yq '.on.workflow_call.inputs."fail-on-findings".type' "$f")" = boolean ] || err "$f : input 'fail-on-findings' (boolean) absent"
  [ "$(yq '.on.workflow_call.inputs."fail-on-findings".default' "$f")" = false ] || err "$f : 'fail-on-findings' sans défaut false"
  [ "$(yq '.on.workflow_call.outputs | has("findings")' "$f")" = true ] || err "$f : sortie 'findings' absente"
  [ "$(yq '.on.workflow_call | has("secrets")' "$f")" = false ] || err "$f : aucun identifiant cloud en CI, aucun secret déclaré"
fi

for f in .github/workflows/*.yml; do
  [ -e "$f" ] || continue
  [ "$(yq "$is_call" "$f")" = true ] || continue

  name_of=$(basename "$f" .yml)
  missing=$(yq '.jobs | to_entries | .[] | select(.value | has("permissions") | not) | .key' "$f")
  [ -z "$missing" ] || err "$f : jobs sans bloc permissions : $(echo "$missing" | tr '\n' ' ')"

  # Le dépôt appelant choisit son runner par la variable CI_RUNNER ; absente, le job reste chez GitHub.
  # argocd-diff-preview crée un cluster kind dans le Docker du runner et reste sur une VM.
  if [ "$name_of" != argocd-diff-preview ]; then
    fixed=$(yq '.jobs | to_entries | .[] | select(.value."runs-on" | test("^\$\{\{ vars\.CI_RUNNER \|\| .ubuntu-(latest|slim). \}\}$") | not) | .key' "$f")
    [ -z "$fixed" ] || err "$f : jobs sans runs-on aiguillé par CI_RUNNER : $(echo "$fixed" | tr '\n' ' ')"
  fi

  for ref in $(grep -oE '\binputs\.[A-Za-z0-9_-]+' "$f" | sed 's/^inputs\.//' | sort -u); do
    [ "$(yq ".on.workflow_call.inputs | has(\"$ref\")" "$f")" = true ] || err "$f : input '$ref' utilisé mais non déclaré"
  done
  for ref in $(grep -oE '\bsecrets\.[A-Za-z0-9_-]+' "$f" | sed 's/^secrets\.//' | sort -u); do
    [ "$ref" = GITHUB_TOKEN ] && continue
    [ "$(yq ".on.workflow_call.secrets | has(\"$ref\")" "$f")" = true ] || err "$f : secret '$ref' utilisé mais non déclaré"
  done
done

if grep -rnE 'secrets:[[:space:]]*inherit' .github README.md docs 2>/dev/null; then
  err "'secrets: inherit' présent (voir lignes ci-dessus)"
fi

exit "$fail"
