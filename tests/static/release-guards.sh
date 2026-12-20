#!/usr/bin/env bash
# release : un seul job, sur `refs/heads/main` de l'appelant, `contents: write` sur lui seul, tag et release créés par
# `gh release create v<version> --generate-notes`, jamais de commit ni de push sur le repo appelant, aucun input interpolé dans un `run:`.
# À exécuter depuis la racine du repo : devbox run -- bash tests/static/release-guards.sh
set -euo pipefail
source "$(dirname "${BASH_SOURCE[0]}")/lib.sh"

f=.github/workflows/release.yml
[ -f "$f" ] || { echo "FAIL: $f absent" >&2; exit 1; }

[ "$(yq '.on | keys | join(",")' "$f")" = workflow_call ] || err "$f : workflow_call doit être l'unique déclencheur"
[ "$(yq '.jobs | keys | join(",")' "$f")" = release ] || err "$f : job attendu : release seul"
[ "$(yq '.permissions | length' "$f")" = 0 ] || err "$f : permissions de premier niveau : {} attendu"
[ "$(yq '.jobs.release.permissions | length' "$f")" = 1 ] && [ "$(yq '.jobs.release.permissions.contents' "$f")" = write ] || err "$f : job release : contents: write seul attendu"

# Garde : la branche main de l'appelant (github.ref dans un reusable workflow est celle de l'appelant), expression exacte.
# `github.event_name == 'push'` : un pull_request_target, issue_comment ou workflow_run voit aussi la ref de la branche par défaut.
expect_if "$f" '.jobs.release.if' "github.event_name == 'push' && github.ref == 'refs/heads/main'"

# Interface : input version requis, transmis par env.
[ "$(yq '.on.workflow_call.inputs.version.required' "$f")" = true ] || err "$f : input version requis absent"
[ "$(yq '.on.workflow_call.inputs | keys | join(",")' "$f")" = version ] || err "$f : input version seul attendu"
[ "$(yq '.on.workflow_call | has("secrets")' "$f")" = false ] || err "$f : secrets déclarés, le jeton du job suffit"

runs=$(yq '.jobs.release.steps[] | .run // ""' "$f")
if grep -qF '${{' <<<"$runs"; then err "$f : expression \${{ }} interpolée dans un run: (passer par env:)"; fi
[ "$(yq '[.jobs.release.steps[] | .env.VERSION // ""] | map(select(. != "")) | .[0]' "$f")" = '${{ inputs.version }}' ] || [ "$(yq '.jobs.release.env.VERSION' "$f")" = '${{ inputs.version }}' ] || err "$f : VERSION ne vient pas de inputs.version"

# Création : exactement un `gh release create`, tag v<version>, notes générées.
[ "$(echo "$runs" | grep -cE 'gh +release +create')" = 1 ] || err "$f : exactement un gh release create attendu"
grep -qE 'gh +release +create +"v\$\{?VERSION\}?"' <<<"$runs" || err "$f : le tag créé n'est pas \"v\$VERSION\""
grep -qE 'gh +release +create[^|;&]*--generate-notes' <<<"$runs" || err "$f : --generate-notes absent"
grep -qE 'gh +release +create[^|;&]*--target +"\$GITHUB_SHA"' <<<"$runs" || err "$f : --target \"\$GITHUB_SHA\" absent (le tag doit viser le commit du run)"
# Sans checkout, gh ne devine pas le dépôt : GH_REPO exact.
[ "$(yq '.jobs.release.steps[] | select((.run // "") | test("gh +release +create")) | .env.GH_REPO' "$f")" = '${{ github.repository }}' ] || err "$f : GH_REPO = \${{ github.repository }} absent de l'étape (aucun checkout, gh ne trouve pas le dépôt)"

# Aucun commit, push ni tag poussé à la main sur le repo appelant.
if echo "$runs" | grep -nE 'git +(commit|push|tag|add|reset)|git +config|\bsed +-i'; then err "$f : écriture git sur le repo appelant (voir lignes ci-dessus)"; fi

# Le jeton de gh est celui du job, jamais un secret ni un PAT.
if grep -nE 'secrets\.' "$f"; then err "$f : référence à un secret"; fi

# Aucun appel depuis le self-test : la PR n'a aucun effet.
if grep -nE 'workflows/release\.yml' "${selftest_files[@]}"; then err "le self-test appelle release.yml : effet sur une PR"; fi

exit "$fail"
