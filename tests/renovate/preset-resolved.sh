#!/usr/bin/env bash
# Configuration Renovate résolue du preset `default.json` : Renovate local (--platform=local, --dry-run=extract) étend le
# fichier servi en HTTP depuis 127.0.0.1 et affiche la configuration complète après résolution des presets.
set -euo pipefail
source "$(dirname "${BASH_SOURCE[0]}")/../static/lib.sh"

[ -f default.json ] || { err "default.json absent : le preset partagé n'existe pas"; exit "$fail"; }

work=$(mktemp -d)
server=
cleanup() { [ -z "$server" ] || kill "$server" 2>/dev/null || true; rm -rf "$work"; }
trap cleanup EXIT

mkdir "$work/serve" "$work/fixture"
cp default.json "$work/serve/default.json"
(cd "$work/serve" && exec python3 -u -m http.server 0 --bind 127.0.0.1 >"$work/server.log" 2>&1) &
server=$!
port=
for _ in $(seq 1 100); do
  port=$(sed -n 's/^Serving HTTP on 127.0.0.1 port \([0-9]*\) .*/\1/p' "$work/server.log")
  [ -n "$port" ] && break
  sleep 0.1
done
[ -n "$port" ] || { echo "FAIL: serveur HTTP du preset non démarré" >&2; cat "$work/server.log" >&2; exit 1; }

printf '{"extends": ["http://127.0.0.1:%s/default.json"]}\n' "$port" >"$work/global.json"
(
  cd "$work/fixture"
  git init -q .
  RENOVATE_CONFIG_FILE="$work/global.json" RENOVATE_PRINT_CONFIG=true LOG_LEVEL=debug LOG_FORMAT=json \
    renovate --platform=local --dry-run=extract >"$work/renovate.log" 2>&1
) || { echo "FAIL: renovate a échoué" >&2; tail -20 "$work/renovate.log" >&2; exit 1; }

jq -c 'select(.msg == "Full resolved config and hostRules including presets") | .config' "$work/renovate.log" >"$work/config.json"
[ -s "$work/config.json" ] || { echo "FAIL: configuration résolue absente de la sortie de renovate" >&2; exit 1; }

# check <message> <expression jq vraie> : l'expression est évaluée sur la configuration résolue.
check() { jq -e "$2" "$work/config.json" >/dev/null || err "$1"; }

check "le preset ne se résout pas sans erreur ni avertissement" '.errors == [] and .warnings == []'

# Patchs et mineurs groupés en une PR, ouverte la nuit du lundi seulement.
check "schedule, fuseau ou updateNotScheduled différents de '* 0-5 * * 1', Europe/Paris, false" \
  '.schedule == ["* 0-5 * * 1"] and .timezone == "Europe/Paris" and .updateNotScheduled == false'
check "aucune règle ne groupe tous les patchs et mineurs en une PR (group:allNonMajor)" \
  '[.packageRules[] | select(.groupName == "all non-major dependencies") | del(.description)]
   == [{"groupName": "all non-major dependencies", "groupSlug": "all-minor-patch", "matchPackageNames": ["*"], "matchUpdateTypes": ["minor", "patch"]}]'

# Délais : 3 jours pour un patch ou un digest, 7 jours pour un minor ou un majeur, aucun pour ci-standards ; aucune autre règle n'en fixe.
# Un digest (tag déplacé, produit par helpers:pinGitHubActionDigestsToSemver) passe par le même filtre d'âge (Renovate 44.126.1, lookup/digest.js).
check "les règles de délai ne sont pas exactement 3 jours (patch, digest), 7 jours (minor, major), aucun (ci-standards)" \
  '[.packageRules[] | select(has("minimumReleaseAge")) | del(.description, .schedule, .prBodyNotes)]
   == [{"matchUpdateTypes": ["patch", "digest"], "minimumReleaseAge": "3 days"},
       {"matchUpdateTypes": ["minor", "major"], "minimumReleaseAge": "7 days"},
       {"matchPackageNames": ["naqa92/ci-standards"], "groupName": "ci-standards", "minimumReleaseAge": null, "automerge": false}]'

# La règle ci-standards hérite du schedule global : un schedule propre ouvrirait une PR, donc une CI facturée, par release et par dépôt.
check "la règle ci-standards porte son propre schedule au lieu du créneau hebdomadaire du preset" \
  '[.packageRules[] | select(.groupName == "ci-standards") | has("schedule")] == [false]'

# Épinglage par SHA des actions (depType action) et des reusable workflows (depType workflow), commentaire de version semver.
check "les actions et reusable workflows ne sont pas épinglés par digest (pinDigests sur depType action et workflow)" \
  '[.packageRules[] | select(.pinDigests == true) | del(.description)] == [{"matchDepTypes": ["action", "workflow"], "pinDigests": true}]'
check "le commentaire de version des appels épinglés n'est pas lu en semver complet (extractVersion et versioning sur action et workflow)" \
  'any(.packageRules[]; .matchDepTypes == ["action", "workflow"] and has("extractVersion") and has("versioning"))'

# La règle « ci-standards » passe après les règles de groupe et de délai qu'elle doit écraser.
check "la règle ci-standards ne vient pas après la règle de groupe et les deux règles de délai" \
  '[.packageRules | to_entries[] | select(.value.groupName == "all non-major dependencies"
      or .value.minimumReleaseAge == "3 days" or .value.minimumReleaseAge == "7 days") | .key] as $before
   | (.packageRules | to_entries | map(select(.value.groupName == "ci-standards") | .key)) as $ci
   | ($ci | length) == 1 and ($before | length) == 3 and ($before | max) < $ci[0]'

# Branche d'une mise à jour mineure, lue sur un vrai lookup sans réseau : un registre custom servi depuis 127.0.0.1 donne
# 1.1.0 et 2.0.0 à chaque dépendance de deps.txt. ci-standards part dans sa propre branche, le reste dans le groupe des non-majeurs ;
# seules les majeures ne sont jamais rebasées.
mkdir "$work/branches"
printf '{"releases":[{"version":"1.0.0"},{"version":"1.1.0"},{"version":"2.0.0"}]}\n' >"$work/serve/registry.json"
jq -n --arg preset "http://127.0.0.1:$port/default.json" --arg registry "http://127.0.0.1:$port/registry.json" '{
  logLevelRemap: [{matchMessage: "generateBranchConfig", newLogLevel: "debug"}],
  extends: [$preset],
  customDatasources: {local: {defaultRegistryUrlTemplate: $registry, format: "json"}},
  customManagers: [{customType: "regex", managerFilePatterns: ["/^deps.txt$/"], datasourceTemplate: "custom.local",
                    versioningTemplate: "semver", matchStrings: ["(?<depName>\\S+) (?<currentValue>\\S+)"]}]
}' >"$work/branches.json"
(
  cd "$work/branches"
  git init -q .
  printf 'naqa92/ci-standards 1.0.0\nexample/other 1.0.0\n' >deps.txt
  git add deps.txt
  git -c user.email=t@example.test -c user.name=test commit -q -m deps
  RENOVATE_CONFIG_FILE="$work/branches.json" LOG_LEVEL=debug LOG_FORMAT=json renovate --platform=local --dry-run=lookup >"$work/branches.log" 2>&1
) || { echo "FAIL: renovate a échoué sur le lookup des branches" >&2; tail -20 "$work/branches.log" >&2; exit 1; }
jq -c 'select(.msg == "generateBranchConfig") | .config | {(.[0].branchName): (map(.rebaseWhen) | unique)}' "$work/branches.log" | jq -sS add >"$work/branches-out.json"
want='{
  "renovate/all-minor-patch": ["auto"],
  "renovate/ci-standards": ["auto"],
  "renovate/example-other-2.x": ["never"],
  "renovate/major-ci-standards": ["never"]
}'
diff <(jq -S . <<<"$want") "$work/branches-out.json" >&2 || err "branches ou rebase différents de ceux attendus (<)"

exit "$fail"
