#!/usr/bin/env bash
# Contrat statique de terraform-check : scanner Checkov épinglé par pyproject et uv.lock à hashes, sans Prisma Cloud ni PyPI à l'exécution, sans Trivy.
# À exécuter depuis la racine du repo : devbox run -- bash tests/static/terraform-guards.sh
set -euo pipefail
source "$(dirname "${BASH_SOURCE[0]}")/lib.sh"

wf=.github/workflows/terraform-check.yml
selftest=.github/workflows/self-test-terraform-check.yml
action_dir=.github/actions/terraform-check
[ -f "$wf" ] || { err "$wf absent"; exit "$fail"; }
action=$action_dir/action.yml
[ -f "$action" ] || { err "$action absent : le workflow appelle l'action composite \$/.github/actions/terraform-check"; exit "$fail"; }

[ "$(yq "$is_call" "$wf")" = true ] && [ "$(yq "$triggers | length" "$wf")" = 1 ] || err "$wf : workflow_call seul attendu"
[ "$(yq '.permissions | length' "$wf")" = 0 ] || err "$wf : permissions de premier niveau : {} attendu"
for job in $(yq '.jobs | keys | .[]' "$wf"); do
  [ "$(yq -o=json -I=0 ".jobs.\"$job\".permissions" "$wf")" = '{"contents":"read"}' ] || err "$wf : job '$job' : permissions contents: read seul attendu"
done
[ "$(yq '.on.workflow_call.inputs."fail-on-findings".default' "$wf")" = false ] || err "$wf : fail-on-findings informatif par défaut (false) attendu"

# Toute action externe est épinglée sur un SHA de 40 hex ; les actions du dépôt passent par `$/`.
for f in "$wf" "$action"; do
  for ref in $(yq '.. | select(has("uses")) | .uses' "$f" | grep -v '^null$' | grep -v '^---$' || true); do
    [[ $ref == \$/* || $ref =~ @[0-9a-f]{40}$ ]] || err "$f : '$ref' n'est pas épinglé sur un SHA de 40 hex"
  done
  runs=$(yq '.. | select(has("run")) | .run' "$f")
  ! grep -q '\${{' <<<"$runs" || err "$f : expression \${{ }} dans un run: (à passer par env)"
done

# Aucun Trivy, aucune action ni image Docker de scanner.
if grep -riE 'trivy|checkov-action|bridgecrewio|docker://|docker (run|pull)|^[[:space:]]*image:' "$wf" "$action" "$selftest"; then
  err "Trivy, checkov-action ou image Docker présent (voir lignes ci-dessus)"
fi

# Rien ne parle à Prisma Cloud.
if grep -riE 'BC_API_KEY|bc-api-key|prisma' "$wf" "$action"; then err "clé ou service Prisma Cloud référencé"; fi

# Terraform : l'archive téléchargée est vérifiée par son SHA-256 avant d'être décompressée.
tf=$(yq '.runs.steps[] | select((.run // "") | test("releases\\.hashicorp\\.com")) | .run' "$action")
[ -n "$tf" ] || err "$action : aucune étape ne télécharge Terraform depuis releases.hashicorp.com"
grep -qE 'sha256sum -c' <<<"$tf" || err "$action : l'archive Terraform n'est pas vérifiée par sha256sum -c"
grep -qE '\$\{?TERRAFORM_SHA256\}?' <<<"$tf" || err "$action : sha256sum -c ne lit pas TERRAFORM_SHA256"
before_unzip=${tf%%unzip*}
[[ $tf == *unzip* && $before_unzip == *'sha256sum -c'* ]] || err "$action : la vérification SHA-256 doit précéder unzip"

# Installation : uv sync sur le projet de l'action (pyproject + uv.lock à hashes), sans build de sdist, Python 3.15, config de l'appelant ignorée.
proj=$action_dir/pyproject.toml
lock=$action_dir/uv.lock
[ ! -e "$action_dir/requirements.txt" ] || err "$action_dir/requirements.txt subsiste : remplacé par pyproject.toml et uv.lock"
! grep -qE 'requirements\.txt|--require-hashes|uv pip|3\.13' "$action" || err "$action : référence à requirements.txt, --require-hashes, uv pip ou Python 3.13"
[ -f "$proj" ] && [ -f "$lock" ] || { err "$proj ou $lock absent"; exit "$fail"; }
install=$(yq '.runs.steps[] | select((.run // "") | test("uv sync")) | .run' "$action" | sed -e ':a' -e '/\\$/N; s/\\\n//; ta')
install_env=$(yq '.runs.steps[] | select((.run // "") | test("uv sync")) | (.env // {}) | to_entries | .[] | .key + "=" + (.value | tostring)' "$action")
[ -n "$install" ] || err "$action : aucune étape ne lance uv sync"
grep -qE 'uv sync .*--locked|uv sync --locked' <<<"$install" || err "$action : uv sync sans --locked"
grep -qE -- '--no-build( |$)' <<<"$install" || err "$action : uv sync sans --no-build (un sdist serait compilé)"
grep -q 'ACTION_PATH' <<<"$install" || err "$action : uv sync ne vise pas le projet de l'action (github.action_path)"
grep -qiE 'RUNNER_TEMP|runner\.temp' <<<"$install$install_env" || err "$action : le venv de Checkov n'est pas créé sous \$RUNNER_TEMP"
grep -qxF 'UV_NO_CONFIG=1' <<<"$install_env" || err "$action : l'installation lit l'uv.toml de l'appelant (UV_NO_CONFIG=1 absent)"
yq -p toml -o json "$proj" | jq -e '
  .project["requires-python"] == "==3.15.*"
  and any(.project.dependencies[]; test("^checkov==[0-9]+\\.[0-9]+\\.[0-9]+$"))
  and .tool.uv.package == false
  and (.tool.uv["override-dependencies"] | index("aiodns>=4")) != null' >/dev/null \
  || err "$proj : requires-python ==3.15.*, dépendance checkov==X.Y.Z exacte, [tool.uv] package = false et override-dependencies aiodns>=4 attendus"
want=$(yq -p toml '.project.dependencies[] | select(test("^checkov=="))' "$proj")
yq -p toml -o json "$lock" | jq -e --arg want "${want#checkov==}" '
  .["requires-python"] == "==3.15.*"
  and any(.package[]; .name == "checkov" and .version == $want)
  and any(.package[]; .name == "aiodns" and (.version | split(".")[0] | tonumber) >= 4)
  and ([.package[] | select((.source.virtual // .source.editable // null) == null)
       | select(((.sdist.hash // "") | test("^sha256:[0-9a-f]{64}$") | not) and (any((.wheels // [])[]; .hash | test("^sha256:[0-9a-f]{64}$")) | not))] | length) == 0' >/dev/null \
  || err "$lock : requires-python, checkov (version du pyproject), aiodns >= 4, ou hash sha256 d'un paquet manquant"
init=$(yq '.runs.steps[] | select(.name == "Terraform init") | .run' "$action")
grep -q -- '-lockfile=readonly' <<<"$init" || err "$action : terraform init sans -lockfile=readonly (le .terraform.lock.hcl de l'appelant doit être respecté)"
grep -q -- '-backend=false' <<<"$init" || err "$action : terraform init sans -backend=false"

# Scan : Prisma Cloud et PyPI coupés par options et environnement.
scan=$(yq '.runs.steps[] | select(.name == "Checkov scan") | (.run // "")' "$action")
scan_env=$(yq '.runs.steps[] | select(.name == "Checkov scan") | (.env // {} | to_entries | .[] | .key + "=" + (.value | tostring))' "$action")
grep -q -- '--skip-download' <<<"$scan" || err "$action : scan sans --skip-download"
grep -q -- '--skip-results-upload' <<<"$scan" || err "$action : scan sans --skip-results-upload"
grep -qxF 'CKV_SKIP_PACKAGE_UPDATE_CHECK=true' <<<"$scan_env" || err "$action : scan sans CKV_SKIP_PACKAGE_UPDATE_CHECK=true"
# Sans téléchargement, Checkov ne voit pas les ressources déclarées dans les modules du registre.
grep -q -- '--download-external-modules true' <<<"$scan" || err "$action : scan sans --download-external-modules true"
grep -q -- '--external-modules-download-path "$RUNNER_TEMP/' <<<"$scan" || err "$action : modules du scan téléchargés hors de \$RUNNER_TEMP"

exit "$fail"
