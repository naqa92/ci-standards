#!/usr/bin/env bash
# lint-go : actions épinglées par SHA, golangci-lint à la version du `.tool-versions` de l'appelant, govulncheck épinglé, lint et format dans l'étape de constat.
# La garde de version est rejouée : sans go.mod, ou sans ligne `golangci-lint X.Y.Z` dans .tool-versions, le job échoue avec un message.
set -euo pipefail
source "$(dirname "${BASH_SOURCE[0]}")/lib.sh"

action=.github/actions/lint-go/action.yml
[ -f "$action" ] || { err "$action absent"; exit "$fail"; }
step() { yq ".runs.steps[] | select($1) | $2" "$action"; }

[[ "$(step '.name == "Setup Go"' .uses)" =~ ^actions/setup-go@[0-9a-f]{40}$ ]] || err "$action : Setup Go n'est pas actions/setup-go épinglée par SHA"
[ "$(step '.name == "Setup Go"' '.with."go-version-file"')" = '${{ inputs.working-directory }}/go.mod' ] || err "$action : Setup Go ne lit pas la version de Go dans le go.mod de l'appelant"
[[ "$(step '.name == "Install golangci-lint"' .uses)" =~ ^golangci/golangci-lint-action@[0-9a-f]{40}$ ]] || err "$action : Install golangci-lint n'est pas golangci/golangci-lint-action épinglée par SHA"
[ "$(step '.name == "Install golangci-lint"' '.with."install-only"')" = true ] || err "$action : Install golangci-lint doit seulement installer (install-only: true)"
[ "$(step '.name == "Install golangci-lint"' '.with."version-file"')" = .tool-versions ] || err "$action : la version de golangci-lint ne vient pas du .tool-versions de l'appelant"
[ "$(step '.name == "Install golangci-lint"' '.with.version // ""')" = "" ] || err "$action : une version figée de golangci-lint masquerait celle de l'appelant"
[[ "$(step '.name == "Install govulncheck and dependencies"' .env.GOVULNCHECK_VERSION)" =~ ^v[0-9]+\.[0-9]+\.[0-9]+$ ]] || err "$action : govulncheck sans version vX.Y.Z"
golangci=$(step '.id == "golangci"' .run)
grep -qE '^golangci-lint run ' <<<"$golangci" || err "$action : l'étape golangci ne lance pas golangci-lint run"
grep -qE '^golangci-lint fmt --diff ' <<<"$golangci" || err "$action : l'étape golangci ne vérifie pas le format (golangci-lint fmt --diff)"
grep -qF 'govulncheck-bin/govulncheck' <<<"$(step '.id == "vuln"' .run)" || err "$action : l'étape vuln ne lance pas le govulncheck installé"

guard=$(step '.name == "Check the golangci-lint version file"' .run)
[ -n "$guard" ] && [ "$guard" != null ] || { err "$action : garde de version introuvable"; exit "$fail"; }
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
# replay <dossier> : rejoue la garde dans le dossier, rend son code et garde sa sortie dans $work/out.
replay() { local rc=0; (cd "$1" && bash -eo pipefail -c "$guard") >"$work/out" 2>&1 || rc=$?; return "$rc"; }

cp -r tests/fixtures/lint-go/clean "$work/ok"
replay "$work/ok" || err "garde : refuse la fixture clean : $(cat "$work/out")"

cp -r "$work/ok" "$work/nofile" && rm "$work/nofile/.tool-versions"
if replay "$work/nofile"; then err "garde : passe sans .tool-versions"; fi
grep -qF "::error::.tool-versions doit fixer la version de golangci-lint" "$work/out" || err "garde sans .tool-versions : message absent ($(cat "$work/out"))"

cp -r "$work/ok" "$work/otherline" && printf 'golang 1.27.3\n' >"$work/otherline/.tool-versions"
if replay "$work/otherline"; then err "garde : passe avec un .tool-versions sans golangci-lint"; fi

cp -r "$work/ok" "$work/vprefix" && printf 'golang 1.27.3\ngolangci-lint v2.16.0\n' >"$work/vprefix/.tool-versions"
replay "$work/vprefix" || err "garde : refuse 'golangci-lint v2.16.0' parmi d'autres outils : $(cat "$work/out")"

cp -r "$work/ok" "$work/nomod" && rm "$work/nomod/go.mod"
if replay "$work/nomod"; then err "garde : passe sans go.mod"; fi
grep -qF "::error::go.mod absent" "$work/out" || err "garde sans go.mod : message absent ($(cat "$work/out"))"

exit "$fail"
