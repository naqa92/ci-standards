#!/usr/bin/env bash
# Juges de l'action `.github/actions/conformance` (check-private-output.sh, check-renovate-output.sh, check-age-gate.sh, check-nix-cache.sh, check-compute.sh) rejoués sur la fixture conforme (rc 0) et sur
# une déviante par écart, bâtie ici depuis la conforme : chacune est refusée (rc 1) et la conforme reste intacte.
# À exécuter depuis la racine du repo : devbox run -- bash tests/static/conformance-cases.sh
set -euo pipefail
source "$(dirname "${BASH_SOURCE[0]}")/lib.sh"

conforme="$PWD/tests/fixtures/conformance/conforme"
private="$PWD/.github/actions/conformance/check-private-output.sh" renovate="$PWD/.github/actions/conformance/check-renovate-output.sh"
gate="$PWD/.github/actions/conformance/check-age-gate.sh" nix="$PWD/.github/actions/conformance/check-nix-cache.sh"
compute="$PWD/.github/actions/conformance/check-compute.sh"
tag=v1.0.0 sha=1234567890abcdef1234567890abcdef12345678
release="$PWD/.github/actions/conformance/check-release.sh"
for j in "$private" "$renovate" "$gate" "$nix" "$compute"; do [ -f "$j" ] || err "$j absent"; done
command -v jactionlint >/dev/null || err "jactionlint absent du PATH (devbox run -- bash tests/static/conformance-cases.sh)"
[ "$fail" = 0 ] || exit 1
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT

# app <nom> : copie de la conforme en dépôt git dont `origin` est celui du repo de la fixture ; `github/` devient `.github/` (zizmor et
# actionlint ne lisent pas les workflows de test de ci-standards).
app() {
  mkdir -p "$work/$1"
  cp -r "$conforme/." "$work/$1/"
  mv "$work/$1/github" "$work/$1/.github"
  git -C "$work/$1" init -q
  git -C "$work/$1" remote add origin https://github.com/naqa92/ci-standards.git
}
digest() { (cd "$1" && find . -path ./.git -prune -o -type f -print0 | sort -z | xargs -0 sha256sum | sha256sum); }

# verdict <attendu 0|1> <libellé> <commande...> : seul le code de retour décide.
verdict() {
  local want=$1 label=$2 rc=0 out
  shift 2
  out=$("$@" 2>&1) || rc=$?
  [ "$rc" -eq "$want" ] || err "$label : code $rc au lieu de $want ($out)"
}

# ci_case <cas> <édition de ci.yml> [<rc attendu, 1 par défaut> [<fichier de l'app à retirer>...]] : une seule édition de la conforme (et, le cas
# échéant, des fichiers retirés de l'app) ; le juge de ci.yml la refuse (rc 1) ou, pour une variante légitime, l'accepte (rc 0).
ci_case() {
  local name=$1 edit=$2 want=${3:-1} ci
  shift $(( $# < 3 ? $# : 3 ))
  app "$name"
  for f in "$@"; do rm "$work/$name/$f"; done
  ci="$work/$name/.github/workflows/ci.yml"
  case "$edit" in
    sed:*) sed -i -E "${edit#sed:}" "$ci" ;;
    *) yq -i "$edit" "$ci" ;;
  esac
  cmp -s "$ci" "$conforme/github/workflows/ci.yml" && { err "$name : la variante est identique à la conforme"; return; }
  verdict "$want" "$name" bash "$private" "$work/$name" "$tag" "$sha"
}

checks_ci='
  .jobs.checks = .jobs.conformance |
  .jobs.checks.uses = "naqa92/ci-standards/.github/workflows/checks.yml@'"$sha"'" |
  .jobs.checks.uses line_comment = "'"$tag"'" |
  del(.jobs.secrets-scan, .jobs.lint-python, .jobs.version, .jobs.conformance) |
  .jobs.build-scan-push.needs = ["checks", "test"] |
  .jobs.release.needs = ["checks", "build-scan-push"] |
  .jobs.update-gitops.needs = ["checks", "release"] |
  (.jobs[] | select(.with.version != null) | .with.version) = "${{ needs.checks.outputs.version }}"
'
gitops_case() {
  local name=$1 want=$2 origin=$3 edit=$4 runner=${5:-} ci
  local context=(env -u GITHUB_REPOSITORY)
  if [ -n "$runner" ]; then context=(env "GITHUB_REPOSITORY=$runner"); fi
  app "$name"
  git -C "$work/$name" remote set-url origin "https://github.com/$origin.git"
  ci="$work/$name/.github/workflows/ci.yml"
  yq -i "$checks_ci | $edit" "$ci"
  verdict "$want" "$name" "${context[@]}" bash "$private" "$work/$name" "$tag" "$sha" "${@:6}"
}

if [ "${1:-}" != checks ] && [ "${1:-}" != lint-needs ]; then
  backstage=example-org/catalog-app
  other=example-org/other-app
  helm_gitops='
    .jobs.update-gitops.with.app = "backstage" |
    .jobs.update-gitops.with."values-file" = "infrastructure/platform/backstage/values.yaml" |
    .jobs.update-gitops.with."image-path" = ".backstage.image.tag" |
    .jobs.update-gitops.with.image = "ghcr.io/example-org/catalog-app"
  '
  renamed_gitops='.jobs.deploy = .jobs.update-gitops | del(.jobs.update-gitops)'
  standard_gitops='.jobs.update-gitops.with.image = "ghcr.io/example-org/other-app"'

  gitops_case helm-catalog-app-origin 0 "$backstage" "$helm_gitops"
  gitops_case helm-catalog-app-github 0 "$other" "$helm_gitops" "$backstage"
  gitops_case helm-autre-appelant-origin 1 "$other" "$helm_gitops"
  gitops_case helm-autre-appelant-github 1 "$backstage" "$helm_gitops" "$other"
  gitops_case helm-depot-invalide 1 "$backstage" "$helm_gitops | .jobs.update-gitops.with.\"gitops-repo\" = \"autre\""
  gitops_case helm-autre-fichier 1 "$backstage" "$helm_gitops | .jobs.update-gitops.with.\"values-file\" = \"infrastructure/platform/backstage/../other.yaml\""
  gitops_case helm-autre-cle 1 "$backstage" "$helm_gitops | .jobs.update-gitops.with.\"image-path\" = \".backstage.image.repository\""
  gitops_case helm-sans-image 1 "$backstage" "$helm_gitops | del(.jobs.update-gitops.with.image)"
  gitops_case helm-racine 0 "$other" "$helm_gitops | $standard_gitops | .jobs.update-gitops.with.\"image-path\" = \".image.tag\""
  gitops_case helm-image-personnalisee 0 "$other" "$helm_gitops | .jobs.build-scan-push.with.image-name = \"api\" | .jobs.update-gitops.with.image = \"ghcr.io/example-org/api\""
  gitops_case helm-version-build-divergente 1 "$backstage" "$helm_gitops | .jobs.build-scan-push.with.version = \"1.2.3\""
  gitops_case helm-version-release-divergente 1 "$backstage" "$helm_gitops | .jobs.release.with.version = \"1.2.3\""
  gitops_case helm-version-hors-checks 1 "$backstage" "$helm_gitops | .jobs.update-gitops.with.version = \"1.2.3\""
  gitops_case helm-sans-release 1 "$backstage" "$helm_gitops | .jobs.update-gitops.needs = [\"checks\"]"
  gitops_case helm-sans-secret 1 "$backstage" "$helm_gitops | del(.jobs.update-gitops.secrets.GITOPS_APP_PRIVATE_KEY)"

  gitops_case image-complete-job-renomme 0 "$other" "$standard_gitops | $renamed_gitops"
  gitops_case mauvaise-image-job-renomme 1 "$other" "$standard_gitops | $renamed_gitops | .jobs.deploy.with.image = \"ghcr.io/$backstage\""
  gitops_case helm-fichier-manifeste 1 "$other" "$standard_gitops | $renamed_gitops | .jobs.deploy.with.\"image-path\" = \".backstage.image.tag\""
  gitops_case mauvaise-image-mode-existing 1 "$other" "$standard_gitops | .jobs.update-gitops.with.image = \"ghcr.io/$backstage\"" "" --existing
  gitops_case helm-autre-appelant-job-renomme 1 "$other" "$helm_gitops | $renamed_gitops"
fi
if [ "${1:-}" = gitops-helm ]; then exit "$fail"; fi

if [ "${1:-}" != checks ]; then
  python_lint='
    .jobs.audit-api = {"uses": "naqa92/ci-standards/.github/workflows/lint-python.yml@'"$sha"'", "with": {"working-directory": "api"}} |
    .jobs.audit-api.uses line_comment = "'"$tag"'"
  '
  node_lint='
    .jobs.format-web = {"uses": "naqa92/ci-standards/.github/workflows/lint-node.yml@'"$sha"'", "with": {"working-directory": "web"}} |
    .jobs.format-web.uses line_comment = "'"$tag"'"
  '
  checks_sans_lint="$checks_ci | .jobs.checks.with.language = \"\""

  ci_case checks-python-autonome "$checks_sans_lint | $python_lint | .jobs.build-scan-push.needs += [\"audit-api\"]" 0 pyproject.toml
  ci_case checks-sans-besoin-audit-python "$checks_sans_lint | $python_lint" 1 pyproject.toml
  ci_case blocs-node-autonome "$node_lint | .jobs.build-scan-push.needs += [\"format-web\"]" 0
  ci_case blocs-sans-besoin-lint-node "$node_lint"

  ci_case checks-deux-lints-autonomes "$checks_sans_lint | $python_lint | $node_lint | .jobs.build-scan-push.needs += [\"audit-api\", \"format-web\"]" 0 pyproject.toml
  ci_case checks-un-lint-ignore "$checks_sans_lint | $python_lint | $node_lint | .jobs.build-scan-push.needs += [\"audit-api\"]" 1 pyproject.toml
  ci_case blocs-deux-lints-autonomes "$python_lint | $node_lint | .jobs.build-scan-push.needs += [\"audit-api\", \"format-web\"]" 0
  ci_case blocs-un-lint-ignore "$python_lint | $node_lint | .jobs.build-scan-push.needs += [\"format-web\"]"
fi
if [ "${1:-}" = lint-needs ]; then exit "$fail"; fi

ci_case checks-conforme "$checks_ci" 0
ci_case checks-python-explicite "$checks_ci | .jobs.checks.with.language = \"python\"" 0
ci_case checks-lint-node-avec-pyproject "$checks_ci | .jobs.checks.with.language = \"node\""
ci_case checks-permission-hors-readme "$checks_ci | .jobs.checks.permissions.packages = \"write\""

# go_case <cas> <édition de ci.yml> <rc attendu> : la conforme devient un module Go (go.mod à la place de pyproject.toml).
go_case() {
  local name=$1 edit=$2 want=$3
  app "$name"
  rm "$work/$name/pyproject.toml"
  printf 'module example.com/app\n\ngo 1.27.3\n' >"$work/$name/go.mod"
  yq -i "$edit" "$work/$name/.github/workflows/ci.yml"
  verdict "$want" "$name" bash "$private" "$work/$name" "$tag" "$sha"
}
go_lint='
  .jobs.lint-go = {"uses": "naqa92/ci-standards/.github/workflows/lint-go.yml@'"$sha"'", "permissions": {"contents": "read"}} |
  .jobs.lint-go.uses line_comment = "'"$tag"'"
'
go_case checks-go "$checks_ci | .jobs.checks.with.language = \"go\"" 0
go_case checks-go-sans-lint "$checks_ci | .jobs.checks.with.language = \"\"" 1
go_case checks-go-lint-autonome "$checks_ci | .jobs.checks.with.language = \"\" | $go_lint | .jobs.build-scan-push.needs += [\"lint-go\"]" 0
go_case blocs-go-sans-lint-go "del(.jobs.lint-python) | .jobs.build-scan-push.needs = [\"secrets-scan\", \"version\", \"test\"]" 1
go_case blocs-go-autonome "del(.jobs.lint-python) | $go_lint | .jobs.build-scan-push.needs = [\"secrets-scan\", \"version\", \"lint-go\", \"test\"]" 0
go_case blocs-go-sans-besoin-lint-go "del(.jobs.lint-python) | $go_lint | .jobs.build-scan-push.needs = [\"secrets-scan\", \"version\", \"test\"]" 1
go_case blocs-go-golangci-local "del(.jobs.lint-python) | $go_lint | .jobs.build-scan-push.needs = [\"secrets-scan\", \"version\", \"lint-go\", \"test\"] | .jobs.test.steps += [{\"run\": \"golangci-lint run\"}]" 1

# rust_case <cas> <édition de ci.yml> <rc attendu> : la conforme devient un projet Rust (Cargo.toml à la place de pyproject.toml).
rust_case() {
  local name=$1 edit=$2 want=$3
  app "$name"
  rm "$work/$name/pyproject.toml"
  printf '[package]\nname = "app"\nversion = "0.1.0"\nedition = "2024"\n' >"$work/$name/Cargo.toml"
  yq -i "$edit" "$work/$name/.github/workflows/ci.yml"
  verdict "$want" "$name" bash "$private" "$work/$name" "$tag" "$sha"
}
rust_lint='
  .jobs.lint-rust = {"uses": "naqa92/ci-standards/.github/workflows/lint-rust.yml@'"$sha"'", "permissions": {"contents": "read"}} |
  .jobs.lint-rust.uses line_comment = "'"$tag"'"
'
rust_case checks-rust "$checks_ci | .jobs.checks.with.language = \"rust\"" 0
rust_case checks-rust-sans-lint "$checks_ci | .jobs.checks.with.language = \"\"" 1
rust_case checks-rust-lint-autonome "$checks_ci | .jobs.checks.with.language = \"\" | $rust_lint | .jobs.build-scan-push.needs += [\"lint-rust\"]" 0
rust_case blocs-rust-sans-lint-rust "del(.jobs.lint-python) | .jobs.build-scan-push.needs = [\"secrets-scan\", \"version\", \"test\"]" 1
rust_case blocs-rust-autonome "del(.jobs.lint-python) | $rust_lint | .jobs.build-scan-push.needs = [\"secrets-scan\", \"version\", \"lint-rust\", \"test\"]" 0
rust_case blocs-rust-sans-besoin-lint-rust "del(.jobs.lint-python) | $rust_lint | .jobs.build-scan-push.needs = [\"secrets-scan\", \"version\", \"test\"]" 1
rust_case blocs-rust-clippy-local "del(.jobs.lint-python) | $rust_lint | .jobs.build-scan-push.needs = [\"secrets-scan\", \"version\", \"lint-rust\", \"test\"] | .jobs.test.steps += [{\"run\": \"cargo clippy -- -D warnings\"}]" 1

# dotnet_case <cas> <édition de ci.yml> <rc attendu> [cible] : la conforme devient un projet C# (cible à la place de pyproject.toml).
dotnet_case() {
  local name=$1 edit=$2 want=$3 target=${4:-App.csproj}
  app "$name"
  rm "$work/$name/pyproject.toml"
  echo '<Project Sdk="Microsoft.NET.Sdk" />' >"$work/$name/$target"
  yq -i "$edit" "$work/$name/.github/workflows/ci.yml"
  verdict "$want" "$name" bash "$private" "$work/$name" "$tag" "$sha"
}
dotnet_lint='
  .jobs.lint-dotnet = {"uses": "naqa92/ci-standards/.github/workflows/lint-dotnet.yml@'"$sha"'", "permissions": {"contents": "read"}} |
  .jobs.lint-dotnet.uses line_comment = "'"$tag"'"
'
dotnet_case checks-dotnet "$checks_ci | .jobs.checks.with.language = \"dotnet\"" 0
dotnet_case checks-dotnet-sans-lint "$checks_ci | .jobs.checks.with.language = \"\"" 1
dotnet_case checks-dotnet-slnx-sans-lint "$checks_ci | .jobs.checks.with.language = \"\"" 1 App.slnx
dotnet_case checks-dotnet-lint-autonome "$checks_ci | .jobs.checks.with.language = \"\" | $dotnet_lint | .jobs.build-scan-push.needs += [\"lint-dotnet\"]" 0
dotnet_case blocs-dotnet-sans-lint-dotnet "del(.jobs.lint-python) | .jobs.build-scan-push.needs = [\"secrets-scan\", \"version\", \"test\"]" 1
dotnet_case blocs-dotnet-autonome "del(.jobs.lint-python) | $dotnet_lint | .jobs.build-scan-push.needs = [\"secrets-scan\", \"version\", \"lint-dotnet\", \"test\"]" 0
dotnet_case blocs-dotnet-sans-besoin-lint-dotnet "del(.jobs.lint-python) | $dotnet_lint | .jobs.build-scan-push.needs = [\"secrets-scan\", \"version\", \"test\"]" 1
dotnet_case blocs-dotnet-format-local "del(.jobs.lint-python) | $dotnet_lint | .jobs.build-scan-push.needs = [\"secrets-scan\", \"version\", \"lint-dotnet\", \"test\"] | .jobs.test.steps += [{\"run\": \"dotnet format --verify-no-changes\"}]" 1
if [ "${1:-}" = checks ]; then
  app checks-blocs-autonomes
  verdict 0 "checks-blocs-autonomes" bash "$private" "$work/checks-blocs-autonomes" "$tag" "$sha"
  exit "$fail"
fi

# renovate_case <cas> <édition jq> [--input] [--devbox] [<rc attendu, 1 par défaut>] : une seule édition de renovate.json ; --input donne la
# configuration d'origine ; --devbox ajoute un `devbox.json` à l'app (la règle Devbox désactivée n'est exigée qu'alors).
renovate_case() {
  local name=$1 edit=$2 extra=() r devbox=0 want=1
  shift 2
  for a in "$@"; do
    case "$a" in
      --input) extra=(--input "$conforme/renovate.json") ;;
      --devbox) devbox=1 ;;
      *) want=$a ;;
    esac
  done
  app "$name"
  [ "$devbox" = 0 ] || echo '{"packages": []}' >"$work/$name/devbox.json"
  r="$work/$name/renovate.json"
  jq "$edit" "$r" >"$r.new" && mv "$r.new" "$r"
  cmp -s "$r" "$conforme/renovate.json" && { err "$name : la déviante est identique à la conforme"; return; }
  verdict "$want" "$name" bash "$renovate" "$work/$name" "${extra[@]}"
}

# Conforme : les deux juges passent et ne touchent pas la fixture.
app conforme
before=$(digest "$work/conforme")
verdict 0 "conforme : ci.yml" bash "$private" "$work/conforme" "$tag" "$sha"
verdict 0 "conforme : renovate.json" bash "$renovate" "$work/conforme" --input "$conforme/renovate.json"
[ "$(digest "$work/conforme")" = "$before" ] || err "conforme : un juge a modifié la fixture"

ci_case appel-tag-seul 'sed:s#(secrets-scan\.yml)@[0-9a-f]{40} \# v1\.0\.0#\1@v1.0.0#'
ci_case appel-sans-commentaire-version 'sed:s#(secrets-scan\.yml@[0-9a-f]{40}) \# v1\.0\.0#\1#'
ci_case fail-on-findings-false '.jobs.secrets-scan.with."fail-on-findings" = false'
ci_case job-local-bloc-central '.jobs.lint-ruff = {"runs-on": "ubuntu-latest", "steps": [{"run": "ruff check ."}]}'
ci_case needs-manquant '.jobs.build-scan-push.needs = ["version", "secrets-scan", "test"]'
ci_case needs-version-retire '.jobs.build-scan-push.needs = ["secrets-scan", "lint-python", "test"]'
ci_case conformance-absent 'del(.jobs.conformance)'
ci_case lint-python-absent 'del(.jobs.lint-python) | .jobs.build-scan-push.needs = ["version", "secrets-scan", "test"]'
ci_case dockerfile-sans-build-scan-push 'del(.jobs.build-scan-push) | .jobs.release.needs = ["version"]'
# Blocs selon le contenu de l'app : update-gitops est optionnel ; sans Dockerfile, ni build, ni release, ni déploiement ; Python garde lint-python.
ci_case sans-gitops 'del(.jobs.update-gitops)' 0
ci_case sans-dockerfile-python 'del(.jobs.build-scan-push, .jobs.release, .jobs.update-gitops)' 0 Dockerfile
ci_case update-gitops-sans-needs-release '.jobs.update-gitops.needs = ["version"]'
ci_case actionlint '.jobs.test.steps += [{"run": "echo ${{ inconnu.valeur }}"}]'
# Les commentaires d'ignore écrits dans le ci.yml de l'app ne desserrent pas le juge : jactionlint les lit (`--no-ignores` les désactive), actionlint 1.7.12 non.
ci_case actionlint-ignore-actionlint 'sed:s#^jobs:$#jobs: \# actionlint ignore=.*#; /^        run: task test$/a\      - run: echo ${{ inconnu.valeur }}'
ci_case actionlint-ignore-jactionlint 'sed:s#^jobs:$#jobs: \# jactionlint ignore=.*#; /^        run: task test$/a\      - run: echo ${{ inconnu.valeur }}'
ci_case actionlint-ignore-zizmor-shellcheck 'sed:/^        run: task test$/a\      - run: echo $UNQ \# zizmor: ignore[shellcheck]'
# `$/` sans ignore : le juge (jactionlint, profil correctness) accepte l'appel d'un reusable workflow du dépôt de l'app et refuse `$/x@ref` ; l'étape
# d'installation du bloc fournit jactionlint 2.7.1 vérifié par somme, sans rhysd/actionlint.
self_repository_case() {
  local name=$1 want=$2 uses=$3
  app "$name"
  printf 'name: x\non: workflow_call\npermissions: {}\njobs:\n  x:\n    runs-on: ubuntu-latest\n    steps:\n      - run: echo x\n' >"$work/$name/.github/workflows/x.yml"
  U="$uses" yq -i '.jobs.local = {"uses": strenv(U)}' "$work/$name/.github/workflows/ci.yml"
  verdict "$want" "$name" bash "$private" "$work/$name" "$tag" "$sha"
}
self_repository_case actionlint-self-repository 0 '$/.github/workflows/x.yml'
self_repository_case actionlint-self-repository-ref 1 '$/x@ref'
install=$(yq '[.jobs.conformance.steps[] | select((.run // "") | test("jactionlint")) | (.run + " " + ((.env // {}) | to_entries | map(.value | tostring) | join(" ")))] | join("\n")' .github/workflows/conformance.yml)
[ -n "$install" ] || err "conformance.yml : aucune étape n'installe jactionlint"
grep -qF '2.7.1' <<<"$install" || err "conformance.yml : l'étape d'installation ne fixe pas jactionlint 2.7.1"
grep -qE '(^|[^0-9a-f])[0-9a-f]{64}([^0-9a-f]|$)' <<<"$install" || err "conformance.yml : l'étape d'installation de jactionlint ne vérifie aucune somme SHA-256"
if grep -q 'rhysd/actionlint' .github/workflows/conformance.yml; then err "conformance.yml : installe encore rhysd/actionlint"; fi

(
# L'archive fournit le commit. Les tags sont lus sur le dépôt public au moment de l'appel.
git() {
  if [ "$1" != ls-remote ]; then command git "$@"; return; fi
  [ "$3" = https://github.com/naqa92/ci-standards.git ] || return 1
  printf '%s\n' "$REMOTE_REFS"
}
export -f git
release_case() {
  local name=$1 want=$2 content=$3 refs=$4 msg=${5:-} rc=0 out
  mkdir -p "$work/release-$name"
  printf '%s\n' "$content" >"$work/release-$name/release.txt"
  out=$(REMOTE_REFS="$refs" bash "$release" "$work/release-$name/release.txt" "$tag" "$sha" 2>&1) || rc=$?
  [ "$rc" -eq "$want" ] || err "release $name : code $rc au lieu de $want ($out)"
  [ -z "$msg" ] || grep -qF -- "$msg" <<<"$out" || err "release $name : le refus ne dit pas '$msg' ($out)"
}
[ -f "$release" ] || err "$release absent"
ref="$sha	refs/tags/$tag"
other="aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa	refs/tags/$tag"
release_case nominal 0 "commit: $sha" "$ref"
release_case nominal-plusieurs-tags 0 "commit: $sha" "$ref
$ref.1"
release_case tag-annote 0 "commit: $sha" "$other
$ref^{}"
release_case tag-absent 1 "commit: $sha" "" "tag $tag"
release_case tag-autre-sha 1 "commit: $sha
refs: tag: $tag" "$other" "tag $tag"
release_case tag-proche 1 "commit: $sha" "${ref}0" "tag $tag"
release_case sha-different 1 "commit: ${sha//a/b}" "$ref" "$sha"
release_case non-expanse 1 'commit: $Format:%H$
refs: $Format:%D$' "$ref" "export-subst"
release_case commit-non-expanse 1 'commit: $Format:%H$' "$ref" "export-subst"
rc=0; bash "$release" "$work/absent.txt" "$tag" "$sha" >/dev/null 2>&1 || rc=$?
[ "$rc" -eq 1 ] || err "release : release.txt absent : code $rc au lieu de 1"
rc=0; bash "$release" "$work/release-nominal/release.txt" nope "$sha" >/dev/null 2>&1 || rc=$?
[ "$rc" -eq 2 ] || err "release : tag mal formé : code $rc au lieu de 2"
rc=0; bash "$release" >/dev/null 2>&1 || rc=$?
[ "$rc" -eq 2 ] || err "release : usage sans argument : code $rc au lieu de 2"

exit "$fail"
) || fail=1

ci_case image-origine '.jobs.update-gitops.with.image = "ghcr.io/naqa92/autre-repo"'
ci_case image-path '.jobs.update-gitops.with."image-path" = ".image.tag"'
ci_case appel-depot-voisin '.jobs.voisin = {"uses": "naqa92/ci-standards-fork/.github/workflows/version.yml@v1"}'
ci_case test-runner-github-fige '.jobs.test."runs-on" = "ubuntu-24.04"'
ci_case test-runner-macos '.jobs.test."runs-on" = "macos-26"' 0
ci_case deploiement-runner-github '.jobs.deploy = {"runs-on": "ubuntu-latest", "permissions": {"contents": "read"}, "steps": [{"run": "echo deploie"}]}' 0
ci_case job-local-nom-reserve '.jobs.build = {"runs-on": "ubuntu-latest", "steps": [{"run": "echo construit"}]}'
socket_ci() { echo ".jobs.socket-check = {\"uses\": \"naqa92/ci-standards/.github/workflows/socket-check.yml@$sha\", \"permissions\": $1} | .jobs.socket-check.uses line_comment = \"$tag\""; }
ci_case socket-check-permissions "$(socket_ci '{"checks": "read", "pull-requests": "read"}')" 0
ci_case socket-check-permission-en-trop "$(socket_ci '{"checks": "read", "pull-requests": "write"}')"
ci_case permission-hors-readme '.jobs.secrets-scan.permissions.packages = "write"'
# Le bloc de déploiement d'infra-modules est le seul bloc hors ci-standards dont l'appelant peut déclarer des permissions, dans la limite des deux siennes.
deploy_ci() {
  echo ".jobs.deploy = {\"uses\": \"$1\", \"permissions\": $2}"
}
infra_deploy=naqa92/infra-modules/.github/workflows/deploy-cloudflare.yml
ci_case infra-deploy "$(deploy_ci "$infra_deploy@$sha" '{"contents": "read"}')" 0
ci_case infra-deploy-staging "$(deploy_ci "$infra_deploy@$sha" '{"contents": "read", "statuses": "write"}')" 0
ci_case infra-deploy-permission-en-trop "$(deploy_ci "$infra_deploy@$sha" '{"contents": "write"}')"
ci_case infra-deploy-tag "$(deploy_ci "$infra_deploy@$tag" '{"contents": "read"}')"
ci_case infra-deploy-autre-compte "$(deploy_ci "example-org/infra-modules/.github/workflows/deploy-cloudflare.yml@$sha" '{"contents": "read"}')"
ci_case infra-autre-bloc "$(deploy_ci "naqa92/infra-modules/.github/workflows/deploy-container.yml@$sha" '{"contents": "read"}')"

# setup-task : étape `@<sha 40 hex> # vX.Y.Z` (>= v2.2.0) avec `with.version` X.Y.Z et `with.checksum` 64 hex ; sinon refusée (sans checksum l'action n'a rien à vérifier).
setup='{"uses": "go-task/setup-task@a00fbb05ce67b35648be3c78cbc9fd85354c757e", "with": {"version": "3.55.0", "checksum": "4b9c1e0f7a2d83c65e1f0a9b7d3c2e8f6a5b4c3d2e1f0a9b8c7d6e5f4a3b2c1d"}}'
add_setup=".jobs.test.steps += [$setup] | .jobs.test.steps[-1].uses line_comment = \"v2.2.0\""
ci_case setup-task-epinglee "$add_setup" 0
ci_case setup-task-tag "$add_setup | .jobs.test.steps[-1].uses = \"go-task/setup-task@v2\""
ci_case setup-task-version-ancienne "$add_setup | .jobs.test.steps[-1].uses line_comment = \"v2.1.0\""
ci_case setup-task-sans-checksum "$add_setup | del(.jobs.test.steps[-1].with.checksum)"
ci_case setup-task-checksum-court "$add_setup | .jobs.test.steps[-1].with.checksum = \"abc123\""
ci_case setup-task-sans-version "$add_setup | del(.jobs.test.steps[-1].with.version)"

# Le preset de fusion automatique s'ajoute après le preset commun, seul et dans cet ordre : ses règles doivent passer après.
renovate_case fusion-automatique '.extends += ["github>naqa92/ci-standards:automerge"]' --input 0
renovate_case fusion-automatique-avant '.extends = ["github>naqa92/ci-standards:automerge"] + .extends'
renovate_case fusion-automatique-seule '.extends = ["github>naqa92/ci-standards:automerge"]'
renovate_case preset-tiers '.extends += ["github>example-org/renovate-config"]'
renovate_case preset-en-trop '.extends += ["github>naqa92/ci-standards:automerge", ":automergeMajor"]'
renovate_case preset-recopie '.schedule = ["* 0-5 * * 1"]'
renovate_case regle-propre-perdue 'del(.packageRules[] | select(.groupName == "opentelemetry"))' --input
renovate_case regle-devbox-absente 'del(.packageRules[] | select((.matchManagers // []) == ["devbox"]))' --devbox
# Une règle désactivée pour un autre gestionnaire ne tient pas lieu de la règle Devbox.
renovate_case regle-devbox-autre-gestionnaire '(.packageRules[] | select((.matchManagers // []) == ["devbox"]) | .matchManagers) = ["npm"]' --devbox
# Une règle Devbox laissée active ne tient pas lieu de la règle désactivée.
renovate_case regle-devbox-active '(.packageRules[] | select((.matchManagers // []) == ["devbox"]) | .enabled) = true' --devbox
# Sans `devbox.json`, /setup-renovate n'écrit pas la règle Devbox : variante légitime (finding P3-R2).
renovate_case sans-devbox 'del(.packageRules[] | select((.matchManagers // []) == ["devbox"]))' --input 0

# Entrées absentes ou illisibles, appels mal formés, outils manquants : un code de retour propre à chaque cas, jamais 0.
app ci-absent
rm "$work/ci-absent/.github/workflows/ci.yml"
verdict 1 "ci-absent" bash "$private" "$work/ci-absent" "$tag" "$sha"
app ci-illisible
echo 'jobs: []' >"$work/ci-illisible/.github/workflows/ci.yml"
verdict 1 "ci-illisible" bash "$private" "$work/ci-illisible" "$tag" "$sha"
app renovate-absent
rm "$work/renovate-absent/renovate.json"
verdict 1 "renovate-absent" bash "$renovate" "$work/renovate-absent"
app renovate-pas-json
echo '{' >"$work/renovate-pas-json/renovate.json"
verdict 1 "renovate-pas-json" bash "$renovate" "$work/renovate-pas-json"
echo '{' >"$work/input-pas-json.json"
verdict 1 "input-pas-json" bash "$renovate" "$work/conforme" --input "$work/input-pas-json.json"
# Le preset se lit à côté du juge : une copie du juge sans `default.json` autour est refusée.
sans_preset="$work/sans-preset/.github/actions/conformance"
mkdir -p "$sans_preset"
cp "$(dirname "$renovate")/check-renovate-output.sh" "$(dirname "$renovate")/lib.sh" "$sans_preset/"
verdict 1 "preset-absent" bash "$sans_preset/check-renovate-output.sh" "$work/conforme"
# Délai de 3 jours : gate_case <attendu 0|1> <cas> <lockfile> <fichier de config> <contenu> ; la conforme plus un lockfile et sa config.
gate_case() {
  local want=$1 name=delai-$2 lock=$3 config=$4 content=$5
  app "$name"
  mkdir -p "$(dirname "$work/$name/$lock")" "$(dirname "$work/$name/$config")"
  touch "$work/$name/$lock"
  printf '%b' "$content" >"$work/$name/$config"
  verdict "$want" "$name" bash "$gate" "$work/$name"
}
verdict 0 "delai-sans-lockfile" bash "$gate" "$work/conforme"
gate_case 0 npm package-lock.json .npmrc 'fund=false\nmin-release-age=3\n'
gate_case 0 npm-sous-dossier web/package-lock.json web/.npmrc 'min-release-age = 3\n'
gate_case 1 npm-config-a-la-racine web/package-lock.json .npmrc 'min-release-age=3\n'
gate_case 1 npm-un-jour package-lock.json .npmrc 'min-release-age=1\n'
gate_case 1 npm-trente-jours package-lock.json .npmrc 'min-release-age=30\n'
gate_case 1 npm-commente package-lock.json .npmrc '#min-release-age=3\n'
gate_case 0 pnpm pnpm-lock.yaml pnpm-workspace.yaml 'minimumReleaseAge: 4320 # 3 jours\n'
gate_case 1 pnpm-sans-delai pnpm-lock.yaml pnpm-workspace.yaml 'packages: []\n'
gate_case 0 yarn yarn.lock .yarnrc.yml 'npmMinimalAgeGate: 3d\n'
gate_case 0 yarn-config-parente web/yarn.lock .yarnrc.yml 'npmMinimalAgeGate: 4320\n'
gate_case 1 yarn-sans-delai yarn.lock .yarnrc.yml 'nodeLinker: node-modules\n'
gate_case 0 bun bun.lock bunfig.toml '[install]\nminimumReleaseAge = 259200\n'
gate_case 1 bun-sans-delai bun.lock bunfig.toml '[install]\n'
gate_case 0 uv api/uv.lock api/pyproject.toml '[tool.uv]\nexclude-newer = "3 days"\n'
gate_case 1 uv-sans-delai api/uv.lock api/pyproject.toml '[tool.uv]\npackage = false\n'
gate_case 0 cargo-config-parente crates/a/Cargo.lock .cargo/config.toml '[registry]\nglobal-min-publish-age = "3 days"\n'
gate_case 1 cargo-sans-delai Cargo.lock .cargo/config.toml '[net]\nretry = 3\n'
gate_case 0 fixture-ignoree tests/fixtures/a/package-lock.json README.md 'x\n'
gate_case 0 node-modules-ignore web/node_modules/a/yarn.lock README.md 'x\n'
app delai-message
mkdir "$work/delai-message/web" && touch "$work/delai-message/web/package-lock.json"
out=$(bash "$gate" "$work/delai-message" 2>&1) || true
[ "$out" = "FAIL: web/package-lock.json : délai de 3 jours absent, attendu « min-release-age=3 » dans web/.npmrc" ] || err "delai-message : $out"
mkdir "$work/hors-git"
verdict 1 "delai-hors-git" env GIT_CEILING_DIRECTORIES="$work" bash "$gate" "$work/hors-git"
verdict 2 "delai-usage-sans-argument" bash "$gate"

# Outils Devbox déjà compilés : nix_case <attendu 0|1> <cas> <devbox.lock> <sortie attendue>, avec un curl double où seuls les chemins « absent »
# (404) et « panne » (503) manquent au cache.
mkdir "$work/bin-curl"
cat >"$work/bin-curl/curl" <<'SH'
#!/usr/bin/env bash
case "${*: -1}" in
  https://cache.nixos.org/absent.narinfo) printf 404 ;;
  https://cache.nixos.org/panne.narinfo) printf 503 ;;
  https://cache.nixos.org/present.narinfo) printf 200 ;;
  *) echo "appel inattendu : $*" >&2; exit 2 ;;
esac
SH
chmod +x "$work/bin-curl/curl"
nix_lock() { # <paquet> <hash de la sortie par défaut> [<hash d'une autre sortie>]
  jq -n --arg n "$1" --arg h "$2" --arg o "${3:-present}" '{lockfile_version: "1", packages: {($n): {systems: {
    "aarch64-darwin": {outputs: [{name: "out", path: "/nix/store/absent-x", default: true}]},
    "x86_64-linux": {outputs: [{name: "out", path: "/nix/store/\($h)-x", default: true}, {name: "doc", path: "/nix/store/\($o)-x-doc"}]}}}}}'
}
nix_case() {
  local want=$1 name=nix-$2 lock=$3 content=$4 expected=$5 rc=0 out
  app "$name"
  mkdir -p "$(dirname "$work/$name/$lock")"
  printf '%s\n' "$content" >"$work/$name/$lock"
  out=$(PATH="$work/bin-curl:$PATH" bash "$nix" "$work/$name" 2>&1) || rc=$?
  [ "$rc" -eq "$want" ] && [ "$out" = "$expected" ] || err "$name : code $rc au lieu de $want ($out)"
}
verdict 0 "nix-sans-lockfile" bash "$nix" "$work/conforme"
nix_case 0 en-cache devbox.lock "$(nix_lock jq@latest present)" ''
nix_case 0 sortie-non-installee devbox.lock "$(nix_lock jq@latest present absent)" ''
nix_case 0 flake-et-runx devbox.lock '{"packages": {"github:a/b#c": {"resolved": "github:a/b"}, "runx:a/b@v1": {"systems": {}}}}' ''
nix_case 0 fixture-ignoree tests/fixtures/a/devbox.lock "$(nix_lock terraform@1.17.3 absent)" ''
nix_case 1 compile devbox.lock "$(nix_lock terraform@1.17.3 absent)" \
  'FAIL: devbox.lock : terraform@1.17.3 n'"'"'est pas fourni compilé par cache.nixos.org, chaque CI sans cache le compilerait'
nix_case 1 compile-sous-dossier infra/devbox.lock "$(nix_lock terraform@1.17.3 absent)" \
  'FAIL: infra/devbox.lock : terraform@1.17.3 n'"'"'est pas fourni compilé par cache.nixos.org, chaque CI sans cache le compilerait'
nix_case 1 cache-en-panne devbox.lock "$(nix_lock jq@latest panne)" \
  'FAIL: devbox.lock : cache.nixos.org répond 503 pour jq@latest, contrôle impossible'
verdict 1 "nix-lock-illisible" bash -c 'echo "{" >"$1/devbox.lock"; bash "$2" "$1"' _ "$work/nix-en-cache" "$nix"
verdict 2 "nix-usage-sans-argument" bash "$nix"

# Minutes de CI : compute_case <attendu 0|1> <cas> <fichier> <workflow> <sortie attendue>, à côté du ci.yml conforme.
compute_case() {
  local want=$1 name=compute-$2 file=$3 content=$4 expected=$5 rc=0 out
  app "$name"
  printf '%s\n' "$content" >"$work/$name/.github/workflows/$file"
  out=$(bash "$compute" "$work/$name" 2>&1) || rc=$?
  [ "$rc" -eq "$want" ] && [ "$out" = "$expected" ] || err "$name : code $rc au lieu de $want ($out)"
}
no_cancel='lancé sur pull_request sans concurrency.cancel-in-progress, un nouveau commit laisserait tourner le run dépassé'
verdict 0 "compute-conforme" bash "$compute" "$work/conforme"
compute_case 0 cron-borne rappel.yml '{on: {schedule: [{cron: "0 7 1 * *"}]}, jobs: {rappel: {runs-on: ubuntu-latest, timeout-minutes: 5}}}' ''
compute_case 1 cron-sans-limite rappel.yaml '{on: {schedule: [{cron: "0 7 1 * *"}]}, jobs: {rappel: {runs-on: ubuntu-latest}}}' \
  'FAIL: rappel.yaml : job rappel sans timeout-minutes, GitHub le laisserait tourner 6 heures'
compute_case 0 pr-annulee infra.yml '{on: {pull_request: null}, concurrency: {group: a, cancel-in-progress: "${{ github.event_name == '"'pull_request'"' }}"}, jobs: {t: {uses: ./a.yml}}}' ''
compute_case 1 pr-en-table infra.yml '{on: {pull_request: null, push: null}, jobs: {t: {uses: ./a.yml}}}' "FAIL: infra.yml : $no_cancel"
compute_case 1 pr-en-liste infra.yml '{on: [push, pull_request], jobs: {t: {uses: ./a.yml}}}' "FAIL: infra.yml : $no_cancel"
compute_case 1 pr-en-chaine infra.yml '{on: pull_request, jobs: {t: {uses: ./a.yml}}}' "FAIL: infra.yml : $no_cancel"
compute_case 1 pr-sans-annulation infra.yml '{on: pull_request, concurrency: {group: a, cancel-in-progress: false}, jobs: {t: {uses: ./a.yml}}}' "FAIL: infra.yml : $no_cancel"
compute_case 1 pr-groupe-seul infra.yml '{on: pull_request, concurrency: a, jobs: {t: {uses: ./a.yml}}}' "FAIL: infra.yml : $no_cancel"
compute_case 0 pr-jobs-en-file preview.yml '{on: pull_request, jobs: {a: {uses: ./a.yml, concurrency: {group: a, cancel-in-progress: false, queue: max}}, b: {uses: ./b.yml, concurrency: {group: b, cancel-in-progress: true}}}}' ''
compute_case 1 pr-un-job-sans-file preview.yml '{on: pull_request, jobs: {a: {uses: ./a.yml, concurrency: {group: a, cancel-in-progress: false, queue: max}}, b: {uses: ./b.yml}}}' "FAIL: preview.yml : $no_cancel"
compute_case 1 pr-job-sans-annulation-ni-file preview.yml '{on: pull_request, jobs: {a: {uses: ./a.yml, concurrency: {group: a, cancel-in-progress: false}}}}' "FAIL: preview.yml : $no_cancel"
compute_case 1 pr-job-groupe-seul preview.yml '{on: pull_request, jobs: {a: {uses: ./a.yml, concurrency: a}}}' "FAIL: preview.yml : $no_cancel"
verdict 1 "compute-workflow-illisible" bash -c 'echo "{" >"$1/.github/workflows/x.yml"; bash "$2" "$1"' _ "$work/compute-cron-borne" "$compute"
verdict 2 "compute-usage-sans-argument" bash "$compute"

verdict 2 "usage-sans-argument" bash "$private"
verdict 2 "usage-option-inconnue" bash "$renovate" "$work/conforme" --inconnue
# bin_sans <outil> : PATH réduit aux commandes des juges, sans <outil>.
bin_sans() {
  local d="$work/bin-sans-$1" c
  mkdir -p "$d"
  for c in yq jq jactionlint git grep sed head tr dirname cat; do
    [ "$c" = "$1" ] || ln -s "$(command -v "$c")" "$d/$c"
  done
  echo "$d"
}
verdict 2 "actionlint-absent" env PATH="$(bin_sans jactionlint)" "$BASH" "$private" "$work/conforme" "$tag" "$sha"
verdict 2 "yq-absent" env PATH="$(bin_sans yq)" "$BASH" "$renovate" "$work/conforme"
verdict 2 "jq-absent" env PATH="$(bin_sans jq)" "$BASH" "$renovate" "$work/conforme"

exit "$fail"
