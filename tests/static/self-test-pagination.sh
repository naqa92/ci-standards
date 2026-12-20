#!/usr/bin/env bash
# self-test-version.yml et self-test-build-scan-push.yml : les étapes qui lisent des listes de l'API GitHub (refs de la fixture de version, jobs du run) les lisent en entier ; rejouées avec un
# `gh` factice qui sert 30 éléments par page (défaut des listes de l'API REST) et tout seulement sous --paginate, avec plus de 30 éléments.
# À exécuter depuis la racine du repo : devbox run -- bash tests/static/self-test-pagination.sh
set -euo pipefail
source "$(dirname "${BASH_SOURCE[0]}")/lib.sh"

stv=.github/workflows/self-test-version.yml stb=.github/workflows/self-test-build-scan-push.yml
before_run=$(yq '.jobs.version-refs-before.steps[] | select(.id == "refs") | .run' "$stv")
after_run=$(yq '.jobs.version-first-and-no-commit.steps[0].run' "$stv")
push_run=$(yq '.jobs.build-scan-push.steps[] | select(.id == "jobs") | .run' "$stb")
verdict_run=$(yq '.jobs.build-scan-push.steps[] | select(.env.VERDICTS != null) | .run' "$stb")
for r in "$before_run" "$after_run" "$push_run" "$verdict_run"; do [ -n "$r" ] && [ "$r" != null ] || { echo "FAIL: self-test : étape de lecture de l'API GitHub introuvable" >&2; exit 1; }; done

work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
mkdir "$work/bin"
# gh api [--paginate] <chemin> --jq <expr> : pages de 30 éléments (GitHub REST, per_page = 30 par défaut) ; --jq s'applique à chaque page.
# matching-refs rend un tableau, actions/runs/<id>/jobs un objet { total_count, jobs }.
cat >"$work/bin/gh" <<'GH'
#!/usr/bin/env bash
paginate=0; path=""; expr=""; shift
while [ $# -gt 0 ]; do
  case "$1" in --paginate) paginate=1 ;; --jq) expr=$2; shift ;; *) path=$1 ;; esac
  shift
done
case "$path" in
  */matching-refs/heads/*) data=$GH_DATA/heads.json; key="" ;;
  */matching-refs/tags/*) data=$GH_DATA/tags.json; key="" ;;
  */actions/runs/*/jobs) data=$GH_DATA/jobs.json; key=jobs ;;
  *) echo "gh inattendu : $path" >&2; exit 97 ;;
esac
total=$(jq length "$data")
for ((start = 0; start < total; start += 30)); do
  if [ -z "$key" ]; then page=$(jq -c ".[$start:$((start + 30))]" "$data"); else page=$(jq -c "{total_count: length, jobs: .[$start:$((start + 30))]}" "$data"); fi
  jq -r "$expr" <<<"$page"
  [ "$paginate" = 1 ] || break
done
GH
chmod +x "$work/bin/gh"

mkdir "$work/data"
jq -n '[range(35) | {ref: "refs/heads/fixtures/version-first-\(.)", object: {sha: "h\(.)"}}]' >"$work/data/heads.json"
jq -n '[range(35) | {ref: "refs/tags/fxf-v1.4.\(.)", object: {sha: "t\(.)"}}]' >"$work/data/tags.json"
# Les deux jobs `push` sautés viennent après les 30 premiers jobs du run.
jq -n '[range(40) | {name: "autre-\(.)", conclusion: "success"}] + [{name: "build-scan-push-clean / push", conclusion: "skipped"}, {name: "build-scan-push-high-cve / push", conclusion: "skipped"}]
  + [{name: "build-scan-push-clean / build-scan", steps: [{name: "Record vulnerability findings", conclusion: "skipped"}]},
     {name: "build-scan-push-high-cve / build-scan", steps: [{name: "Record vulnerability findings", conclusion: "success"}]}]' >"$work/data/jobs.json"

run() { # <script> <KEY=VALUE>... -> code de sortie ; sortie dans $work/out
  local script=$1 rc=0; shift
  env PATH="$work/bin:$PATH" GH_DATA="$work/data" GITHUB_OUTPUT="$work/gh-output" REPO=o/r RUN_ID=1 "$@" bash -eo pipefail -c "$script" >"$work/out" 2>&1 || rc=$?
  return "$rc"
}

: >"$work/gh-output"
run "$before_run" || err "snapshot des refs en échec : $(tail -2 "$work/out" | tr '\n' ' ')"
before=$(sed '1d;$d' "$work/gh-output")
[ "$(echo "$before" | wc -l)" = 70 ] || err "le snapshot ne porte pas les 70 refs (35 branches et 35 tags) : $(echo "$before" | wc -l) lignes"

run "$after_run" BEFORE="$before" RESULT=success VERSION=1.4.0 || err "refs inchangées : l'étape de contrôle échoue : $(tail -2 "$work/out" | tr '\n' ' ')"

jq '.[34].object.sha = "moved"' "$work/data/tags.json" >"$work/data/tags2.json" && mv "$work/data/tags2.json" "$work/data/tags.json"
run "$after_run" BEFORE="$before" RESULT=success VERSION=1.4.0 && err "le 35e tag a bougé : l'étape de contrôle ne le voit pas"

: >"$work/gh-output"
run "$push_run" || err "deux jobs push sautés au-delà de la première page : l'étape échoue : $(tail -2 "$work/out" | tr '\n' ' ')"

verdicts=$(sed -n 's/^verdicts=//p' "$work/gh-output")
for findings in true false; do
  run "$verdict_run" RESULT=success FINDINGS="$findings" VERDICTS="$verdicts" ||
    err "self-test images : les deux verdicts attendus sont refusés (sortie matricielle $findings)"
done
wrong_verdicts=$(jq -c 'map(.findings = ["skipped"])' <<<"$verdicts")
if run "$verdict_run" RESULT=success FINDINGS=false VERDICTS="$wrong_verdicts"; then
  err "self-test images : un finding manquant sur la fixture vulnérable est accepté"
fi

exit "$fail"
