#!/usr/bin/env bash
# Preset `automerge.json` étendu après `default.json` : configuration résolue et fusion automatique de chaque mise à jour,
# lues sur un lookup local (--platform=local, --dry-run=lookup) ; presets et registre servis depuis 127.0.0.1.
set -euo pipefail
source "$(dirname "${BASH_SOURCE[0]}")/../static/lib.sh"

[ -f automerge.json ] || { err "automerge.json absent : le preset de fusion n'existe pas"; exit "$fail"; }

work=$(mktemp -d)
server=
cleanup() { [ -z "$server" ] || kill "$server" 2>/dev/null || true; rm -rf "$work"; }
trap cleanup EXIT

mkdir "$work/serve" "$work/repo"
cp default.json automerge.json "$work/serve/"
printf '{"releases":[{"version":"1.0.0","digest":"%040d"},{"version":"1.0.1"},{"version":"2.0.0"}]}\n' 2 >"$work/serve/patch.json"
printf '{"releases":[{"version":"1.0.0"},{"version":"1.1.0"},{"version":"2.0.0"}]}\n' >"$work/serve/minor.json"
(cd "$work/serve" && exec python3 -u -m http.server 0 --bind 127.0.0.1 >"$work/server.log" 2>&1) &
server=$!
port=
for _ in $(seq 1 100); do
  port=$(sed -n 's/^Serving HTTP on 127.0.0.1 port \([0-9]*\) .*/\1/p' "$work/server.log")
  [ -n "$port" ] && break
  sleep 0.1
done
[ -n "$port" ] || { echo "FAIL: serveur HTTP des presets non démarré" >&2; cat "$work/server.log" >&2; exit 1; }

jq -n --arg url "http://127.0.0.1:$port" '
  def source($file; $name; $match): {customType: "regex", managerFilePatterns: [$file], datasourceTemplate: "custom.\($name)",
                                     versioningTemplate: "semver", matchStrings: [$match]};
  {
    logLevelRemap: [{matchMessage: "generateBranchConfig", newLogLevel: "debug"}],
    extends: ["\($url)/default.json", "\($url)/automerge.json"],
    customDatasources: {patch: {defaultRegistryUrlTemplate: "\($url)/patch.json", format: "json"},
                        minor: {defaultRegistryUrlTemplate: "\($url)/minor.json", format: "json"}},
    customManagers: [source("/^minor.txt$/"; "minor"; "(?<depName>\\S+) (?<currentValue>\\S+)"),
                     source("/^patch.txt$/"; "patch"; "(?<depName>\\S+) (?<currentValue>\\S+)"),
                     source("/^digest.txt$/"; "patch"; "(?<depName>\\S+) (?<currentValue>\\S+) (?<currentDigest>[0-9]{40})"),
                     source("/^devbox.json$/"; "minor"; "\"(?<depName>naqa92/ci-standards)@(?<currentValue>[^\"]+)\"")]
  }' >"$work/global.json"
(
  cd "$work/repo"
  git init -q .
  printf 'naqa92/ci-standards 1.0.0\nexample/minor 1.0.0\n' >minor.txt
  echo 'example/patch 1.0.0' >patch.txt
  printf 'example/digest 1.0.0 %040d\n' 1 >digest.txt
  echo '{"packages": ["naqa92/ci-standards@1.0.0"]}' >devbox.json
  git add .
  git -c user.email=t@example.test -c user.name=test commit -q -m deps
  RENOVATE_CONFIG_FILE="$work/global.json" RENOVATE_PRINT_CONFIG=true LOG_LEVEL=debug LOG_FORMAT=json \
    renovate --platform=local --dry-run=lookup >"$work/renovate.log" 2>&1
) || { echo "FAIL: renovate a échoué" >&2; tail -c 2000 "$work/renovate.log" >&2; exit 1; }

jq -c 'select(.msg == "Full resolved config and hostRules including presets") | .config' "$work/renovate.log" >"$work/config.json"
[ -s "$work/config.json" ] || { echo "FAIL: configuration résolue absente de la sortie de renovate" >&2; exit 1; }
check() { jq -e "$2" "$work/config.json" >/dev/null || err "$1"; }

check "les deux presets ne se résolvent pas sans erreur ni avertissement" '.errors == [] and .warnings == []'
check "GitHub fusionnerait à la place de Renovate, ou une PR sans CI verte serait fusionnée (platformAutomerge, automergeType, ignoreTests)" \
  '.platformAutomerge == false and .automergeType == "pr" and .ignoreTests == false'
check "une PR est rebasée hors conflit : chaque fusion relancerait la CI des autres" '.rebaseWhen == "conflicted"'
check "le créneau n'est plus celui du preset commun" '.schedule == ["* 0-5 * * 1"] and .updateNotScheduled == false'

# Renovate fusionne une branche quand toutes ses mises à jour portent automerge (workers/repository/updates/generate.js).
jq -c 'select(.msg == "generateBranchConfig") | .config | {(.[0].branchName): {types: (map(.updateType) | unique), automerge: all(.[]; .automerge == true), rebaseWhen: (map(.rebaseWhen) | unique)}}' \
  "$work/renovate.log" | jq -sS add >"$work/branches.json"
want='{
  "renovate/all-minor-patch": {"types": ["minor", "patch"], "automerge": true, "rebaseWhen": ["conflicted"]},
  "renovate/ci-standards": {"types": ["minor"], "automerge": true, "rebaseWhen": ["conflicted"]},
  "renovate/ci-standards-devbox": {"types": ["minor"], "automerge": false, "rebaseWhen": ["conflicted"]},
  "renovate/example-digest-digest": {"types": ["digest"], "automerge": true, "rebaseWhen": ["conflicted"]},
  "renovate/example-minor-2.x": {"types": ["major"], "automerge": false, "rebaseWhen": ["never"]},
  "renovate/example-patch-2.x": {"types": ["major"], "automerge": false, "rebaseWhen": ["never"]},
  "renovate/major-ci-standards": {"types": ["major"], "automerge": false, "rebaseWhen": ["never"]},
  "renovate/major-ci-standards-devbox": {"types": ["major"], "automerge": false, "rebaseWhen": ["never"]}
}'
diff <(jq -S . <<<"$want") "$work/branches.json" >&2 || err "branches, fusion automatique ou rebase différents de ceux attendus (<)"

exit "$fail"
