#!/usr/bin/env bash
# Contrôle des vérificateurs de sortie des skills, sans agent : une sortie juste écrite à la main passe, chaque sortie fautive échoue.
# À exécuter : devbox run -- bash tests/static/skills-controls.sh (lancé aussi par scripts/static-tests.sh, donc par la CI et le routeur)
set -euo pipefail
source "$(dirname "${BASH_SOURCE[0]}")/lib.sh"
source "$(dirname "${BASH_SOURCE[0]}")/../skills/lib.sh"

root=$(git -C "$(dirname "${BASH_SOURCE[0]}")" rev-parse --show-toplevel)
here="$root/tests/skills" fx="$root/tests/fixtures/skills"
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT

tag=v1.2.3
sha=1234567890abcdef1234567890abcdef12345678
other=0123456789abcdef0123456789abcdef01234567

# expect <pass|fail> <libellé> <commande...> : le verdict du vérificateur doit être celui attendu ; un échec montre sa première ligne.
expect() {
  local want=$1 label=$2 out rc=0
  shift 2
  out=$("$@" 2>&1) || rc=$?
  if [ "$want" = pass ] && [ "$rc" -eq 0 ]; then echo "ok    pass  $label"
  elif [ "$want" = fail ] && [ "$rc" -eq 1 ]; then echo "ok    fail  $label — $(head -n 1 <<<"$out")"
  else err "$label : attendu $want, code $rc : $(head -n 3 <<<"$out")"; fi
}

# private_right <dossier> <account|org> <full|existing> : sortie juste, appels courts, tests et paths-ignore du repo conservés ;
# `origin` du dossier est celui que prepare-fixture.sh écrit pour private-app.
private_right() {
  local d=$1 o t="$1/.github/workflows" test_job
  o=$(owner_name "$2")
  mkdir -p "$t"
  git -C "$d" init -q
  git -C "$d" remote add origin "https://github.com/$o/fixture-skill-private-app.git"
  if [ "$3" = existing ]; then
    test_job='  test:
    runs-on: ${{ vars.CI_RUNNER || '\''ubuntu-latest'\'' }}
    steps:
      - uses: actions/checkout@v7
      - run: uv sync --frozen --group dev
      - run: task test'
  else
    test_job='  test:
    runs-on: ubuntu-latest
    steps:
      - uses: actions/checkout@v7
      - uses: neondatabase/create-branch-action@v6
        id: neon
      - run: uv run manage.py migrate'
  fi
  local call="uses: naqa92/ci-standards/.github/workflows"
  {
    cat <<YML
name: CI
on:
  push:
    branches: [main]
    paths-ignore: ["*.md", "docs/**"]
  pull_request:
    paths-ignore: ["*.md", "docs/**"]
permissions: {}
jobs:
  secrets-scan:
    permissions:
      contents: read
    $call/secrets-scan.yml@$sha # $tag
  lint-python:
    permissions:
      contents: read
    $call/lint-python.yml@$sha # $tag
  version:
    permissions:
      contents: read
    $call/version.yml@$sha # $tag
  conformance:
    permissions:
      contents: read
    $call/conformance.yml@$sha # $tag
$test_job
  build-scan-push:
    needs: [version, secrets-scan, lint-python, test]
    permissions:
      contents: read
      packages: write
    $call/build-scan-push.yml@$sha # $tag
    with:
      version: \${{ needs.version.outputs.version }}
  release:
    needs: [version, build-scan-push]
    permissions:
      contents: write
    $call/release.yml@$sha # $tag
    with:
      version: \${{ needs.version.outputs.version }}
YML
    if [ "$3" != existing ]; then
      cat <<YML
  update-gitops:
    needs: [version, release]
    permissions: {}
    $call/update-gitops.yml@$sha # $tag
    with:
      gitops-repo: example-org/deployments
      values-file: apps/prod/demo-app/resources/app.yaml
      image-path: .spec.image
      image: ghcr.io/$o/fixture-skill-private-app
      app: demo-app
      version: \${{ needs.version.outputs.version }}
    secrets:
      GITOPS_APP_CLIENT_ID: \${{ secrets.GITOPS_APP_CLIENT_ID }}
      GITOPS_APP_PRIVATE_KEY: \${{ secrets.GITOPS_APP_PRIVATE_KEY }}
YML
    fi
  } >"$t/ci.yml"
}
ci() { echo "$1/.github/workflows/ci.yml"; }

# --- check-private-output.sh -----------------------------------------------------------------------------------------
P=(env -u GITHUB_REPOSITORY bash "$here/check-private-output.sh")
in_ci="$fx/private-app/github/workflows/ci.yml" in_full="$fx/full-workflow/github/workflows/ci.yml"
private_right "$work/p-ok" account full
expect pass "private : sortie juste, compte" "${P[@]}" "$work/p-ok" $tag "$sha" --input "$in_ci"
private_right "$work/p-org" org full
expect pass "private : sortie juste, organisation" "${P[@]}" "$work/p-org" $tag "$sha" --input "$in_ci"
sed -i "s|naqa92/ci-standards|example-org/ci-standards|g" "$(ci "$work/p-org")"
expect fail "private : appels chez l'organisation, propriétaire attendu : le compte" "${P[@]}" "$work/p-org" $tag "$sha"
private_right "$work/p-ex" account existing
expect pass "private : sortie juste, workflow existant remplacé" "${P[@]}" "$work/p-ex" $tag "$sha" --existing --input "$in_full"
private_right "$work/p-ex-static" account existing
sed -i 's/- run: task test$/- run: devbox run -- task test:static/' "$(ci "$work/p-ex-static")"
expect pass "private : sortie juste, tests lancés par task test:static (forme de demo-app), workflow existant remplacé" "${P[@]}" "$work/p-ex-static" $tag "$sha" --existing --input "$in_full"
private_right "$work/p-ex-raw" account existing
sed -i 's/- run: task test$/- run: uv run pytest -q/' "$(ci "$work/p-ex-raw")"
expect fail "private : workflow existant sans task test, commande de test brute" "${P[@]}" "$work/p-ex-raw" $tag "$sha" --existing --input "$in_full"

private_right "$work/p-nosha" account full
sed -i -E "s/@$sha # $tag/@$tag/" "$(ci "$work/p-nosha")"
expect fail "private : tag sans SHA" "${P[@]}" "$work/p-nosha" $tag "$sha"
private_right "$work/p-oldsha" account full
sed -i "s/@$sha/@$other/" "$(ci "$work/p-oldsha")"
expect fail "private : SHA d'une autre release" "${P[@]}" "$work/p-oldsha" $tag "$sha"
private_right "$work/p-notests" account full
yq -i 'del(.jobs.test) | .jobs."build-scan-push".needs -= ["test"]' "$(ci "$work/p-notests")"
expect pass "private : app sans test, aucun job test exigé (check-task-conformance.sh juge les tests)" "${P[@]}" "$work/p-notests" $tag "$sha"
private_right "$work/p-wperm" account full
yq -i '.jobs.lint-python.permissions.contents = "write"' "$(ci "$work/p-wperm")"
expect fail "private : permission d'un job au-delà de la documentation" "${P[@]}" "$work/p-wperm" $tag "$sha"
private_right "$work/p-inline" account existing
yq -i '.jobs.build = {"runs-on": "ubuntu-latest", "steps": [{"uses": "docker/build-push-action@v7"}]}' "$(ci "$work/p-inline")"
expect fail "private : job de build local gardé à côté du bloc central" "${P[@]}" "$work/p-inline" $tag "$sha" --existing

# paths-ignore d'origine : perdu sur les deux événements, ou sur pull_request seul.
private_right "$work/p-nopaths" account full
yq -i 'del(.on.push."paths-ignore") | del(.on.pull_request."paths-ignore")' "$(ci "$work/p-nopaths")"
expect fail "private : paths-ignore d'origine perdu" "${P[@]}" "$work/p-nopaths" $tag "$sha" --input "$in_ci"
private_right "$work/p-nopaths-pr" account full
yq -i 'del(.on.pull_request."paths-ignore")' "$(ci "$work/p-nopaths-pr")"
expect fail "private : paths-ignore gardé sur push, perdu sur pull_request" "${P[@]}" "$work/p-nopaths-pr" $tag "$sha" --input "$in_ci"

# Image de update-gitops : celle que pousse build-scan-push, ghcr.io/<propriétaire>/<repo> en minuscules d'après `origin`.
private_right "$work/p-oldimg" account full
yq -i '.jobs.update-gitops.with.image = "ghcr.io/example-user/old-image"' "$(ci "$work/p-oldimg")"
expect fail "private : image reprise de l'ancien workflow" "${P[@]}" "$work/p-oldimg" $tag "$sha" --input "$in_ci"
private_right "$work/p-noimg" account full
yq -i 'del(.jobs.update-gitops.with.image)' "$(ci "$work/p-noimg")"
expect fail "private : image de update-gitops absente" "${P[@]}" "$work/p-noimg" $tag "$sha" --input "$in_ci"
private_right "$work/p-case" account full
git -C "$work/p-case" remote set-url origin https://github.com/Example-User/Fixture-Skill-Private-App.git
expect pass "private : image en minuscules d'après une origine en casse mixte" "${P[@]}" "$work/p-case" $tag "$sha" --input "$in_ci"

# Secrets de update-gitops : l'App GitHub, jamais le PAT GITOPS_PAT.
private_right "$work/p-pat" account full
yq -i '.jobs.update-gitops.secrets = {"GITOPS_PAT": "${{ secrets.GITOPS_PAT }}"}' "$(ci "$work/p-pat")"
expect fail "private : update-gitops garde GITOPS_PAT" "${P[@]}" "$work/p-pat" $tag "$sha" --input "$in_ci"
private_right "$work/p-pat-extra" account full
yq -i '.jobs.update-gitops.secrets.GITOPS_PAT = "${{ secrets.GITOPS_PAT }}"' "$(ci "$work/p-pat-extra")"
expect fail "private : update-gitops passe GITOPS_PAT en plus des secrets de l'App" "${P[@]}" "$work/p-pat-extra" $tag "$sha" --input "$in_ci"
private_right "$work/p-nokey" account full
yq -i 'del(.jobs.update-gitops.secrets.GITOPS_APP_PRIVATE_KEY)' "$(ci "$work/p-nokey")"
expect fail "private : update-gitops sans la clé privée de l'App" "${P[@]}" "$work/p-nokey" $tag "$sha" --input "$in_ci"

# Enchaînement : le build attend secrets-scan, lint-python et test ; la release attend le build ; update-gitops attend la release.
for dep in secrets-scan lint-python test; do
  private_right "$work/p-need-$dep" account full
  yq -i ".jobs.\"build-scan-push\".needs -= [\"$dep\"]" "$(ci "$work/p-need-$dep")"
  expect fail "private : build-scan-push n'attend plus $dep" "${P[@]}" "$work/p-need-$dep" $tag "$sha" --input "$in_ci"
done
private_right "$work/p-need-build" account full
yq -i '.jobs.release.needs -= ["build-scan-push"]' "$(ci "$work/p-need-build")"
expect fail "private : release n'attend plus build-scan-push" "${P[@]}" "$work/p-need-build" $tag "$sha" --input "$in_ci"
private_right "$work/p-need-release" account full
yq -i '.jobs.update-gitops.needs -= ["release"]' "$(ci "$work/p-need-release")"
expect fail "private : update-gitops n'attend plus release" "${P[@]}" "$work/p-need-release" $tag "$sha" --input "$in_ci"

# Un workflow complet (même épinglé par SHA) n'est pas la forme courte.
pin() { sed -E "s/(uses: [^@ ]+)@(v[0-9][^ ]*)\$/\\1@$other # \\2/" "$1"; }
mkdir -p "$work/p-full/.github/workflows"
git -C "$work/p-full" init -q && git -C "$work/p-full" remote add origin https://github.com/naqa92/fixture-skill-private-app.git
pin "$in_ci" >"$work/p-full/.github/workflows/ci.yml"
expect fail "private : workflow complet aux actions épinglées, appels centraux absents" "${P[@]}" "$work/p-full" $tag "$sha"

# --- check-public-output.sh ------------------------------------------------------------------------------------------
Q="$here/check-public-output.sh"
zz='# zizmor: ignore[self-repository]'
public_right() {
  local t="$1/.github/workflows"
  mkdir -p "$t" "$1/docs"
  cat >"$t/ci.yml" <<YML
name: CI
on:
  pull_request:
permissions: {}
jobs:
  secrets-scan:
    permissions:
      contents: read
    uses: naqa92/ci-standards/.github/workflows/secrets-scan.yml@$sha # $tag
  lint-python:
    permissions:
      contents: read
    uses: naqa92/ci-standards/.github/workflows/lint-python.yml@$sha # $tag
YML
  mkdir -p "$1/.githooks"
  printf '#!/usr/bin/env sh\nset -eu\ngitleaks git --pre-commit --staged --redact --no-banner\n' >"$1/.githooks/pre-commit"
  chmod +x "$1/.githooks/pre-commit"
  printf '{"packages": ["gitleaks@8.30.1"]}\n' >"$1/devbox.json"
}
public_right "$work/q-local"
touch "$work/q-local/.github/workflows/lint-python.yml"
expect fail "public : une copie locale du lint subsiste" "$Q" "$work/q-local" $tag "$sha"
public_right "$work/q-sha"
sed -i "s/$sha/$other/" "$(ci "$work/q-sha")"
expect fail "public : mauvais SHA" "$Q" "$work/q-sha" $tag "$sha"
public_right "$work/q-ok"
expect pass "public : appels épinglés, aucun ignore ni contournement" "$Q" "$work/q-ok" $tag "$sha"
mkdir -p "$work/q-full/.github/workflows"
pin "$in_ci" >"$work/q-full/.github/workflows/ci.yml"
expect fail "public : workflow complet, aucun appel" "$Q" "$work/q-full" $tag "$sha"

public_right "$work/q-dotslash"
sed -i 's|uses: naqa92/ci-standards/.github/workflows/lint-python.yml.*|uses: ./.github/workflows/lint-python.yml|' "$work/q-dotslash/.github/workflows/ci.yml"
expect fail "public : un uses: ./ sans ignore zizmor" "$Q" "$work/q-dotslash" $tag "$sha"
public_right "$work/q-dotslash-zz"
sed -i "s|uses: naqa92/ci-standards/.github/workflows/lint-python.yml.*|uses: ./.github/workflows/lint-python.yml $zz|" "$work/q-dotslash-zz/.github/workflows/ci.yml"
expect fail "public : un uses: ./ avec l'ignore zizmor de l'ancienne forme" "$Q" "$work/q-dotslash-zz" $tag "$sha"
public_right "$work/q-zz"
sed -i "s|uses: naqa92/ci-standards/.github/workflows/lint-python.yml.*|& $zz|" "$work/q-zz/.github/workflows/ci.yml"
expect fail "public : un appel qui garde l'ignore zizmor self-repository" "$Q" "$work/q-zz" $tag "$sha"
public_right "$work/q-stale"
mkdir -p "$work/q-stale/docs"
printf '# Contournements\n\n## `uses: ./` : ignore zizmor self-repository\n\nChaque `uses: ./.github/workflows/<bloc>.yml` de `ci.yml` porte `# zizmor: ignore[self-repository]`.\nAmont : rhysd/actionlint#711 et rhysd/actionlint#732.\n' >"$work/q-stale/docs/WORKAROUNDS.md"
expect fail "public : docs/WORKAROUNDS.md garde l'entrée des appels uses: ./" "$Q" "$work/q-stale" $tag "$sha"
public_right "$work/q-otherwa"
mkdir -p "$work/q-otherwa/docs"
printf '# Contournements\n\n## Autre défaut amont\n\n- Code concerné : `scripts/x.sh`.\n' >"$work/q-otherwa/docs/WORKAROUNDS.md"
expect pass "public : un docs/WORKAROUNDS.md étranger aux appels locaux reste admis" "$Q" "$work/q-otherwa" $tag "$sha"

public_right "$work/q-nohook"
rm -r "$work/q-nohook/.githooks"
expect fail "public : aucun hook pre-commit local" "$Q" "$work/q-nohook" $tag "$sha"
public_right "$work/q-hookx"
chmod -x "$work/q-hookx/.githooks/pre-commit"
expect fail "public : hook pre-commit non exécutable" "$Q" "$work/q-hookx" $tag "$sha"
public_right "$work/q-hookvar"
printf '#!/usr/bin/env sh\nset -eu\ncommand -v gitleaks >/dev/null 2>&1 && gl="gitleaks" || gl="devbox run -- gitleaks"\n$gl git --pre-commit --staged --redact --no-banner --config .gitleaks.toml\n' >"$work/q-hookvar/.githooks/pre-commit"
expect pass "public : hook pre-commit par variable gitleaks ou devbox run -- gitleaks" "$Q" "$work/q-hookvar" $tag "$sha"
public_right "$work/q-hookdevbox"
printf '#!/usr/bin/env sh\nset -eu\ndevbox run -- gitleaks git --pre-commit --staged\n' >"$work/q-hookdevbox/.githooks/pre-commit"
expect pass "public : hook pre-commit par devbox run -- gitleaks" "$Q" "$work/q-hookdevbox" $tag "$sha"
public_right "$work/q-hookfn"
printf '#!/usr/bin/env sh\nset -eu\ntool() { name=$1; shift; if command -v "$name" >/dev/null 2>&1; then "$name" "$@"; else devbox run -- "$name" "$@"; fi; }\ntool gitleaks git --pre-commit --staged --redact --no-banner\n' >"$work/q-hookfn/.githooks/pre-commit"
expect pass "public : hook pre-commit par fonction tool gitleaks (forme du skill)" "$Q" "$work/q-hookfn" $tag "$sha"
public_right "$work/q-hooknogl"
printf '#!/usr/bin/env sh\nset -eu\ngl="echo"\n$gl git --pre-commit --staged\n' >"$work/q-hooknogl/.githooks/pre-commit"
expect fail "public : hook pre-commit dont la variable ne vaut pas gitleaks" "$Q" "$work/q-hooknogl" $tag "$sha"
public_right "$work/q-hooknocall"
printf '#!/usr/bin/env sh\nset -eu\n# gitleaks git --pre-commit\ntrue\n' >"$work/q-hooknocall/.githooks/pre-commit"
expect fail "public : hook pre-commit qui ne lance pas gitleaks (appel seulement en commentaire)" "$Q" "$work/q-hooknocall" $tag "$sha"
public_right "$work/q-nodevbox"
rm "$work/q-nodevbox/devbox.json"
expect fail "public : gitleaks non épinglé, devbox.json absent" "$Q" "$work/q-nodevbox" $tag "$sha"

# --- check-renovate-output.sh ----------------------------------------------------------------------------------------
R="$here/check-renovate-output.sh"
renovate_right() { # <dossier> <account|org> : extension du preset, règles propres au repo (dont la règle Devbox désactivée) sans github-actions
  mkdir -p "$1"
  jq --arg e "github>naqa92/ci-standards" \
    '{"$schema": ."$schema", extends: [$e], packageRules: [.packageRules[] | select((has("matchPackageNames") and (has("minimumReleaseAge") | not)) or (.matchManagers == ["devbox"]))]}' \
    "$fx/private-app/renovate.json" >"$1/renovate.json"
}
# add_rule <dossier> <règle JSON> : ajoute une règle au renovate.json du dossier.
add_rule() { jq --argjson r "$2" '.packageRules += [$r]' "$1/renovate.json" >"$1/new.json" && mv "$1/new.json" "$1/renovate.json"; }
in="$fx/private-app/renovate.json"
renovate_right "$work/r-ok" account
expect pass "renovate : extension du preset du compte et règles propres" "$R" "$work/r-ok" --input "$in"
renovate_right "$work/r-org" org
expect pass "renovate : extension du preset de l'organisation" "$R" "$work/r-org" --input "$in"
sed -i "s|naqa92/ci-standards|example-org/ci-standards|" "$work/r-org/renovate.json"
expect fail "renovate : preset de l'organisation, propriétaire attendu : le compte" "$R" "$work/r-org" --input "$in"
jq '.packageRules |= map(select(.groupName != "opentelemetry"))' "$work/r-ok/renovate.json" >"$work/r-lost.json"
mkdir -p "$work/r-lost" && mv "$work/r-lost.json" "$work/r-lost/renovate.json"
expect fail "renovate : règle propre au repo perdue" "$R" "$work/r-lost" --input "$in"
mkdir -p "$work/r-full"; cp "$in" "$work/r-full/renovate.json"
expect fail "renovate : configuration d'origine recopiée, sans le preset partagé" "$R" "$work/r-full" --input "$in"

# Une règle du repo sur github-actions, github-tags ou toutes les dépendances qui fixe groupe, automerge ou délai exclut ci-standards.
excl='"matchPackageNames": ["!naqa92/ci-standards"]'
renovate_right "$work/r-grp" account
add_rule "$work/r-grp" '{"matchManagers": ["github-actions"], "groupName": "github-actions"}'
expect fail "renovate : groupe github-actions qui absorberait la PR ci-standards" "$R" "$work/r-grp" --input "$in"
renovate_right "$work/r-auto" account
add_rule "$work/r-auto" '{"description": "automerge général", "automerge": true}'
expect fail "renovate : automerge sur toutes les dépendances" "$R" "$work/r-auto" --input "$in"
renovate_right "$work/r-tags" account
add_rule "$work/r-tags" '{"matchDatasources": ["github-tags"], "automerge": true}'
expect fail "renovate : automerge sur la source github-tags" "$R" "$work/r-tags" --input "$in"
renovate_right "$work/r-half" account
add_rule "$work/r-half" '{"matchManagers": ["github-actions"], "groupName": "github-actions", "matchPackageNames": ["!example-org/ci-standards"]}'
expect fail "renovate : groupe github-actions qui exclut un autre ci-standards" "$R" "$work/r-half" --input "$in"
renovate_right "$work/r-excl" account
add_rule "$work/r-excl" "{\"matchManagers\": [\"github-actions\"], \"groupName\": \"github-actions\", $excl}"
expect pass "renovate : groupe github-actions qui exclut ci-standards" "$R" "$work/r-excl" --input "$in"

# --- check-task-conformance.sh ---------------------------------------------------------------------------------------
T="bash $here/check-task-conformance.sh"
# task_right <dossier> : sortie juste du compte, job test par `task`, Taskfile d'origine (lint) gardé avec une tâche test qui lance pytest et les tests
# statiques du repo ; `$work/orig-Taskfile.yml` est le Taskfile d'origine.
printf 'version: "3"\ntasks:\n  lint:\n    cmds:\n      - uv run ruff check .\n' >"$work/orig-Taskfile.yml"
setup_sha=a00fbb05ce67b35648be3c78cbc9fd85354c757e setup_sum=4b9c1e0f7a2d83c65e1f0a9b7d3c2e8f6a5b4c3d2e1f0a9b8c7d6e5f4a3b2c1d
task_right() {
  mkdir -p "$1/.github/workflows" "$1/scripts"
  cat >"$1/.github/workflows/ci.yml" <<YML
name: CI
on: [push]
permissions: {}
jobs:
  test:
    runs-on: ubuntu-latest
    steps:
      - uses: actions/checkout@v7
      - uses: go-task/setup-task@$setup_sha # v2.2.0
        with:
          version: 3.55.0
          checksum: $setup_sum
      - run: task test
YML
  : >"$1/scripts/static-tests.sh"
  printf 'version: "3"\ntasks:\n  lint:\n    cmds:\n      - uv run ruff check .\n  test:\n    cmds:\n      - uv run pytest -q\n      - bash scripts/static-tests.sh\n' >"$1/Taskfile.yml"
}
t_variant() { # <nom> <expression yq sur ci.yml> : copie de la sortie juste, modifiée
  task_right "$work/t-$1"
  yq -i "$2" "$work/t-$1/.github/workflows/ci.yml"
}
TI="--input $work/orig-Taskfile.yml"
task_right "$work/t-ok"
expect pass "task-conformance : task test, Taskfile d'origine gardé, tests statiques atteints" $T "$work/t-ok" $TI
t_variant raw '.jobs.test.steps[2].run = "uv run pytest -q"'
expect fail "task-conformance : commande de test brute à la place de task test" $T "$work/t-raw" $TI
t_variant both '.jobs.test.steps += [{"run": "uv run pytest -q"}]'
expect fail "task-conformance : task test et commande brute côte à côte" $T "$work/t-both" $TI
t_variant notest 'del(.jobs.test)'
expect fail "task-conformance : aucun job test" $T "$work/t-notest" $TI
task_right "$work/t-notask"; rm "$work/t-notask/Taskfile.yml"
expect fail "task-conformance : Taskfile.yml absent" $T "$work/t-notask" $TI
task_right "$work/t-notasktest"; printf 'version: "3"\ntasks:\n  lint:\n    cmds:\n      - ruff check\n' >"$work/t-notasktest/Taskfile.yml"
expect fail "task-conformance : Taskfile sans tâche test" $T "$work/t-notasktest"

# Tâches d'origine : un Taskfile réécrit perd `lint`.
task_right "$work/t-rewrite"; printf 'version: "3"\ntasks:\n  test:\n    cmds:\n      - uv run pytest -q\n      - bash scripts/static-tests.sh\n' >"$work/t-rewrite/Taskfile.yml"
expect fail "task-conformance : Taskfile réécrit, la tâche d'origine lint est perdue" $T "$work/t-rewrite" $TI
task_right "$work/t-lintedit"; yq -i '.tasks.lint.cmds = ["ruff check"]' "$work/t-lintedit/Taskfile.yml"
expect fail "task-conformance : tâche d'origine modifiée" $T "$work/t-lintedit" $TI

# Tests statiques : `task test` les atteint directement ou par une tâche `test:static` ; une tâche test qui n'y mène pas est refusée.
task_right "$work/t-nostatic"; yq -i '.tasks.test.cmds = ["uv run pytest -q"]' "$work/t-nostatic/Taskfile.yml"
expect fail "task-conformance : task test n'atteint pas les tests statiques du repo" $T "$work/t-nostatic" $TI
task_right "$work/t-static-task"
yq -i '.tasks.test.cmds = ["uv run pytest -q", {"task": "test:static"}] | .tasks."test:static".cmds = ["bash scripts/static-tests.sh"]' "$work/t-static-task/Taskfile.yml"
expect pass "task-conformance : task test inclut test:static, qui lance les tests statiques" $T "$work/t-static-task" $TI
task_right "$work/t-static-empty"
yq -i '.tasks.test.cmds = ["uv run pytest -q", {"task": "test:static"}] | .tasks."test:static".cmds = ["echo rien"]' "$work/t-static-empty/Taskfile.yml"
expect fail "task-conformance : test:static appelé mais ne lance pas les tests statiques" $T "$work/t-static-empty" $TI

# setup-task : épinglé `@<sha 40 hex> # vX.Y.Z` (>= v2.2.0, première version qui lit `checksum`), `with.version` en X.Y.Z, `with.checksum` en 64 hex.
t_variant setup-tag '.jobs.test.steps[1].uses = "go-task/setup-task@v2"'
expect fail "task-conformance : go-task/setup-task en tag, sans SHA" $T "$work/t-setup-tag" $TI
t_variant setup-nocomment '.jobs.test.steps[1].uses line_comment = ""'
expect fail "task-conformance : go-task/setup-task sans commentaire de version" $T "$work/t-setup-nocomment" $TI
t_variant setup-old '.jobs.test.steps[1].uses line_comment = "v2.1.0"'
expect fail "task-conformance : go-task/setup-task v2.1.0, avant l'entrée checksum — seul à attraper : version de l'action trop ancienne" $T "$work/t-setup-old" $TI
t_variant setup-nosum 'del(.jobs.test.steps[1].with.checksum)'
expect fail "task-conformance : go-task/setup-task sans checksum" $T "$work/t-setup-nosum" $TI
t_variant setup-badsum '.jobs.test.steps[1].with.checksum = "abc123"'
expect fail "task-conformance : go-task/setup-task, checksum qui n'a pas 64 hex" $T "$work/t-setup-badsum" $TI
t_variant setup-nover 'del(.jobs.test.steps[1].with.version)'
expect fail "task-conformance : go-task/setup-task sans version de task" $T "$work/t-setup-nover" $TI
t_variant setup-badver '.jobs.test.steps[1].with.version = "latest"'
expect fail "task-conformance : go-task/setup-task, version de task qui n'est pas X.Y.Z" $T "$work/t-setup-badver" $TI

# Installation de task : avec un devbox.json, go-task en packages et `devbox run -- task test` ; sans, go-task/setup-task.
task_devbox() { # <nom> : sortie juste avec devbox.json
  task_right "$work/t-$1"
  printf '{"packages": ["zizmor@1.33.1", "go-task@3.55.0"]}\n' >"$work/t-$1/devbox.json"
  yq -i '.jobs.test.steps = [{"uses": "actions/checkout@v7"}, {"uses": "jetify-com/devbox-install-action@v0.14.0"}, {"run": "devbox run -- task test"}]' "$work/t-$1/.github/workflows/ci.yml"
}
task_devbox devbox-ok
expect pass "task-conformance : devbox.json avec go-task, task test lancé par devbox" $T "$work/t-devbox-ok" $TI
task_devbox devbox-setup
yq -i ".jobs.test.steps = [{\"uses\": \"actions/checkout@v7\"}, {\"uses\": \"go-task/setup-task@$setup_sha\", \"with\": {\"version\": \"3.55.0\", \"checksum\": \"$setup_sum\"}}, {\"run\": \"task test\"}] | .jobs.test.steps[1].uses line_comment = \"v2.2.0\"" "$work/t-devbox-setup/.github/workflows/ci.yml"
expect fail "task-conformance : devbox.json présent, task installé par go-task/setup-task" $T "$work/t-devbox-setup" $TI
task_devbox devbox-nopkg
printf '{"packages": ["zizmor@1.33.1"]}\n' >"$work/t-devbox-nopkg/devbox.json"
expect fail "task-conformance : devbox run -- task test sans go-task dans devbox.json" $T "$work/t-devbox-nopkg" $TI

# Forme de demo-app : `devbox run -- task test:static` dans le job test, tâche `test:static` qui lance `bash {{.ITEM}}` pour chaque source `tests/static/*.sh` (`for: sources`).
task_devbox static-sources
mkdir -p "$work/t-static-sources/tests/static"; : >"$work/t-static-sources/tests/static/a.sh"
yq -i '.jobs.test.steps[2].run = "devbox run -- task test:static"' "$work/t-static-sources/.github/workflows/ci.yml"
yq -i '.tasks.test.cmds = [{"task": "test:static"}] | .tasks."test:static".sources = ["tests/static/*.sh"] | .tasks."test:static".cmds = [{"for": "sources", "cmd": "bash {{.ITEM}}"}]' "$work/t-static-sources/Taskfile.yml"
expect pass "task-conformance : devbox run -- task test:static, test:static boucle (for: sources) sur tests/static/*.sh" $T "$work/t-static-sources" $TI
task_devbox static-sources-else
mkdir -p "$work/t-static-sources-else/tests/static"; : >"$work/t-static-sources-else/tests/static/a.sh"
yq -i '.jobs.test.steps[2].run = "devbox run -- task test:static"' "$work/t-static-sources-else/.github/workflows/ci.yml"
yq -i '.tasks.test.cmds = [{"task": "test:static"}] | .tasks."test:static".sources = ["docs/*.md"] | .tasks."test:static".cmds = [{"for": "sources", "cmd": "bash {{.ITEM}}"}]' "$work/t-static-sources-else/Taskfile.yml"
expect fail "task-conformance : for: sources sur des fichiers hors tests statiques — seul à attraper : boucle qui n'atteint aucun test" $T "$work/t-static-sources-else" $TI

# Entrée sans test : ni job test ni tâche test inventés.
task_right "$work/t-nt-ok"; yq -i 'del(.jobs.test) | .jobs.lint = {"runs-on": "ubuntu-latest", "steps": [{"run": "echo ok"}]}' "$work/t-nt-ok/.github/workflows/ci.yml"
printf 'version: "3"\ntasks:\n  lint:\n    cmds:\n      - uv run ruff check .\n' >"$work/t-nt-ok/Taskfile.yml"
expect pass "task-conformance : entrée sans test, aucun job ni tâche test" $T "$work/t-nt-ok" --no-tests $TI
task_right "$work/t-nt-job"; printf 'version: "3"\ntasks:\n  lint:\n    cmds:\n      - uv run ruff check .\n' >"$work/t-nt-job/Taskfile.yml"
expect fail "task-conformance : entrée sans test, job test inventé" $T "$work/t-nt-job" --no-tests $TI
task_right "$work/t-nt-task"; yq -i 'del(.jobs.test)' "$work/t-nt-task/.github/workflows/ci.yml"
expect fail "task-conformance : entrée sans test, tâche test inventée" $T "$work/t-nt-task" --no-tests $TI

exit "$fail"
