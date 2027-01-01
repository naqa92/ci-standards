#!/usr/bin/env bash
# Le preset commun fournit les délais et le groupe réservé à la CI.
set -euo pipefail
source "$(dirname "${BASH_SOURCE[0]}")/lib.sh"

u="check-renovate-output.sh <repo> [--input <renovate.json d'origine>]"
[ "$#" -ge 1 ] || usage "$u"
repo=$1
shift
input=
while [ "$#" -gt 0 ]; do
  case "$1" in
    --input) input=${2:-}; [ -f "$input" ] || usage "$u"; shift 2 ;;
    *) usage "$u" ;;
  esac
done
f="$repo/renovate.json"
[ -f "$f" ] || { echo "FAIL: $f absent" >&2; exit 1; }
jq -e . "$f" >/dev/null 2>&1 || { echo "FAIL: $f n'est pas du JSON valide" >&2; exit 1; }
preset="$(cd "$(dirname "${BASH_SOURCE[0]}")/../../.." && pwd)/default.json"
[ -f "$preset" ] || { echo "FAIL: default.json absent" >&2; exit 1; }
want="github>naqa92/ci-standards"
jq -e --arg w "$want" '.extends == [$w] or .extends == [$w, "\($w):automerge"]' "$f" >/dev/null \
  || err "extends : $(jq -c '.extends' "$f") au lieu de [\"$want\"], suivi au plus de \"$want:automerge\""
for k in timezone schedule updateNotScheduled; do
  jq -e --arg k "$k" 'has($k) | not' "$f" >/dev/null || err "clé '$k' recopiée : elle vient du preset"
done
jq -e '[(.packageRules // [])[] | select(has("minimumReleaseAge") or ((.groupName // "") == "ci-standards"))] | length == 0' "$f" >/dev/null \
  || err "règle de délai ou de groupe ci-standards recopiée : elle vient du preset"
# Une règle locale s’applique après le preset.
bad=$(jq -r '(.packageRules // [])[]
  | select(has("groupName") or has("automerge") or has("minimumReleaseAge"))
  | select((.matchManagers // [] | index("github-actions")) != null or (.matchDatasources // [] | index("github-tags")) != null
      or ((.matchManagers // []) + (.matchDatasources // []) + (.matchPackageNames // []) + (.matchPackagePatterns // [])
          + (.matchFileNames // []) + (.matchDepTypes // []) + (.matchCategories // []) | length == 0))
  | select((.matchPackageNames // []) as $n | $n | index("!naqa92/ci-standards") == null)
  | .description // (.groupName // "sans description")' "$f")
[ -z "$bad" ] || err "règle du repo sur github-actions sans exclure ci-standards : ${bad//$'\n'/ ; }"
[ ! -f "$repo/devbox.json" ] || jq -e '[(.packageRules // [])[] | select((.matchManagers // []) == ["devbox"] and .enabled == false)] | length > 0' "$f" >/dev/null \
  || err "règle Devbox désactivée absente"
if [ -n "$input" ]; then
  own_rules=$(jq -c '(.packageRules // [])[] | select(has("matchPackageNames") and (has("minimumReleaseAge") | not))' "$input") \
    || { echo "FAIL: $input illisible par jq" >&2; exit 1; }
  while IFS= read -r rule; do
    [ -n "$rule" ] || continue
    jq -e --argjson r "$rule" '[(.packageRules // [])[] | select(. == $r)] | length > 0' "$f" >/dev/null \
      || err "règle propre au repo perdue : $(jq -r '.description // "sans description"' <<<"$rule" | cut -c1-60)"
  done <<<"$own_rules"
fi

exit "$fail"
