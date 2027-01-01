#!/usr/bin/env bash
# Échoue sans scan Socket réussi sur le commit de tête, ou s'il reste une alerte qu'aucun collaborateur n'a acquittée
# (`@SocketSecurity ignore <paquet>` ou `ignore-all`). Entrées : REPO, PR, SHA, GH_TOKEN.
set -euo pipefail

wait_s=${SOCKET_WAIT_S:-180}
poll_s=${SOCKET_POLL_S:-10}
check='Socket Security: Pull Request Alerts'

scan_state() {
  gh api "repos/$REPO/commits/$SHA/check-runs?per_page=100" --paginate --slurp |
    jq -r --arg name "$check" '
      [.[].check_runs[] | select(.app.slug == "socket-security" and .name == $name)]
      | max_by(.id)
      | if . == null then "absent" elif .status != "completed" then "en cours" else .conclusion end'
}

deadline=$((SECONDS + wait_s))
state=$(scan_state)
while [ "$state" = absent ] || [ "$state" = 'en cours' ]; do
  if [ "$SECONDS" -ge "$deadline" ]; then
    echo "::error::Scan Socket $state après $wait_s s"
    exit 1
  fi
  sleep "$poll_s"
  state=$(scan_state)
done
if [ "$state" != success ]; then
  echo "::error::Scan Socket terminé en « $state »"
  exit 1
fi

# Une alerte « Warn » laisse le scan en succès : elle ne se voit que dans un commentaire du bot autre que la vue d'ensemble.
comments=$(gh api "repos/$REPO/issues/$PR/comments?per_page=100" --paginate --slurp | jq 'add')
alerts=$(jq -r '.[] | select(.user.login == "socket-security[bot]")
  | select(.body | startswith("**Review the following changes in direct dependencies.**") | not) | .body' <<<"$comments")
if [ -z "$alerts" ]; then
  echo "Scan Socket réussi, aucune alerte"
  exit 0
fi

acks=$(jq -r '.[] | select(.user.type == "User")
  | select(.author_association | IN("OWNER", "MEMBER", "COLLABORATOR")) | .body' <<<"$comments" |
  tr -d '\r' | grep -oE '^@SocketSecurity ignore(-all|[[:space:]]+[^[:space:]]+)' | sed -E 's/[[:space:]]+/ /' || true)
if grep -qx '@SocketSecurity ignore-all' <<<"$acks"; then
  echo "Alertes Socket acquittées"
  exit 0
fi

packages=$(grep -oE '→ <code>[^<]+</code>' <<<"$alerts" | sed -E 's/^→ <code>//; s#</code>$##' | sort -u || true)
if [ -z "$packages" ]; then
  echo "::error::Alerte Socket sans paquet lisible : la lire sur la PR"
  exit 1
fi
open=0
while IFS= read -r package; do
  grep -qxF "@SocketSecurity ignore $package" <<<"$acks" && continue
  echo "::error::Alerte Socket non acquittée : $package"
  open=1
done <<<"$packages"
exit "$open"
