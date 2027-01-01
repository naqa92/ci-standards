#!/usr/bin/env bash
# socket-check : scan réussi sans alerte ouverte exigé ; le reste échoue. `gh` est remplacé par les réponses de l'API du cas.
# À exécuter depuis la racine du repo : devbox run -- bash tests/static/socket-check-cases.sh
set -euo pipefail
source "$(dirname "${BASH_SOURCE[0]}")/lib.sh"

wf=.github/workflows/socket-check.yml
expect_if "$wf" '.jobs."socket-check".if' "github.event.pull_request.user.login == 'renovate[bot]'"

work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
mkdir "$work/bin"
cat >"$work/bin/gh" <<'GH'
#!/usr/bin/env bash
case "$2" in
  repos/o/r/commits/abc/check-runs*) cat "$CASE/checks.json" ;;
  repos/o/r/issues/7/comments*) cat "$CASE/comments.json" ;;
  *) echo "gh : appel inattendu $*" >&2; exit 64 ;;
esac
GH
chmod +x "$work/bin/gh"

run() { # <id> <status> <conclusion> [<app>]
  printf '{"id":%s,"name":"Socket Security: Pull Request Alerts","app":{"slug":"%s"},"status":"%s","conclusion":%s}' "$1" "${4:-socket-security}" "$2" "$3"
}
comment() { # <login> <type> <association> <corps>
  jq -nc --arg l "$1" --arg t "$2" --arg a "$3" --arg b "$4" '{user: {login: $l, type: $t}, author_association: $a, body: $b}'
}
# expect <cas> <code> <texte attendu> <check-runs> <commentaires>
expect() {
  local out code=0
  echo "[{\"check_runs\":[$4]}]" >"$work/checks.json"
  echo "[[$5]]" >"$work/comments.json"
  out=$(PATH="$work/bin:$PATH" CASE=$work REPO=o/r PR=7 SHA=abc SOCKET_WAIT_S=1 SOCKET_POLL_S=0.2 \
    bash .github/actions/socket-check/socket-check.sh 2>&1) || code=$?
  [ "$code" = "$2" ] || err "$1 : code $code au lieu de $2 ($out)"
  grep -qF -- "$3" <<<"$out" || err "$1 : « $3 » absent de : $out"
}

ok=$(run 1 completed '"success"')
overview=$(comment 'socket-security[bot]' Bot NONE '**Review the following changes in direct dependencies.** Learn more')
alert=$(comment 'socket-security[bot]' Bot NONE '> **Review the following alerts detected in dependencies.**
<p><a href="x">package.json</a> → <code>npm/es5-ext@0.10.64</code></p>
<code>@SocketSecurity ignore npm/es5-ext@0.10.64</code> <code>@SocketSecurity ignore-all</code>')
two=$(comment 'socket-security[bot]' Bot NONE '<a>a</a> → <code>npm/a@1.0.0</code> <a>b</a> → <code>npm/b@2.0.0</code>')
unreadable=$(comment 'socket-security[bot]' Bot NONE 'Nouveau format d’alerte')

expect "scan réussi, vue d'ensemble seule" 0 "aucune alerte" "$ok" "$overview"
expect "scan réussi, aucun commentaire" 0 "aucune alerte" "$ok" ""
expect "scan absent" 1 "Scan Socket absent" "" ""
expect "check du même nom posé par une autre App" 1 "Scan Socket absent" "$(run 1 completed '"success"' github-actions)" ""
expect "scan jamais terminé" 1 "Scan Socket en cours" "$(run 1 in_progress null)" ""
expect "scan incomplet" 1 "« neutral »" "$(run 1 completed '"neutral"')" ""
expect "scan en échec" 1 "« failure »" "$(run 1 completed '"failure"')" ""
expect "dernier scan en échec après un succès" 1 "« failure »" "$ok,$(run 2 completed '"failure"')" ""
expect "alerte Warn, scan vert" 1 "non acquittée : npm/es5-ext@0.10.64" "$ok" "$overview,$alert"
expect "alerte sans paquet lisible" 1 "sans paquet lisible" "$ok" "$unreadable"
expect "alerte acquittée par le propriétaire" 0 "" "$ok" "$alert,$(comment naqa92 User OWNER '@SocketSecurity ignore npm/es5-ext@0.10.64')"
expect "toutes acquittées" 0 "acquittées" "$ok" "$two,$(comment naqa92 User OWNER '@SocketSecurity ignore-all')"
expect "une alerte acquittée sur deux" 1 "non acquittée : npm/b@2.0.0" "$ok" "$two,$(comment naqa92 User OWNER '@SocketSecurity ignore npm/a@1.0.0')"
expect "acquittement d'un inconnu" 1 "non acquittée" "$ok" "$alert,$(comment passant User NONE '@SocketSecurity ignore-all')"
expect "acquittement d'un bot" 1 "non acquittée" "$ok" "$alert,$(comment 'renovate[bot]' Bot CONTRIBUTOR '@SocketSecurity ignore-all')"
expect "acquittement d'une autre version" 1 "non acquittée" "$ok" "$alert,$(comment naqa92 User OWNER '@SocketSecurity ignore npm/es5-ext@0.10.6')"

exit "$fail"
