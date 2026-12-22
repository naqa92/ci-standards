#!/usr/bin/env bash
# lint-dotnet : l'étape `audit`, rejouée sur les fixtures dans l'image du SDK de leur global.json (Docker), bloque sur un avis high ou critical,
# laisse passer low et moderate en les gardant au journal.
# À exécuter depuis la racine du repo : devbox run -- bash tests/lint-dotnet/audit-parity.sh
set -euo pipefail
source "$(dirname "${BASH_SOURCE[0]}")/../static/lib.sh"

action=.github/actions/lint-dotnet/action.yml
st=.github/workflows/self-test-lint-dotnet.yml
install=$(yq '.runs.steps[] | select(.name == "Install the locked dependencies") | .run' "$action")
audit=$(yq '.runs.steps[] | select(.id == "audit") | .run' "$action")
[ -n "$install" ] && [ -n "$audit" ] || { err "$action : étape d'installation ou d'audit absente"; exit "$fail"; }

work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
mkdir "$work/home"

# fixture -> verdict attendu du job (pass|fail)
declare -A expected=([clean]=pass [below-high]=pass [vuln]=fail)

for name in "${!expected[@]}"; do
  dir="tests/fixtures/lint-dotnet/$name"
  called=$(yq ".jobs[] | select(.uses == \"\$/.github/workflows/lint-dotnet.yml\") | .with.\"working-directory\"" "$st" | grep -cx "$dir" || true)
  [ "$called" -ge 1 ] || err "self-test n'appelle pas lint-dotnet.yml sur $dir"

  cp -r "$dir" "$work/$name"
  rm -rf "$work/$name/bin" "$work/$name/obj"
  image=mcr.microsoft.com/dotnet/sdk:$(jq -r .sdk.version "$dir/global.json")
  in_sdk() {
    docker run --rm --user "$(id -u):$(id -g)" -e HOME=/home/sdk -v "$work/home:/home/sdk" -v "$work/$name:/src" -w /src \
      "$image" bash -eo pipefail -c "$1"
  }
  in_sdk "$install" >"$work/$name.log" 2>&1 || { cat "$work/$name.log" >&2; err "$name : les dépendances verrouillées ne s'installent pas"; continue; }
  if in_sdk "$audit" >"$work/$name.log" 2>&1; then got=pass; else got=fail; fi
  [ "$got" = "${expected[$name]}" ] || { cat "$work/$name.log" >&2; err "$name : l'étape audit donne $got, attendu ${expected[$name]}"; }
done

# Un avis qui ne bloque pas reste lisible au journal.
for advisory in GHSA-59j7-ghrg-fj52 GHSA-g4vj-cjjj-v7hg; do
  grep -q "$advisory" "$work/below-high.log" || err "below-high : l'avis $advisory n'apparaît pas au journal"
done

exit "$fail"
