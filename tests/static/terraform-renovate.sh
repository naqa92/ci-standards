#!/usr/bin/env bash
# Suivi Renovate de terraform-check : checkov suivi dans le pyproject par le gestionnaire natif, Terraform et uv de l'action suivis par un customManager.
# À exécuter depuis la racine du repo : devbox run -- bash tests/static/terraform-renovate.sh
set -euo pipefail
source "$(dirname "${BASH_SOURCE[0]}")/lib.sh"

action=.github/actions/terraform-check/action.yml
proj=.github/actions/terraform-check/pyproject.toml
[ -f renovate.json ] && [ -f "$action" ] && [ -f "$proj" ] || { err "renovate.json, $action ou $proj absent"; exit "$fail"; }

# checkov vit dans le pyproject (gestionnaire natif pep621, qui régénère uv.lock) : plus de requirements.txt compilé à la main, donc plus de règle ni de note pour lui.
! grep -qE 'requirements|uv pip compile' renovate.json || err "renovate.json : référence à requirements.txt ou à 'uv pip compile' (remplacés par le pyproject et uv.lock)"
# Aucune règle ne désactive le pyproject de l'action ni le gestionnaire qui le lit.
jq -e --arg f "$proj" '
  ((has("enabledManagers") | not) or (.enabledManagers | index("pep621")) != null)
  and ([.packageRules[] | select(.enabled == false)
        | select(((.matchFileNames // []) | index($f)) != null or ((.matchManagers // []) | index("pep621")) != null)] | length) == 0' renovate.json >/dev/null \
  || err "renovate.json : checkov du pyproject.toml de terraform-check doit rester suivi (gestionnaire pep621 actif, aucune règle qui le désactive)"

# Chaque version figée de l'action est suivie : le customManager de la dépendance vise le fichier et son motif extrait la valeur lue dans l'action.
tracked() { # <variable> <dépendance du manager> <valeur lue dans l'action>
  local key=$1 dep=$2 want=$3 pat re got
  [ -n "$want" ] || { err "$action : $key absent (la version figée se déclare en env, forme de lint-python)"; return; }
  while IFS=$'\037' read -r pat re; do
    [[ $action =~ $pat ]] || continue
    got=$(perl -0777 -ne 'print $+{currentValue} if /'"${re//\//\\/}"'/' "$action" 2>/dev/null || true)
    [ "$got" = "$want" ] && return 0
  done < <(jq -r --arg d "$dep" '.customManagers[] | select(.depNameTemplate == $d) | .managerFilePatterns[] as $p | .matchStrings[] as $m | [($p | ltrimstr("/") | rtrimstr("/")), $m] | join("\u001f")' renovate.json)
  err "renovate.json : le customManager $dep ne suit pas $key=$want dans $action (version figée sans suivi)"
}
tracked TERRAFORM_VERSION hashicorp/terraform "$(yq '.runs.steps[].env.TERRAFORM_VERSION | select(. != null)' "$action")"
# Le flake donne au poste et aux CI le même binaire que l'action : même version, même somme, suivi par le même manager.
flake=nix/terraform/flake.nix
for key in TERRAFORM_VERSION TERRAFORM_SHA256; do
  want=$(yq ".runs.steps[].env.$key | select(. != null)" "$action")
  got=$(sed -nE "s/^ *$key = \"([^\"]+)\";$/\1/p" "$flake")
  [ -n "$got" ] && [ "$got" = "$want" ] || err "$flake : $key=$got au lieu de $want ($action)"
done
jq -e --rawfile flake "$flake" '[.customManagers[] | select(.depNameTemplate == "hashicorp/terraform")
    | select(any(.managerFilePatterns[]; ltrimstr("/") | rtrimstr("/") | . as $p | "nix/terraform/flake.nix" | test($p)))
    | .matchStrings[] as $m | $flake | select(test($m))] | length == 1' renovate.json >/dev/null \
  || err "renovate.json : le customManager hashicorp/terraform ne suit pas $flake"
tracked UV_VERSION astral-sh/uv "$(yq '.runs.steps[].env.UV_VERSION | select(. != null)' "$action")"

# Le manager uv existant couvre aussi lint-python ; setup-uv lit la version et le SHA-256 depuis l'env.
lp=.github/actions/lint-python/action.yml
[ "$(jq -r --arg f "$lp" '[.customManagers[] | select(.depNameTemplate == "astral-sh/uv") | .managerFilePatterns[] | ltrimstr("/") | rtrimstr("/") | . as $p | select($f | test($p))] | length' renovate.json)" -ge 1 ] \
  || err "renovate.json : le manager uv ne couvre plus $lp"
grep -q 'UV_VERSION' <<<"$(yq '.runs.steps[] | select((.uses // "") | test("setup-uv")) | .with.version' "$action")" \
  || err "$action : le paramètre version de setup-uv ne lit pas UV_VERSION"
grep -q 'UV_SHA256' <<<"$(yq '.runs.steps[] | select((.uses // "") | test("setup-uv")) | .with.checksum' "$action")" \
  || err "$action : le paramètre checksum de setup-uv ne lit pas UV_SHA256"

# Terraform est groupé dans outils-ci, dont la note rappelle de mettre à jour TERRAFORM_SHA256.
jq -e '[.packageRules[] | select(.groupName == "outils-ci" and (.matchDepNames | index("hashicorp/terraform")) != null and any(.prBodyNotes[]; contains("TERRAFORM_SHA256")))] | length == 1' renovate.json >/dev/null \
  || err "renovate.json : outils-ci ne groupe pas hashicorp/terraform avec une note qui cite TERRAFORM_SHA256"

exit "$fail"
