#!/usr/bin/env bash
# lint-dotnet : setup-dotnet épinglée par SHA et SDK du global.json de l'appelant, dépendances restaurées sur le lockfile, audit en erreur.
# La garde est rejouée : sans SDK X.Y.Z, sans cible unique ou sans packages.lock.json, le job échoue avec un message.
set -euo pipefail
source "$(dirname "${BASH_SOURCE[0]}")/lib.sh"

action=.github/actions/lint-dotnet/action.yml
[ -f "$action" ] || { err "$action absent"; exit "$fail"; }
step() { yq ".runs.steps[] | select($1) | $2" "$action"; }

[[ "$(step '.name == "Setup .NET"' .uses)" =~ ^actions/setup-dotnet@[0-9a-f]{40}$ ]] || err "$action : Setup .NET n'est pas actions/setup-dotnet épinglée par SHA"
[ "$(step '.name == "Setup .NET"' '.with."global-json-file"')" = "\${{ inputs.working-directory }}/global.json" ] || err "$action : le SDK ne vient pas du global.json de l'appelant"
[ "$(step '.name == "Setup .NET"' '.with."dotnet-version"')" = null ] || err "$action : dotnet-version écraserait le global.json"
grep -qE '^dotnet restore --locked-mode ' <<<"$(step '.name == "Install the locked dependencies"' .run)" || err "$action : les dépendances ne sont pas restaurées sur le lockfile"
grep -qE '^dotnet format --verify-no-changes --no-restore$' <<<"$(step '.id == "format"' .run)" || err "$action : l'étape format doit vérifier sans réécrire ni restaurer"
audit=$(step '.id == "audit"' .run)
grep -qF -- '--locked-mode' <<<"$audit" || err "$action : l'audit doit lire le lockfile"
grep -qF -- "-warnaserror:NU1901;NU1902;NU1903;NU1904" <<<"$audit" || err "$action : l'audit doit mettre en erreur toutes les sévérités NuGetAudit"

guard=$(step '.name == "Check the .NET project files"' .run)
[ -n "$guard" ] && [ "$guard" != null ] || { err "$action : garde introuvable"; exit "$fail"; }
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
# replay <dossier> : rejoue la garde dans le dossier, rend son code et garde sa sortie dans $work/out.
replay() { local rc=0; (cd "$1" && bash -eo pipefail -c "$guard") >"$work/out" 2>&1 || rc=$?; return "$rc"; }

cp -r tests/fixtures/lint-dotnet/clean "$work/ok"
replay "$work/ok" || err "garde : refuse la fixture clean : $(cat "$work/out")"

cp -r "$work/ok" "$work/noglobal" && rm "$work/noglobal/global.json"
if replay "$work/noglobal"; then err "garde : passe sans global.json"; fi
grep -qF "::error::global.json doit fixer le SDK" "$work/out" || err "garde sans global.json : message absent ($(cat "$work/out"))"

cp -r "$work/ok" "$work/band" && echo '{"sdk": {"version": "11.0.1xx"}}' >"$work/band/global.json"
if replay "$work/band"; then err "garde : passe avec un SDK qui n'est pas X.Y.Z"; fi

cp -r "$work/ok" "$work/two" && echo '<Solution />' >"$work/two/Fixture.slnx"
if replay "$work/two"; then err "garde : passe avec deux cibles"; fi
grep -qF "exactement un .sln, .slnx ou .csproj (2 trouvés)" "$work/out" || err "garde à deux cibles : message absent ($(cat "$work/out"))"

mkdir -p "$work/nolock/src/Lib" && cp "$work/ok/global.json" "$work/nolock/" && cp "$work/ok/Fixture.csproj" "$work/nolock/src/Lib/" && echo '<Solution />' >"$work/nolock/All.slnx"
if replay "$work/nolock"; then err "garde : passe sans packages.lock.json"; fi
grep -qF "::error::packages.lock.json absent à côté de : ./src/Lib/Fixture.csproj" "$work/out" || err "garde sans lockfile : message absent ($(cat "$work/out"))"

exit "$fail"
