#!/usr/bin/env bash
# update-gitops : un seul job, sur `refs/heads/main` de l'appelant, qui ouvre une PR sur le repo GitOps avec le jeton d'installation d'une GitHub App
# (une PR créée avec GITHUB_TOKEN ne déclenche aucun workflow), aucune permission d'écriture sur le repo appelant, aucun input interpolé dans un `run:`.
# À exécuter depuis la racine du repo : devbox run -- bash tests/static/update-gitops-guards.sh
set -euo pipefail
source "$(dirname "${BASH_SOURCE[0]}")/lib.sh"

f=.github/workflows/update-gitops.yml
[ -f "$f" ] || { echo "FAIL: $f absent" >&2; exit 1; }

[ "$(yq '.on | keys | join(",")' "$f")" = workflow_call ] || err "$f : workflow_call doit être l'unique déclencheur (aucun chemin pull_request)"
[ "$(yq '.jobs | keys | length' "$f")" = 1 ] || err "$f : un seul job attendu"
job=$(yq '.jobs | keys | .[0]' "$f")
[ "$(yq '.permissions | length' "$f")" = 0 ] || err "$f : permissions de premier niveau : {} attendu"
if grep -qx write <<<"$(yq '.. | select(tag == "!!map") | .permissions // {} | to_entries | .[].value' "$f")"; then err "$f : permission d'écriture sur le repo appelant (l'écriture passe par le jeton de l'App)"; fi
[ "$(yq ".jobs.\"$job\".permissions | length" "$f")" -le 1 ] || err "$f : permissions du job : {} ou contents: read attendus"

expect_if "$f" ".jobs.\"$job\".if" "github.event_name == 'push' && github.ref == 'refs/heads/main'"

# Interface : inputs requis gitops-repo, values-file, app, version ; secrets de l'App GITOPS_APP_CLIENT_ID et GITOPS_APP_PRIVATE_KEY requis, jamais GITOPS_PAT.
[ "$(yq '.on.workflow_call.inputs | keys | sort | join(",")' "$f")" = "app,gitops-repo,image,image-path,values-file,version" ] || err "$f : inputs attendus : app, gitops-repo, image, image-path, values-file, version"
for i in app gitops-repo values-file version; do
  [ "$(yq ".on.workflow_call.inputs.\"$i\".required" "$f")" = true ] || err "$f : input $i non requis"
done
[ "$(yq '.on.workflow_call.secrets | keys | sort | join(",")' "$f")" = GITOPS_APP_CLIENT_ID,GITOPS_APP_PRIVATE_KEY ] || err "$f : secrets attendus : GITOPS_APP_CLIENT_ID et GITOPS_APP_PRIVATE_KEY seuls"
for s in GITOPS_APP_CLIENT_ID GITOPS_APP_PRIVATE_KEY; do
  [ "$(yq ".on.workflow_call.secrets.\"$s\".required" "$f")" = true ] || err "$f : $s non requis"
done
if grep -n 'GITOPS_PAT' "$f"; then err "$f : GITOPS_PAT (PAT longue durée) référencé : le jeton vient de l'App"; fi

# Le jeton du repo GitOps est celui de l'App, partout ; le jeton du job n'est jamais utilisé.
if grep -nE 'GITHUB_TOKEN|github\.token' "$f"; then err "$f : GITHUB_TOKEN utilisé (une PR ouverte avec lui ne déclenche aucune CI)"; fi
app_sel='select((.uses // "") | test("^actions/create-github-app-token@"))'
[ "$(yq "[.jobs.\"$job\".steps[] | $app_sel] | length" "$f")" = 1 ] || err "$f : une seule étape actions/create-github-app-token attendue"
[ "$(yq ".jobs.\"$job\".steps[] | $app_sel | .uses" "$f")" = actions/create-github-app-token@f418cff399f7aef4c2f0ad47e25ca7a6abbdd6fc ] || err "$f : actions/create-github-app-token pas au SHA de v3.4.0"
grep -qE 'actions/create-github-app-token@f418cff399f7aef4c2f0ad47e25ca7a6abbdd6fc # v3\.4\.0$' "$f" || err "$f : commentaire # v3.4.0 absent sur actions/create-github-app-token"
app_id=$(yq ".jobs.\"$job\".steps[] | $app_sel | .id // \"\"" "$f")
[ -n "$app_id" ] || err "$f : l'étape actions/create-github-app-token n'a pas d'id"
[ "$(yq ".jobs.\"$job\".steps[] | $app_sel | .with.\"client-id\"" "$f")" = '${{ secrets.GITOPS_APP_CLIENT_ID }}' ] || err "$f : client-id n'est pas secrets.GITOPS_APP_CLIENT_ID"
[ "$(yq ".jobs.\"$job\".steps[] | $app_sel | .with.\"private-key\"" "$f")" = '${{ secrets.GITOPS_APP_PRIVATE_KEY }}' ] || err "$f : private-key n'est pas secrets.GITOPS_APP_PRIVATE_KEY"
# Jeton limité au repo GitOps (owner et nom dérivés de inputs.gitops-repo), avec contents et pull-requests en écriture seulement.
[ "$(yq ".jobs.\"$job\".steps[] | $app_sel | .with.\"permission-contents\"" "$f")" = write ] || err "$f : permission-contents: write attendu"
[ "$(yq ".jobs.\"$job\".steps[] | $app_sel | .with.\"permission-pull-requests\"" "$f")" = write ] || err "$f : permission-pull-requests: write attendu"
[ "$(yq ".jobs.\"$job\".steps[] | $app_sel | .with | keys | map(select(test(\"^permission-\"))) | sort | join(\",\")" "$f")" = permission-contents,permission-pull-requests ] || err "$f : permissions du jeton : contents et pull-requests seuls"
for k in owner repositories; do
  v=$(yq ".jobs.\"$job\".steps[] | $app_sel | .with.$k // \"\"" "$f")
  [[ "$v" =~ ^\$\{\{\ steps\.[a-z-]+\.outputs\.[a-z]+\ \}\}$ ]] || err "$f : $k du jeton non dérivé de inputs.gitops-repo par une étape ('$v')"
done
[ "$(yq "[.jobs.\"$job\".steps[] | select((.uses // \"\") | test(\"^actions/checkout@\"))] | length" "$f")" = 1 ] || err "$f : un seul checkout attendu"
[ "$(yq ".jobs.\"$job\".steps[] | select((.uses // \"\") | test(\"^actions/checkout@\")) | .with.repository" "$f")" = '${{ inputs.gitops-repo }}' ] || err "$f : le checkout ne vise pas inputs.gitops-repo (commit et push partiraient sur le repo appelant)"
[ "$(yq ".jobs.\"$job\".steps[] | select((.uses // \"\") | test(\"^actions/checkout@\")) | .with.token" "$f")" = "\${{ steps.$app_id.outputs.token }}" ] || err "$f : le checkout n'utilise pas le jeton de l'App (steps.$app_id.outputs.token)"
[ "$(yq ".jobs.\"$job\".steps[] | select((.run // \"\") | test(\"gh +pr +create\")) | .env.GH_TOKEN" "$f")" = "\${{ steps.$app_id.outputs.token }}" ] || err "$f : gh pr create sans GH_TOKEN = jeton de l'App (steps.$app_id.outputs.token)"
# Le jeton est créé avant son premier usage.
[ "$(yq ".jobs.\"$job\".steps | to_entries | .[] | select((.value.uses // \"\") | test(\"^actions/create-github-app-token@\")) | .key" "$f")" -lt "$(yq ".jobs.\"$job\".steps | to_entries | .[] | select((.value.uses // \"\") | test(\"^actions/checkout@\")) | .key" "$f")" ] || err "$f : le jeton de l'App est créé après le checkout"

# Aucune expression dans un run: ; les inputs passent par env.
runs=$(yq ".jobs.\"$job\".steps[] | .run // \"\"" "$f")
if grep -qF '${{' <<<"$runs"; then err "$f : expression \${{ }} interpolée dans un run: (passer par env:)"; fi
for i in app gitops-repo values-file version image-path image; do
  grep -qF "inputs.$i }}" "$f" || err "$f : input $i jamais lu"
done

# Mise à jour par yq depuis des variables d'environnement (valeur lue par strenv : chaîne, 1.10 reste 1.10 ; rejouée par update-gitops-replay.sh) et PR par gh.
grep -qE "yq .*strenv\(" <<<"$runs" || err "$f : la valeur n'est pas écrite par yq avec strenv"
[ "$(echo "$runs" | grep -cE 'gh +pr +create')" = 1 ] || err "$f : exactement un gh pr create attendu"
grep -qE 'gh +pr +create[^|;&]*--base +main' <<<"$runs" || err "$f : gh pr create sans --base main"

# Aucun appel depuis le self-test : la PR n'a aucun effet.
if grep -nE 'workflows/update-gitops\.yml' "${selftest_files[@]}"; then err "le self-test appelle update-gitops.yml : effet sur une PR"; fi

exit "$fail"
