#!/usr/bin/env bash
# build-scan-push : l'image n'est poussée que par le job `push`, après le scan, sur `refs/heads/main` de l'appelant, avec les seuls tags
# <version> et latest, vers GHCR avec le jeton de l'appelant ; aucune connexion à un registre de base.
# À exécuter depuis la racine du repo : devbox run -- bash tests/static/build-scan-push-guards.sh
set -euo pipefail
source "$(dirname "${BASH_SOURCE[0]}")/lib.sh"

f=.github/workflows/build-scan-push.yml
[ -f "$f" ] || { echo "FAIL: $f absent" >&2; exit 1; }

[ "$(yq '.jobs | keys | sort | join(",")' "$f")" = "build-scan,push" ] || err "$f : jobs attendus : build-scan et push seuls"
[ "$(yq '.permissions | length' "$f")" = 0 ] || err "$f : permissions de premier niveau : {} attendu"

# Permissions : `packages: write` sur le seul job qui pousse ; le job qui construit et scanne ne lit que le contenu.
[ "$(yq '[.jobs | to_entries | .[] | select(.value.permissions.packages == "write") | .key] | join(",")' "$f")" = push ] || err "$f : packages: write attendu sur le seul job push"
[ "$(yq '.jobs.push.permissions | length' "$f")" = 2 ] && [ "$(yq '.jobs.push.permissions.contents' "$f")" = read ] || err "$f : job push : contents: read et packages: write seuls attendus"
[ "$(yq '.jobs."build-scan".permissions | length' "$f")" = 1 ] && [ "$(yq '.jobs."build-scan".permissions.contents' "$f")" = read ] || err "$f : job build-scan : contents: read seul attendu"

steps='.jobs."build-scan".steps'
[ "$(yq '.jobs."build-scan".steps[] | select(.id == "prune") | .env.BUILDER' "$f")" = "\${{ steps.builder.outputs.name }}" ] || err "$f : nettoyage hors du builder du job"
[ "$(yq "$steps[] | .id" "$f" | grep -Ex 'builder|build|prune|scan' | paste -sd,)" = builder,build,prune,scan ] || err "$f : libérer le cache entre build et scan"
expect_if "$f" '.jobs."build-scan".steps[] | select(.id == "prune") | .if' "inputs.platforms != '' && inputs.platforms != 'linux/amd64'"

# Condition de publication : `push` demandé, branche main de l'appelant (github.ref dans un reusable workflow est celle de l'appelant), scan sans finding.
# Expressions exactes : l'export et le dépôt de l'image scannée ont la même porte que `push`, avec le scan réussi.
gate="inputs.push && github.event_name == 'push' && github.ref == 'refs/heads/main'"
expect_if "$f" '.jobs.push.if' "$gate && needs.build-scan.outputs.findings != 'true'"
expect_if "$f" '.jobs."build-scan".steps[] | select((.run // "") | test("docker +save")) | .if' "$gate && steps.scan.outcome == 'success'"
expect_if "$f" '.jobs."build-scan".steps[] | select((.uses // "") | test("^actions/upload-artifact@")) | .if' "$gate && steps.scan.outcome == 'success'"
[ "$(yq '.on.workflow_call.inputs.push.type' "$f")" = boolean ] || err "$f : input push (boolean) absent"
[ "$(yq '.on.workflow_call.inputs.push.default' "$f")" = true ] || err "$f : input push sans défaut true (un appelant réel publie sur main sans rien passer)"
[ "$(yq '.jobs.push.needs | ([.] | flatten | join(","))' "$f")" = build-scan ] || err "$f : le job push doit dépendre du seul job build-scan, qui scanne"

# Chaîne de publication : l'image sauvegardée est celle qui est déposée puis chargée par `push`, sous un seul nom d'artefact et un seul tag local.
up=".jobs.\"build-scan\".steps[] | select((.uses // \"\") | test(\"^actions/upload-artifact@\"))"
down=".jobs.push.steps[] | select((.uses // \"\") | test(\"^actions/download-artifact@\"))"
upload=$(yq "$up | .with.name" "$f")
download=$(yq "$down | .with.name" "$f")
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT

# Les deux appels ont le même run, la même version et le même verdict propre.
key_output='^\$\{\{[[:space:]]*needs\.build-scan\.outputs\.([A-Za-z0-9_-]+)[[:space:]]*\}\}$'
step_output='^\$\{\{[[:space:]]*steps\.([A-Za-z0-9_-]+)\.outputs\.([A-Za-z0-9_-]+)[[:space:]]*\}\}$'
if [[ "$download" =~ $key_output ]]; then
  download=$(yq ".jobs.\"build-scan\".outputs.\"${BASH_REMATCH[1]}\"" "$f")
fi
[ "$download" = "$upload" ] || err "$f : push ne sélectionne pas l'artefact déposé par son build"

artifact_key() {
  local image=$1 step output run
  if [[ "$upload" =~ $step_output ]]; then
    step=${BASH_REMATCH[1]} output=${BASH_REMATCH[2]}
    run=$(yq ".jobs.\"build-scan\".steps[] | select(.id == \"$step\") | .run // \"\"" "$f")
    [ -n "$run" ] || return 1
    : >"$work/output"
    GITHUB_OUTPUT="$work/output" IMAGE_NAME="$image" bash -eo pipefail -c "$run" >/dev/null
    sed -n "s/^$output=//p" "$work/output"
  else
    printf '%s\n' "$upload" | sed -E "s~\\$\\{\\{[[:space:]]*inputs\\.image-name[[:space:]]*\\}\\}~$image~g"
  fi
}

first=$(artifact_key fixture-clean) || err "$f : nom de l'artefact impossible à calculer pour fixture-clean"
other=$(artifact_key fixture-other) || err "$f : nom de l'artefact impossible à calculer pour fixture-other"
[ -n "$first" ] && [ -n "$other" ] && [ "$first" != null ] && [ "$other" != null ] ||
  err "$f : chaque ligne doit produire un nom d'artefact"
[ "$first" != "$other" ] || err "$f : deux images propres de la matrice déposent le même artefact"
# download-artifact extrait un artefact unique, demandé par nom, directement dans `path` : le fichier déposé est <path>/image.tar.
tar_path=$(yq "$up | .with.path" "$f")
[ "$tar_path" = "$(yq "$down | .with.path" "$f")/image.tar" ] || err "$f : fichier déposé '$tar_path' différent de <path du download>/image.tar"
tar_env=$(echo "$tar_path" | sed 's/\${{ runner\.temp }}/$RUNNER_TEMP/')
export_run=$(yq '.jobs."build-scan".steps[] | .run // ""' "$f" | grep -E 'docker +save' || true)
case "$export_run" in "docker save "*" -o \"$tar_env\"") ;; *) err "$f : l'export ('$export_run') n'écrit pas le fichier déposé \"$tar_env\"" ;; esac
[ "$(yq '.jobs.push.steps[] | .run // ""' "$f" | grep -E 'docker +load' || true)" = "docker load -i \"$tar_env\"" ] || err "$f : push ne charge pas le fichier téléchargé \"$tar_env\""

# Un seul tag local : construit, scanné, sauvegardé, puis retagué deux fois par push.
tag=$(yq '.jobs."build-scan".steps[] | select(.id == "build") | .with.tags' "$f")
[ -n "$tag" ] && [ "$tag" != null ] || err "$f : tag local de l'étape build absent"
[ "$(yq '.jobs."build-scan".steps[] | select(.id == "scan") | .env.IMAGE' "$f")" = "$tag" ] || err "$f : l'étape scan ne scanne pas le tag construit '$tag'"
[ "$(echo "$export_run" | sed -nE 's/^docker +save +([^ ]+) .*/\1/p')" = "$tag" ] || err "$f : l'export ne sauvegarde pas le tag construit '$tag'"
[ "$(yq '.jobs.push.steps[] | .run // ""' "$f" | sed -nE 's/^docker +tag +([^ ]+) .*/\1/p' | sort | uniq -c | tr -s ' ')" = " 2 $tag" ] || err "$f : push ne retague pas deux fois le tag chargé '$tag'"

# Aucun secret déclaré : GHCR se lit avec le jeton de l'appelant, aucun registre de base n'est joint.
[ "$(yq '.on.workflow_call | has("secrets")' "$f")" = false ] || err "$f : secrets déclarés, aucun n'est attendu"
if grep -nE 'secrets\.' "$f"; then err "$f : référence à un secret (voir lignes ci-dessus)"; fi

# Connexion à un registre : une seule, dans le job push, vers ghcr.io.
logins=""
for j in $(yq '.jobs | keys | .[]' "$f"); do
  n=$(yq "[.jobs.\"$j\".steps[] | select(((.uses // \"\") | test(\"^docker/login-action@\")) or ((.run // \"\") | test(\"docker +login\")))] | length" "$f")
  [ "$n" = 0 ] || logins="$logins$j "
done
[ "$logins" = "push " ] || err "$f : connexion à un registre hors du job push, ou absente : '$logins'"
reg=$(yq '.jobs.push.steps[] | select((.uses // "") | test("^docker/login-action@")) | .with.registry' "$f")
[ "$reg" = ghcr.io ] || err "$f : le job push se connecte à '$reg' au lieu de ghcr.io"
if grep -qv 'github.token' < <(yq '.jobs.push.steps[] | select((.uses // "") | test("^docker/login-action@")) | .with.password' "$f"); then err "$f : le mot de passe GHCR n'est pas le jeton de l'appelant (github.token)"; fi

# Le job build-scan ne publie rien ; le job push publie l'image scannée, il ne la reconstruit pas.
if grep -qE 'docker +push|docker/login-action' <<<"$(yq '.jobs."build-scan".steps[] | (.run // "") , (.uses // "")' "$f")"; then err "$f : le job build-scan pousse ou se connecte à un registre"; fi
if grep -qE 'docker/build-push-action|docker +(buildx +)?build' <<<"$(yq '.jobs.push.steps[] | (.run // "") , (.uses // "")' "$f")"; then err "$f : le job push reconstruit l'image au lieu de pousser celle qui a été scannée"; fi

# Tags : exactement <version> et latest.
push_run=$(yq '.jobs.push.steps[] | .run // ""' "$f")
tags=$(echo "$push_run" | grep -oE 'docker +push +[^ ;]+' | sed -E 's/^docker +push +//' | sed -E 's/^.*:([^:]+)$/\1/; s/^"//; s/"$//' | sort -u | tr '\n' ' ')
[ "$tags" = '$VERSION latest ' ] || [ "$tags" = '${VERSION} latest ' ] || [ "$tags" = '${{ inputs.version }} latest ' ] || err "$f : tags poussés : '$tags' au lieu de exactement <version> et latest"
if grep -q 'VERSION' <<<"$push_run"; then
  [ "$(yq '[.jobs.push.steps[] | .env.VERSION // ""] | map(select(. != "")) | .[0]' "$f")" = '${{ inputs.version }}' ] || err "$f : VERSION du job push ne vient pas de inputs.version"
fi
[ "$(yq '.on.workflow_call.inputs.version.required' "$f")" = true ] || err "$f : input version requis absent"

# La destination de publication provient de la ligne, indépendamment du dépôt appelant.
dest=$(yq '.jobs.push.steps[] | select((.run // "") | test("docker +push")) | .env.IMAGE_NAME // ""' "$f")
[[ "$dest" == *'inputs.image-name'* ]] || err "$f : la publication ne reçoit pas le nom d'image demandé"

# L'étape qui compare l'image chargée à l'image scannée, rejouée avec un `docker` factice qui rend l'Id comme `docker image inspect -f '{{.Id}}'`
# (`sha256:<hex>`) : même Id, elle passe ; Id différent, elle échoue.
check=$(yq '.jobs.push.steps[] | select(.name == "Check the loaded image is the scanned one") | .run' "$f")
[ -n "$check" ] && [ "$check" != null ] || { echo "FAIL: $f : étape 'Check the loaded image is the scanned one' absente du job push" >&2; exit 1; }
mkdir "$work/bin"
printf '#!/bin/sh\necho "$FAKE_LOADED_ID"\n' >"$work/bin/docker"
chmod +x "$work/bin/docker"
scanned=sha256:1111111111111111111111111111111111111111111111111111111111111111
other=sha256:2222222222222222222222222222222222222222222222222222222222222222
rc=0; PATH="$work/bin:$PATH" FAKE_LOADED_ID=$scanned EXPECTED_ID=$scanned bash -eo pipefail -c "$check" >/dev/null 2>&1 || rc=$?
[ "$rc" = 0 ] || err "$f : l'image chargée a l'Id de l'image scannée, l'étape de contrôle échoue (code $rc)"
rc=0; PATH="$work/bin:$PATH" FAKE_LOADED_ID=$other EXPECTED_ID=$scanned bash -eo pipefail -c "$check" >/dev/null 2>&1 || rc=$?
[ "$rc" != 0 ] || err "$f : l'image chargée a un autre Id que l'image scannée, l'étape de contrôle réussit"

build_steps='.jobs."build-scan".steps[]'
scan_step="$build_steps | select(.id == \"scan\")"
scan_run=$(yq -e "$scan_step | .run" "$f")
scan_error="$build_steps | select(.name == \"Fail on scan error\")"
scan_error_run=$(yq -e "$scan_error | .run" "$f")
scan_error_if=$(yq -e "$scan_error | .if" "$f")
record_if=$(yq -e "$build_steps | select(.name == \"Record vulnerability findings\") | .if" "$f")
transfer_if=$(yq -e "$build_steps | select(.id == \"transfer\") | .if" "$f")
identity_if=$(yq -e "$build_steps | select(.id == \"identity\") | .if" "$f")

# docker image save --help : --platform sélectionne la plateforme et -o écrit l'archive.
# Grype v0.122.1 --help : --fail-on renvoie 2 pour un finding. Une source invalide renvoie 1.
cat >"$work/bin/docker" <<'DOCKER'
#!/usr/bin/env bash
[[ "$#" = 7 && "$1 $2 $3" = 'image save --platform' && "$5" = -o && "$7" = "$IMAGE" ]] || exit 98
printf '%s\n' "$4" > "$6"
DOCKER
cat >"$work/bin/grype" <<'GRYPE'
#!/usr/bin/env bash
case "$1" in
  "$IMAGE") source=local-image ;;
  docker-archive:*) source=$(cat "${1#docker-archive:}") || exit 98 ;;
  *) exit 98 ;;
esac
printf '%s\n' "$source" >> "$SCAN_SOURCES"
if [[ "$source" = "$ERROR_SOURCE" ]]; then exit 1; fi
if [[ "$source" = "$FINDING_SOURCE" ]]; then exit 2; fi
GRYPE
chmod +x "$work/bin/docker" "$work/bin/grype"

scan_case() {
  local scenario=$1 platforms=$2 finding=$3 error=$4 expected_status=$5 expected_output=$6 expected_sources=$7 status=0
  : >"$work/scan-output"
  : >"$work/scan-sources"
  PATH="$work/bin:$PATH" IMAGE=fixture:scan PLATFORMS="$platforms" GRYPE="$work/bin/grype" \
    ERROR_SOURCE="$error" FINDING_SOURCE="$finding" SCAN_SOURCES="$work/scan-sources" GITHUB_OUTPUT="$work/scan-output" \
    bash -eo pipefail -c "$scan_run" || status=$?
  [[ "$status" = "$expected_status" && "$(cat "$work/scan-output")" = "$expected_output" ]] ||
    err "scan $scenario : code $status, sortie '$(cat "$work/scan-output")', attendus $expected_status et '$expected_output'"
  [[ "$(cat "$work/scan-sources")" = "$expected_sources" ]] ||
    err "scan $scenario : sources '$(cat "$work/scan-sources")', attendu '$expected_sources'"
}
scan_case propre '' '' '' 0 '' local-image
scan_case finding 'linux/amd64, linux/arm64' linux/arm64 '' 2 findings=true $'linux/amd64\nlinux/arm64'
scan_case erreur 'linux/amd64,linux/arm64' '' linux/amd64 1 '' linux/amd64

# Ce sous-ensemble des conditions GitHub partage les opérateurs et leur précédence avec [[ ... ]].
guard() {
  local expression
  expression=$(sed 's/inputs\.push/"$1" == true/; s/github\.event_name/"$2"/; s/github\.ref/"$3"/;
    s/steps\.scan\.outcome/"$4"/; s/steps\.scan\.outputs\.findings/"$5"/; s/inputs\.platforms/"$6"/g; s/runner\.environment/"${7:-github-hosted}"/' <<<"$1")
  shift
  bash -c "[[ $expression ]]" guard "$@"
}

scan_job_case() {
  local outcome=$1 finding=$2 expected_job=$3 expected_record=$4 job=0 record=skipped
  if guard "$scan_error_if" true push refs/heads/main "$outcome" "$finding" ''; then
    bash -eo pipefail -c "$scan_error_run" || job=$?
  fi
  if [[ "$job" = 0 ]] && guard "$record_if" true push refs/heads/main "$outcome" "$finding" ''; then
    record=success
  fi
  [[ "$job:$record" = "$expected_job:$expected_record" ]] ||
    err "verdict $outcome/$finding : $job:$record, attendu $expected_job:$expected_record"
}
scan_job_case success '' 0 skipped
scan_job_case failure true 0 success
scan_job_case failure '' 1 skipped

transfer_case() {
  local publish=$1 event=$2 ref=$3 outcome=$4 expected=$5 condition actual
  for condition in "$transfer_if" "$identity_if"; do
    actual=no
    if guard "$condition" "$publish" "$event" "$ref" "$outcome" '' ''; then actual=yes; fi
    [[ "$actual" = "$expected" ]] ||
      err "transfert $publish/$event/$ref/$outcome : $actual, attendu $expected"
  done
}
transfer_case true push refs/heads/main success yes
transfer_case false push refs/heads/main success no
transfer_case true pull_request refs/heads/main success no
transfer_case true push refs/heads/feature success no
transfer_case true push refs/heads/main failure no

platform_setup='select((.uses // "") | test("^docker/setup-(docker|qemu)-action@")) | .if'
setup_conditions=$(yq -e "$build_steps | $platform_setup" "$f")
push_conditions=$(yq -e ".jobs.push.steps[] | $platform_setup" "$f")
while IFS= read -r condition; do
  for platforms in '' linux/amd64; do
    if guard "$condition" true push refs/heads/main success '' "$platforms"; then
      err "plateformes '${platforms}' : la réinitialisation Docker native est inutile"
    fi
  done
  guard "$condition" true push refs/heads/main success '' linux/amd64,linux/arm64 ||
    err "plateformes multiples : le moteur Docker ne sera pas configuré"
done <<<"$setup_conditions"$'\n'"$push_conditions"

# Un second démon Docker ne démarre pas dans un runner auto-hébergé, qui fournit déjà le sien.
for job in build-scan push; do
  condition=$(yq -e ".jobs.\"$job\".steps[] | select((.uses // \"\") | test(\"^docker/setup-docker-action@\")) | .if" "$f")
  if guard "$condition" true push refs/heads/main success '' linux/amd64,linux/arm64 self-hosted; then
    err "$job : second démon Docker lancé sur un runner auto-hébergé"
  fi
done

candidate() { if [[ -n "$1" ]]; then printf '%s\n' "$1"; else return 1; fi; }
destination() {
  local expression
  expression=$(norm_if <<<"$1" | sed 's/inputs\.image-name/candidate "$1"/; s/github\.event\.repository\.name/candidate "$2"/')
  shift
  (eval "$expression")
}
for expression in "$(yq -e "$build_steps | select(.id == \"transfer\") | .env.IMAGE_NAME" "$f")" "$dest"; do
  [[ "$(destination "$expression" fixture-arm repo-app)" = fixture-arm ]] ||
    err "nom d'image explicite : fixture-arm doit primer sur repo-app"
  [[ "$(destination "$expression" '' repo-app)" = repo-app ]] ||
    err "nom d'image omis : repo-app doit servir de destination"
done

# L'étape Push rejouée avec un `docker` factice qui refuse ses REFUS premières poussées : un refus se relance une fois, deux font échouer le job.
push_step=$(yq -e '.jobs.push.steps[] | select(.name == "Push") | .run' "$f")
cat >"$work/bin/docker" <<'DOCKER'
#!/usr/bin/env bash
[ "$1" = push ] || exit 0
printf '%s\n' "$2" >>"$PUSHES"
[ "$(wc -l <"$PUSHES")" -gt "$REFUS" ]
DOCKER
printf '#!/bin/sh\n' >"$work/bin/sleep"
chmod +x "$work/bin/docker" "$work/bin/sleep"

push_case() {
  local refus=$1 expected_status=$2 expected_pushes=$3 status=0
  : >"$work/pushes"
  PATH="$work/bin:$PATH" REFUS="$refus" PUSHES="$work/pushes" GITHUB_REPOSITORY=Acme/app IMAGE_NAME=App VERSION=1.2.3 \
    bash -e -c "$push_step" || status=$?
  [[ "$status" = "$expected_status" && "$(cat "$work/pushes")" = "$expected_pushes" ]] ||
    err "push, $refus refus : code $status, poussées '$(cat "$work/pushes")', attendus $expected_status et '$expected_pushes'"
}
push_case 0 0 $'ghcr.io/acme/app:1.2.3\nghcr.io/acme/app:latest'
push_case 1 0 $'ghcr.io/acme/app:1.2.3\nghcr.io/acme/app:1.2.3\nghcr.io/acme/app:latest'
push_case 2 1 $'ghcr.io/acme/app:1.2.3\nghcr.io/acme/app:1.2.3'

exit "$fail"
