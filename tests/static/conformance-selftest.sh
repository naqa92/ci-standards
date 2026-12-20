#!/usr/bin/env bash
# Le self-test prouve `conformance` : un job sur la fixture conforme, un sur une `ci.yml` déviante, un sur un `renovate.json` déviant et un sur la fixture
# conforme dont le tag épinglé ne désigne pas le commit du run, appelés par chemin local en `fail-on-findings: false` ; l'output `findings` de chacun est lu.
# À exécuter depuis la racine du repo : devbox run -- bash tests/static/conformance-selftest.sh
set -euo pipefail
source "$(dirname "${BASH_SOURCE[0]}")/lib.sh"

st=.github/workflows/self-test-conformance.yml cf=.github/workflows/conformance.yml
fx=tests/fixtures/conformance

[ -f "$cf" ] || { err "$cf absent"; exit "$fail"; }
[ "$(yq "$is_call" "$cf")" = true ] || err "$cf n'est pas un reusable workflow"
# Le bloc lance l'action des juges : ils vérifient `ci.yml` et `renovate.json` ensemble.
[ "$(yq '[.jobs[].steps[] | select(.uses == "$/.github/actions/conformance")] | length > 0' "$cf")" = true ] \
  || err "$cf : aucune étape 'uses: \$/.github/actions/conformance'"
[ -f .github/actions/conformance/action.yml ] || err ".github/actions/conformance/action.yml absent"

# jobs du self-test : <job> <fixture> <findings attendu> <release> ; `release` vaut `skip` quand le job coupe la vérification de la release (check-release: false),
# `check` quand il la garde : la fixture conforme épingle un SHA que le commit du self-test ne porte pas, `conformance-release-deviant` doit donc la refuser.
for spec in "conformance-conforme conforme false skip" "conformance-ci-deviant ci-deviant true skip" "conformance-renovate-deviant renovate-deviant true skip" "conformance-release-deviant conforme true check"; do
  read -r job dir want release <<<"$spec"
  [ -d "$fx/$dir" ] || err "fixture $fx/$dir absente"
  [ "$(yq ".jobs.\"$job\".uses // \"\"" "$st")" = \$/.github/workflows/conformance.yml ] || err "$st : job '$job' n'appelle pas \$/.github/workflows/conformance.yml"
  targets=$(yq ".jobs.\"$job\".with // {} | to_entries | .[].value" "$st")
  grep -qF "$fx/$dir" <<<"$targets" || err "$st : job '$job' ne vise pas $fx/$dir"
  fof=$(yq ".jobs.\"$job\".with.\"fail-on-findings\"" "$st")
  if [ "$want" = false ]; then [ "$fof" != false ] || err "$st : '$job' (conforme) en fail-on-findings: false"
  else [ "$fof" = false ] || err "$st : '$job' (déviante) sans fail-on-findings: false"; fi
  cr=$(yq ".jobs.\"$job\".with.\"check-release\"" "$st")
  if [ "$release" = skip ]; then [ "$cr" = false ] || err "$st : '$job' sans check-release: false"
  else [ "$cr" = null ] || err "$st : '$job' coupe la vérification de la release (check-release: $cr)"; fi
  # Un job du self-test lit l'output findings de ce job et le compare à la valeur attendue.
  reader=$(yq "[.jobs[] | select(.needs // [] | contains([\"$job\"])) | .env // {} | to_entries | .[] | select(.value | contains(\"needs.$job.outputs.findings\")) | .key] | .[0] // \"\"" "$st")
  [ -n "$reader" ] || { err "$st : aucun job ne lit needs.$job.outputs.findings"; continue; }
  grep -qE "test \"\\\$$reader\" = $want" "$st" || err "$st : $reader n'est pas comparé à $want"
done

# Étapes du bloc rejouées comme le runner (`bash -e`) : le refus hors ci-standards, la remise en place de `.github` d'une fixture, le verdict des juges.
step() { yq ".jobs.conformance.steps[] | select(.name == \"$1\") | .$2 // \"\"" "$cf"; }
# run_step <script> <code attendu> <libellé> [VAR=valeur...]
run_step() {
  local script=$1 want=$2 label=$3 rc=0
  shift 3
  env "$@" bash -e -c "$script" >/dev/null 2>&1 || rc=$?
  [ "$rc" -eq "$want" ] || err "$cf : $label : code $rc au lieu de $want"
}
reject="Reject fail-on-findings false outside ci-standards"
expect_if "$cf" ".jobs.conformance.steps[] | select(.name == \"$reject\") | .if" \
  "(!inputs.fail-on-findings || !inputs.check-release) && github.repository != 'naqa92/ci-standards'"
run_step "$(step "$reject" run)" 1 "refus de fail-on-findings: false et de check-release: false" X=1
# L'action reçoit l'input du workflow : sans lui, la vérification de la release ne tournerait jamais.
[ "$(yq '.jobs.conformance.steps[] | select(.id == "judges") | .with."check-release"' "$cf")" = '${{ inputs.check-release }}' ] \
  || err "$cf : l'étape des juges ne passe pas inputs.check-release à l'action"
[ "$(yq '.inputs."check-release".default' .github/actions/conformance/action.yml)" = true ] || err "action.yml : check-release n'est pas vrai par défaut"
verdict_run=$(step Verdict run)
run_step "$verdict_run" 1 "verdict : juges en échec" JUDGES=failure
run_step "$verdict_run" 0 "verdict : juges réussis" JUDGES=success
run_step "$verdict_run" 0 "verdict : juges non lancés" JUDGES=skipped
restore=$(step "Restore .github of a fixture" run)
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
mkdir -p "$work/seul/github" "$work/deux/github" "$work/deux/.github" "$work/rien"
touch "$work/seul/github/f" "$work/deux/github/g"
run_step "$restore" 0 "fixture : github/ renommé" APP_DIR="$work/seul"
[ -f "$work/seul/.github/f" ] || err "$cf : github/ n'est pas devenu .github/"
run_step "$restore" 0 "fixture : .github existe déjà" APP_DIR="$work/deux"
{ [ -f "$work/deux/github/g" ] && [ ! -e "$work/deux/.github/github" ]; } || err "$cf : github/ déplacé alors que .github existe déjà"
run_step "$restore" 0 "app sans github/" APP_DIR="$work/rien"

exit "$fail"
