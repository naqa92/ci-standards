#!/usr/bin/env bash
# La commande gitleaks de secrets-scan.yml, rejouée telle que le workflow la déclare dans un clone qui porte toutes les
# branches (comme actions/checkout en fetch-depth: 0) : le scan ne voit que l'historique de la ref extraite, ne montre
# jamais la valeur du secret (--redact), et l'input `ref` pilote l'extraction.
# À exécuter depuis la racine du repo : devbox run -- bash tests/static/secrets-scan-ref.sh
set -euo pipefail
source "$(dirname "${BASH_SOURCE[0]}")/lib.sh"

wf=.github/workflows/secrets-scan.yml
leak=fixtures/secrets-leak
fake=$(sed -n 's/^fake="\(.*\)"$/\1/p' tests/fixtures/secrets/build-leak-branch.sh)
[ -n "$fake" ] || { echo "FAIL: valeur factice introuvable dans build-leak-branch.sh" >&2; exit 1; }
command -v gitleaks >/dev/null || { echo "FAIL: gitleaks absent (devbox run -- ...)" >&2; exit 1; }

# La commande de scan : la ligne du `run` qui lance `gitleaks git`, continuations jointes.
cmd=$(query_workflow_steps "$wf" '.run // ""' | sed -e ':a' -e '/\\$/{N;s/\\\n//;ba' -e '}' | { grep -E 'gitleaks"? git ' || [ $? -eq 1 ]; })
cmd=${cmd%%$'\n'*}
[ -n "$cmd" ] || { echo "FAIL: aucune commande 'gitleaks git' dans $wf" >&2; exit 1; }

# La valeur d'un secret trouvé n'est jamais imprimée, même si un flag de verbosité ou un rapport s'ajoute à la commande.
case " $cmd " in *" --redact "*|*" --redact="*) ;; *) err "$wf : la commande gitleaks n'a pas --redact" ;; esac

# L'input `ref` est celui que l'extraction utilise.
expect_if "$wf" '[.jobs[].steps[] | select(.uses // "" | test("actions/checkout")) | .with.ref // ""] | .[0]' "inputs.ref || github.sha"

work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
git init -q "$work/origin"
git -C "$work/origin" config user.name t
git -C "$work/origin" config user.email t@example.invalid
echo clean >"$work/origin/README.md"
git -C "$work/origin" add README.md
git -C "$work/origin" commit -q -m clean
git -C "$work/origin" branch -M main
bash tests/fixtures/secrets/build-leak-branch.sh "$work/origin"
git clone -q "$work/origin" "$work/clone"
mkdir -p "$work/tmp"
ln -s "$(command -v gitleaks)" "$work/tmp/gitleaks"
caller_sha=$(git -C "$work/clone" rev-parse origin/main)

scan() { # <ref> -> rc ; sortie dans $work/out
  git -C "$work/clone" checkout -q --detach "$1"
  (cd "$work/clone" && RUNNER_TEMP="$work/tmp" GITHUB_SHA="$caller_sha" bash -c "$cmd") >"$work/out" 2>&1
}

rc=0; scan origin/main || rc=$?
[ "$rc" = 0 ] || err "ref propre : le scan trouve un secret d'une autre branche (code $rc)"

rc=0; scan "origin/$leak" || rc=$?
[ "$rc" != 0 ] || err "ref $leak : le scan ne trouve pas le secret de son historique"
! grep -qF "$fake" "$work/out" || err "la valeur du secret apparaît dans la sortie du scan"



action=.github/actions/secrets-scan/action.yml
version=$(yq -r '.runs.steps[].env.GITLEAKS_VERSION | select(. != null)' "$action")
install=$(yq -r '.runs.steps[0].run' "$action")
verify_pin() {
  (cd "$work" && GITLEAKS_VERSION="$version" bash -eo pipefail -c "${install%%curl *}")
}
verify_pin || err "sans devbox.json : scan refusé"
echo '{"packages":["jq@latest"]}' > "$work/devbox.json"
verify_pin || err "sans gitleaks local : scan refusé"
printf '{"packages":["gitleaks@%s"]}\n' "$version" > "$work/devbox.json"
verify_pin || err "version locale identique refusée"
echo '{"packages":["gitleaks@0.0.1"]}' > "$work/devbox.json"
if verify_pin > "$work/out" 2>&1; then err "version de gitleaks divergente acceptée"; fi
expect_if .github/workflows/checks.yml '.jobs.checks.steps[] | select(.id == "checkout") | .with.fetch-depth' "0"
exit "$fail"
