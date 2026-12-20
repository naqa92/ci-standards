#!/usr/bin/env bash
# Aucun job du self-test n'est censé échouer ; chaque workflow qui scanne expose fail-on-findings, l'output findings et l'étape finale qui échoue.
# À exécuter depuis la racine du repo : devbox run -- bash tests/static/fail-on-findings.sh
set -euo pipefail
source "$(dirname "${BASH_SOURCE[0]}")/lib.sh"

# Workflows qui scannent : tout workflow qui en ajoute un figure dans cette liste.
scanning=(secrets-scan lint-python lint-go lint-rust lint-dotnet build-scan-push lint-node terraform-check gitops-validate)


st=$(mktemp)
trap 'rm -f "$st"' EXIT
selftest_merged "$st"

# (a) self-test : aucun verdict « failure » attendu, aucun continue-on-error ; chaque appel en `fail-on-findings: false` est lu par son output.
if grep -nE "\bfailure\b|continue-on-error" "$st"; then
  err "self-test : un job est censé échouer (voir lignes ci-dessus)"
fi
for job in $(yq '.jobs | to_entries | .[] | select(.value.with."fail-on-findings" == false) | .key' "$st"); do
  call=$(yq ".jobs.\"$job\".uses" "$st")
  outputs=(findings)
  if [ "$call" = '$/.github/workflows/checks.yml' ]; then outputs=(secrets-findings lint-findings conformance-findings); fi
  for output in "${outputs[@]}"; do
    grep -qF "needs.$job.outputs.$output" "$st" || err "self-test : job '$job' en fail-on-findings: false dont l'output $output n'est lu par aucun job"
  done
done

# (b) reusable workflows.
for s in "${scanning[@]}"; do [ -f ".github/workflows/$s.yml" ] || err ".github/workflows/$s.yml absent"; done
for f in .github/workflows/*.yml; do
  [ -e "$f" ] || continue
  name=$(basename "$f" .yml)
  declares=$(yq '.on.workflow_call.inputs | has("fail-on-findings")' "$f" 2>/dev/null || echo false)
  required=false
  for s in "${scanning[@]}"; do [ "$s" = "$name" ] && required=true; done
  if [ "$declares" != true ]; then
    [ "$required" = true ] && err "$f : input fail-on-findings absent"
    continue
  fi
  [ "$(yq '.on.workflow_call.inputs."fail-on-findings".type' "$f")" = boolean ] || err "$f : fail-on-findings n'est pas un boolean"
  default=true
  case "$name" in terraform-check|gitops-validate) default=false ;; esac
  [ "$(yq '.on.workflow_call.inputs."fail-on-findings".default' "$f")" = "$default" ] || err "$f : fail-on-findings sans défaut $default"
  [ "$name" != checks ] || continue
  [ "$(yq '.on.workflow_call.outputs | has("findings")' "$f")" = true ] || err "$f : output findings absent"
  implementation=$f steps='.jobs[].steps' findings='.jobs[].outputs.findings'
  if [[ "$name" = secrets-scan || "$name" = lint-python || "$name" = lint-go || "$name" = lint-rust || "$name" = lint-dotnet || "$name" = lint-node || "$name" = terraform-check ]]; then
    action=$(workflow_action "$f")
    if [ -n "$action" ]; then
      implementation="${action#\$/}/action.yml"
      steps='.runs.steps'
      findings='.outputs.findings.value'
    fi
  fi
  source_step() { yq "$steps[] | $1" "$implementation"; }
  if [ "$name" = gitops-validate ]; then
    # Le rejeu distingue un constat Checkov d’un échec technique ; le statut d’une étape ne suffit pas.
    inst=$(source_step 'select((.name // "") | test("(?i)install|setup")) | select(.continue-on-error != true) | .name')
    [ -n "$inst" ] || err "$f : aucune installation d’outil bloquante"
    continue
  fi
  [ -n "$(source_step 'select(.continue-on-error == true) | .name')" ] || err "$f : aucune étape de scan en continue-on-error"
  # `findings` ne se calcule que sur l'issue de l'étape de scan : un échec de téléchargement ne doit pas passer pour un secret trouvé.
  ids=$(yq "$findings // \"\"" "$implementation" | { grep -oE 'steps\.[A-Za-z0-9_-]+\.outcome' || true; } | sed -E 's/^steps\.(.*)\.outcome$/\1/' | sort -u)
  [ -n "$ids" ] || err "$f : le output findings du job ne dérive d'aucun steps.<id>.outcome"
  for id in $ids; do
    run=$(source_step "select(.id == \"$id\") | .run // \"\"")
    [ -z "$(source_step "select(.id == \"$id\") | .uses // \"\"")" ] || err "$f : l'étape '$id' (source de findings) est une action : l'installation de l'outil doit être une étape distincte"
    if grep -qE 'curl|wget|sha256sum|tar |astral\.sh/uv|pip install' <<<"$run"; then err "$f : l'étape '$id' (source de findings) télécharge aussi l'outil : un échec de téléchargement compterait comme un secret"; fi
    [ "$(source_step "select(.id == \"$id\") | .continue-on-error")" = true ] || err "$f : l'étape '$id' n'est pas en continue-on-error"
    # Une étape source ne prépare rien : ni installation ni synchronisation de dépendances (un `uv sync` raté compterait comme une violation de règle).
    # `uv run` y passe `--no-sync` ; l'environnement vient de l'étape `Install dependencies`.
    if grep -qE 'uv (sync|pip|python install|tool install)|pip3? install|npm (ci|install)|apt(-get)? install' <<<"$run"; then err "$f : l'étape '$id' (source de findings) installe ou synchronise des dépendances : à faire dans une étape distincte"; fi
    if grep -vqE 'uv run (.* )?--no-sync ' < <(grep -E 'uv run' <<<"$run"); then err "$f : l'étape '$id' (source de findings) lance 'uv run' sans --no-sync : il synchroniserait l'environnement"; fi
  done
  # Tout workflow qui scanne installe son outil dans une étape distincte (nom Install/Setup), sans continue-on-error : un échec d'installation fait échouer le job.
  inst=$(source_step 'select((.name // "") | test("(?i)install|setup")) | select(.continue-on-error != true) | .name')
  [ -n "$inst" ] || err "$f : l'installation de l'outil n'est pas une étape distincte (nom Install/Setup) sans continue-on-error"
  # `findings` vaut vrai si l'une des étapes sources échoue (une seule : `T && 'true' || 'false'`) ; l'étape finale teste l'input puis ce même OU entre parenthèses.
  n=$(echo "$ids" | wc -l)
  out=$(yq "$findings | select(. != null)" "$implementation" | sed -E 's/^\$\{\{[[:space:]]*//; s/[[:space:]]*\}\}$//')
  skel=$(echo "$out" | sed -E "s/steps\.[A-Za-z0-9_-]+\.outcome == 'failure'/T/g")
  if [ "$n" -gt 1 ]; then
    want="(T$(printf ' || T%.0s' $(seq 2 "$n"))) && 'true' || 'false'"
  else
    want="T && 'true' || 'false'"
  fi
  [ "$skel" = "$want" ] || err "$f : output findings : '$out' n'est pas le OU des $n étapes sources, de la forme $want (T = steps.<id>.outcome == 'failure')"
  if [ "$name" = lint-python ]; then
    # Forme unique : l'étape `Install dependencies` (sans continue-on-error) fait `uv sync --frozen` et vérifie que le ruff du venv existe ; sans cela un ruff absent du lock tomberait sur un autre ruff du PATH ou donnerait findings=true.
    deps=$(source_step 'select(.name == "Install dependencies") | select(.continue-on-error != true) | .run // ""')
    grep -qE 'uv sync --frozen' <<<"$deps" || err "$f : pas d'étape 'Install dependencies' sans continue-on-error qui lance 'uv sync --frozen'"
    grep -qE 'bin/ruff' <<<"$deps" || err "$f : l'étape 'Install dependencies' ne vérifie pas l'existence de bin/ruff dans le venv"
    # Les IDs d'avis à écarter (sans correctif) : input chaîne `audit-ignore`, IDs séparés par des blancs, passés à l'étape audit par l'env AUDIT_IGNORE en `--ignore-until-fixed <id>`.
    [ "$(yq '.on.workflow_call.inputs."audit-ignore".type' "$f")" = string ] || err "$f : input audit-ignore (string) absent"
    [ "$(yq '.on.workflow_call.inputs."audit-ignore".default // "x"' "$f")" = "" ] || err "$f : audit-ignore sans défaut vide"
    [ "$(source_step 'select(.id == "audit") | .env.AUDIT_IGNORE // ""')" = '${{ inputs.audit-ignore }}' ] || err "$f : l'étape audit ne reçoit pas audit-ignore par env AUDIT_IGNORE"
    grep -qE -- '--ignore-until-fixed' <<<"$(source_step 'select(.id == "audit") | .run // ""')" || err "$f : l'étape audit ne passe pas les IDs en --ignore-until-fixed"
    [ "$n" -eq 2 ] || err "$f : findings doit dériver de deux étapes sources (ruff et uv audit), pas $n"
    for tool in 'ruff' 'uv audit'; do
      found=false
      for id in $ids; do grep -q "$tool" <<<"$(source_step "select(.id == \"$id\") | .run // \"\"")" && found=true; done
      [ "$found" = true ] || err "$f : aucune étape source de findings ne lance $tool"
    done
  fi
  if [ "$name" = build-scan-push ]; then
    # Forme unique : job `build-scan` (construit, scanne, expose findings) puis job `push`. Dans `build-scan`, dans l'ordre : Buildx, étape `build`
    # (action Docker épinglée, sans continue-on-error : un build raté fait échouer le job, il ne devient pas findings=true), `Install Grype`
    # (action de téléchargement épinglée, version explicite, sans continue-on-error), mise à jour de la base de vulnérabilités dans une étape
    # distincte sans continue-on-error, puis l'étape source `scan` qui ne fait que scanner (seuil HIGH, vulnérabilités corrigées seulement).
    steps=".jobs.\"build-scan\".steps"
    [ "$(yq "[$steps[] | select(.id == \"scan\")] | length" "$f")" = 1 ] || err "$f : le job build-scan n'a pas exactement une étape id 'scan'"
    idx() { local all; all=$(yq "$steps | to_entries | .[] | select($1) | .key" "$f"); echo "${all%%$'\n'*}"; }
    i_build=$(idx '.value.id == "build"'); i_inst=$(idx '.value.name == "Install Grype"'); i_db=$(idx '(.value.run // "") | test("db update")'); i_scan=$(idx '.value.id == "scan"')
    for v in "$i_build" "$i_inst" "$i_db" "$i_scan"; do [ -n "$v" ] || { err "$f : build-scan doit porter les étapes build, Install Grype, mise à jour de la base (db update) et scan"; continue 2; }; done
    [ "$i_build" -lt "$i_inst" ] && [ "$i_inst" -lt "$i_db" ] && [ "$i_db" -lt "$i_scan" ] || err "$f : ordre attendu des étapes de build-scan : build, Install Grype, db update, scan"
    [[ "$(yq "$steps[$i_build].uses" "$f")" =~ ^docker/build-push-action@[0-9a-f]{40}$ ]] || err "$f : l'étape build n'est pas docker/build-push-action épinglée par SHA"
    [ "$(yq "$steps[$i_build].with.push" "$f")" = false ] || err "$f : l'étape build pousse (push: false attendu)"
    [ "$(yq "$steps[$i_build].with.load" "$f")" = true ] || err "$f : l'étape build ne charge pas l'image (load: true attendu, le scan lit l'image locale)"
    [[ "$(yq "$steps[$i_inst].uses" "$f")" =~ ^anchore/scan-action/download-grype@[0-9a-f]{40}$ ]] || err "$f : Install Grype n'est pas anchore/scan-action/download-grype épinglée par SHA"
    [[ "$(yq "$steps[$i_inst].with.\"grype-version\"" "$f")" =~ ^v[0-9]+\.[0-9]+\.[0-9]+$ ]] || err "$f : Install Grype sans grype-version explicite vX.Y.Z"
    for i in "$i_build" "$i_inst" "$i_db"; do
      [ "$(yq "$steps[$i].continue-on-error // false" "$f")" = false ] || err "$f : l'étape '$(yq "$steps[$i].name" "$f")' est en continue-on-error : son échec deviendrait findings=true"
    done
    [ "$(yq "$steps[$i_inst].id" "$f")" = grype ] || err "$f : Install Grype sans id 'grype'"
    [ "$(yq "$steps[$i_scan].env.GRYPE" "$f")" = '${{ steps.grype.outputs.cmd }}' ] || err "$f : l'étape scan ne reçoit pas le Grype installé par env GRYPE: \${{ steps.grype.outputs.cmd }}"
    [ "$(yq "$steps[$i_scan].env.GRYPE_DB_AUTO_UPDATE" "$f")" = false ] || err "$f : l'étape scan ne désactive pas la mise à jour de la base (GRYPE_DB_AUTO_UPDATE: \"false\") : un échec réseau compterait comme une vulnérabilité"
    scan=$(yq "$steps[$i_scan].run // \"\"" "$f")
    grep -qE -- '--only-fixed' <<<"$scan" || err "$f : l'étape scan ne retient pas les seules vulnérabilités corrigées (--only-fixed) : une vulnérabilité sans correctif bloquerait le build"
    grep -qE -- '--fail-on[ =]high' <<<"$scan" || err "$f : l'étape scan n'a pas le seuil HIGH (--fail-on high)"
    grep -qE 'docker (build|buildx|pull|push|login)' <<<"$scan" && err "$f : l'étape scan construit, tire ou pousse : elle ne fait que scanner"
    [ "$(yq '.jobs."build-scan".outputs.findings' "$f")" = "\${{ steps.scan.outcome == 'failure' && 'true' || 'false' }}" ] || err "$f : output findings du job build-scan : forme attendue \${{ steps.scan.outcome == 'failure' && 'true' || 'false' }}"
    [ "$(yq '.on.workflow_call.outputs.findings.value' "$f")" = '${{ jobs.build-scan.outputs.findings }}' ] || err "$f : l'output findings du workflow ne reprend pas celui du job build-scan"
    expect_if "$f" "$steps[-1].if" "inputs.fail-on-findings && steps.scan.outcome == 'failure'"
  fi
  if [ "$name" = secrets-scan ]; then
    grep -qE 'gitleaks"? git ' <<<"$(source_step 'select(.id == "scan") | .run // ""')" || err "$f : l'étape source de findings ne lance pas gitleaks"
    dl=$(source_step 'select((.run // "") | contains("curl")) | select(.continue-on-error != true) | .name')
    [ -n "$dl" ] || err "$f : le téléchargement de gitleaks n'est pas une étape distincte sans continue-on-error"
  fi
  if [ "$implementation" != "$f" ]; then
    call_step='.jobs[].steps[] | select(.uses == strenv(ACTION_REF))'
    id=$(ACTION_REF="$action" yq "$call_step | .id // \"\"" "$f")
    [ -n "$id" ] || { err "$f : l'appel de l'action n'a pas d'id"; continue; }
    [ "$(ACTION_REF="$action" yq "$call_step | .continue-on-error // false" "$f")" = false ] ||
      err "$f : un échec technique de l'action doit faire échouer le job"
    if [ "$name" = lint-python ]; then
      [ "$(ACTION_REF="$action" yq "$call_step | .with.\"audit-ignore\"" "$f")" = '${{ inputs.audit-ignore }}' ] ||
        err "$f : l'action ne reçoit pas audit-ignore"
    fi
    expect_if "$f" '.jobs[].outputs.findings' "steps.$id.outputs.findings"
    expect_if "$f" '.on.workflow_call.outputs.findings.value' "jobs.$name.outputs.findings"
    expect_if "$f" '.jobs[].steps[-1].if' "inputs.fail-on-findings && steps.$id.outputs.findings == 'true'"
    [ "$(yq '.jobs[].steps[-1].run // ""' "$f" | grep -c 'exit 1')" -ge 1 ] || err "$f : l'étape finale n'échoue pas (exit 1)"
    continue
  fi
  # Condition de l'étape finale : l'input booléen testé directement (`== 'true'` serait toujours faux), puis l'échec de chaque étape source.
  cond=$(yq '[.jobs[] | .steps[-1] | select((.if // "") | contains("inputs.fail-on-findings")) | .if][0]' "$f" | sed -E 's/^\$\{\{[[:space:]]*//; s/[[:space:]]*\}\}$//')
  case "$cond" in "inputs.fail-on-findings && "*) ;; *) err "$f : condition de l'étape finale : '$cond' ne commence pas par 'inputs.fail-on-findings && '" ;; esac
  for id in $ids; do
    case "$cond" in *"steps.$id.outcome == 'failure'"*) ;; *) err "$f : condition de l'étape finale : steps.$id.outcome == 'failure' absent de '$cond'" ;; esac
  done
  if [ "$n" -gt 1 ]; then
    skel=$(echo "$cond" | sed -E "s/steps\.[A-Za-z0-9_-]+\.outcome == 'failure'/T/g")
    want="inputs.fail-on-findings && (T$(printf ' || T%.0s' $(seq 2 "$n")))"
    [ "$skel" = "$want" ] || err "$f : condition de l'étape finale : '$cond' diffère de la forme inputs.fail-on-findings && (steps.a.outcome == 'failure' || steps.b.outcome == 'failure')"
  fi
  [ "$n" -ne 1 ] || [ "$cond" = "inputs.fail-on-findings && steps.$ids.outcome == 'failure'" ] || err "$f : condition de l'étape finale : '$cond' diffère de l'expression attendue"
  last_if=$(yq '[.jobs[] | .steps[-1] | select((.if // "") | contains("inputs.fail-on-findings")) | select(.if | contains("failure"))] | length' "$f")
  [ "$last_if" -ge 1 ] || err "$f : pas d'étape finale conditionnée à inputs.fail-on-findings et à un scan en échec"
  [ "$(yq '[.jobs[] | .steps[-1] | select((.if // "") | contains("inputs.fail-on-findings")) | .run // ""] | .[0]' "$f" | grep -c 'exit 1')" -ge 1 ] || err "$f : l'étape finale n'échoue pas (exit 1)"
done

exit "$fail"
