#!/usr/bin/env bash
# Le juge contrôle la source, la release et les règles propres à la base de la PR.
set -euo pipefail
source "$(dirname "${BASH_SOURCE[0]}")/lib.sh"

conforme="$PWD/tests/fixtures/conformance/conforme"
action="$PWD/.github/actions/conformance"
sha=1234567890abcdef1234567890abcdef12345678
export SOURCE=naqa92/ci-standards SOURCE_SHA=$sha
step=$(yq '.runs.steps[0].run' "$action/action.yml")
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT

# repo <nom> <propriétaire> : dépôt sur la branche `main` (la base) avec la conforme, `origin` chez <propriétaire>, base lisible en `origin/main`.
repo() {
  local d=$work/$1
  mkdir -p "$d"
  cp -r "$conforme/." "$d/"
  mv "$d/github" "$d/.github" # zizmor et actionlint ne lisent pas les workflows de test de ci-standards
  git -C "$d" init -q -b main
  git -C "$d" remote add origin "https://github.com/$2/ci-standards.git"
  git -C "$d" add -A
  git -C "$d" -c user.name=t -c user.email=t@example.com commit -q -m base
  git -C "$d" update-ref refs/remotes/origin/main main
}
# pr <nom> : branche `pr` ouverte sur la base, sans la règle propre OpenTelemetry de renovate.json.
pr() {
  local r=$work/$1/renovate.json
  git -C "$work/$1" checkout -q -b pr
  jq 'del(.packageRules[] | select(.groupName == "opentelemetry"))' "$r" >"$r.new" && mv "$r.new" "$r"
  git -C "$work/$1" -c user.name=t -c user.email=t@example.com commit -q -am pr
}
# action <nom> <base_ref> : l'étape de l'action, avec ses entrées et la variable `GITHUB_BASE_REF` du runner (vérification de la release coupée) ; sortie et code dans $out et $rc.
action() {
  rc=0
  out=$(env -u GITHUB_REPOSITORY APP="$work/$1" ACTION_PATH="$action" CHECK_RELEASE=false GITHUB_BASE_REF="$2" bash --noprofile --norc -eo pipefail -c "$step" 2>&1) || rc=$?
}
# action_release <nom> <release.txt> : l'étape avec la vérification de la release active, sur une copie de l'action dont `release.txt` est celui donné (expansé par l'archive du runner).
action_release() {
  local a=$work/action-$1/.github/actions/conformance
  rm -rf "$work/action-$1"
  mkdir -p "$a"
  cp -r "$action/." "$a/"
  cp default.json "$work/action-$1/"
  printf '%s\n' "$2" >"$a/release.txt"
  rc=0
  out=$(env -u GITHUB_REPOSITORY APP="$work/$1" ACTION_PATH="$a" CHECK_RELEASE=true GITHUB_BASE_REF=main bash --noprofile --norc -eo pipefail -c "$step" 2>&1) || rc=$?
}
expect() {
  [ "$rc" -eq "$1" ] || err "$2 : code $rc au lieu de $1 ($(head -c 300 <<<"$out" | tr '\n' ' '))"
}

repo pr-conforme naqa92
action pr-conforme main
expect 0 "PR dont renovate.json égale celui de sa base"

repo pr-regle-perdue naqa92
pr pr-regle-perdue
action pr-regle-perdue main
expect 1 "PR qui perd une règle propre de sa base"
grep -q "règle propre au repo perdue" <<<"$out" || err "PR qui perd une règle propre : le refus ne nomme pas la règle perdue ($(head -c 300 <<<"$out" | tr '\n' ' '))"

# App dans un sous-dossier : le renovate.json de la racine du dépôt porte une règle propre que l'app n'a pas à reprendre.
repo app-en-sous-dossier naqa92
mkdir "$work/app-en-sous-dossier/app"
cp -r "$work/app-en-sous-dossier/.github" "$work/app-en-sous-dossier/app/"
cp "$conforme/renovate.json" "$work/app-en-sous-dossier/app/renovate.json"
jq '.packageRules += [{"description": "règle de la racine", "matchPackageNames": ["racine"], "enabled": false}]' "$conforme/renovate.json" >"$work/app-en-sous-dossier/renovate.json"
git -C "$work/app-en-sous-dossier" add -A
git -C "$work/app-en-sous-dossier" -c user.name=t -c user.email=t@example.com commit -q -m "app en sous-dossier"
git -C "$work/app-en-sous-dossier" update-ref refs/remotes/origin/main main
action app-en-sous-dossier/app main
expect 0 "PR dont l'app est en sous-dossier, règle propre à la racine seulement"
pr app-en-sous-dossier/app
action app-en-sous-dossier/app main
expect 1 "PR qui perd une règle propre de l'app en sous-dossier"
grep -q "règle propre au repo perdue" <<<"$out" || err "app en sous-dossier : le refus ne nomme pas la règle perdue ($(head -c 300 <<<"$out" | tr '\n' ' '))"

action pr-regle-perdue ""
expect 0 "push (sans base) : aucune comparaison"

repo sans-delai naqa92
touch "$work/sans-delai/package-lock.json"
action sans-delai ""
expect 1 "lockfile sans le délai de 3 jours"
grep -q "package-lock.json : délai de 3 jours absent" <<<"$out" || err "lockfile sans délai : le refus ne le nomme pas ($(head -c 300 <<<"$out" | tr '\n' ' '))"

repo base-sans-renovate naqa92
git -C "$work/base-sans-renovate" rm -q renovate.json
git -C "$work/base-sans-renovate" -c user.name=t -c user.email=t@example.com commit -q -m "base sans renovate.json"
git -C "$work/base-sans-renovate" update-ref refs/remotes/origin/main main
git -C "$work/base-sans-renovate" checkout -q -b pr
cp "$conforme/renovate.json" "$work/base-sans-renovate/renovate.json"
git -C "$work/base-sans-renovate" add renovate.json
git -C "$work/base-sans-renovate" -c user.name=t -c user.email=t@example.com commit -q -m "ajoute renovate.json"
action base-sans-renovate main
expect 0 "PR qui ajoute renovate.json absent de sa base"

# Release : le tag du premier appel doit désigner le SHA épinglé dans le dépôt qui sert l'appelant (`release.txt` de l'archive de l'action).
repo release naqa92
git() {
  if [ "$1" = ls-remote ]; then
    printf '%s\trefs/tags/v1.0.0\n' "$REMOTE_COMMIT"
  else
    command git "$@"
  fi
}
export -f git
export REMOTE_COMMIT=$sha
action_release release "commit: $sha
refs: HEAD -> main"
expect 0 "release vérifiée même quand le tag manque dans l'archive"
action_release release "commit: $sha
refs: HEAD -> main, tag: v1.0.0"
expect 0 "release vérifiée : tag et commit de l'archive concordent"
export REMOTE_COMMIT=aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa
action_release release "commit: $sha
refs: HEAD -> main, tag: v1.0.0"
expect 1 "release vérifiée : le tag du commentaire ne désigne pas ce commit"
grep -q "tag v1.0.0" <<<"$out" || err "release vérifiée : le refus ne nomme pas le tag ($(head -c 300 <<<"$out" | tr '\n' ' '))"
action_release release 'commit: $Format:%H$
refs: $Format:%D$'
expect 1 "release vérifiée : release.txt non expansé"
action release ""
expect 0 "vérification de la release coupée : release.txt non expansé ignoré"

repo org example-org
sed -i 's|ghcr.io/naqa92/|ghcr.io/example-org/|' "$work/org/.github/workflows/ci.yml"
action org main
expect 0 "appel depuis une organisation"
SOURCE=example-org/ci-standards action org main
expect 1 "copie externe du juge"
SOURCE_SHA=aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa action_release release "commit: $sha
refs: tag: v1.0.0"
expect 1 "SHA exécuté différent du SHA annoncé"
sed -i 's|naqa92/ci-standards|example-org/ci-standards|g' "$work/org/.github/workflows/ci.yml"
action org main
expect 1 "appels chez un autre propriétaire"
exit "$fail"
