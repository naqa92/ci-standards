#!/usr/bin/env bash
# Le hook commit-msg retire tout marqueur de saut de CI du message, l'annonce sur stderr et n'échoue jamais.
# À exécuter depuis la racine du repo : devbox run -- bash tests/static/commit-msg-hook.sh
set -euo pipefail
source "$(dirname "${BASH_SOURCE[0]}")/lib.sh"

hook=.githooks/commit-msg
[ -f "$hook" ] || { err "$hook absent"; exit "$fail"; }
hook=$PWD/$hook
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT

# Marqueurs de la doc GitHub « Skipping workflow runs » ; le hook les retire sans tenir compte de la casse (la doc n'en dit rien).
marker_re='\[(skip ci|ci skip|no ci|skip actions|actions skip)\]|skip-checks: *true'

# norm : espaces répétés réduits, fin de ligne et lignes vides finales retirées — la mise en forme du reste du texte après retrait n'est pas contractuelle.
norm() { sed -E 's/ +/ /g; s/^ //; s/ +$//' | awk '{l[NR]=$0} END{n=NR; while(n>0 && l[n]=="") n--; for(i=1;i<=n;i++) print l[i]}'; }

# run_hook <message> : écrit le message tel quel, lance le hook ; laisse le résultat dans $tmp/msg, stderr dans $tmp/err, code dans $rc.
run_hook() {
  printf '%s' "$1" >"$tmp/msg"
  rc=0
  bash "$hook" "$tmp/msg" 2>"$tmp/err" || rc=$?
}

# strips <nom> <message> <attendu après norm> : le hook réussit, retire le marqueur, annonce sur stderr.
strips() {
  local name=$1 want=$3 got
  run_hook "$2"
  [ "$rc" = 0 ] || err "$name : le hook a refusé le commit (code $rc)"
  if grep -qiE "$marker_re" "$tmp/msg"; then err "$name : marqueur encore présent : $(cat "$tmp/msg")"; fi
  got=$(norm <"$tmp/msg")
  [ "$got" = "$want" ] || err "$name : message '$got' au lieu de '$want'"
  [ -s "$tmp/err" ] || err "$name : retrait non annoncé sur stderr"
}

strips "titre [skip ci]" $'fix: corrige x [skip ci]\n' 'fix: corrige x'
strips "titre [ci skip]" $'fix: corrige x [ci skip]\n' 'fix: corrige x'
strips "titre [no ci]" $'fix: corrige x [no ci]\n' 'fix: corrige x'
strips "titre [skip actions]" $'fix: corrige x [skip actions]\n' 'fix: corrige x'
strips "titre [actions skip]" $'fix: corrige x [actions skip]\n' 'fix: corrige x'
strips "titre en tête" $'[skip ci] fix: corrige x\n' 'fix: corrige x'
strips "casse variée" $'fix: corrige x [Skip CI]\n' 'fix: corrige x'
strips "corps" $'fix: corrige x\n\nExplication. [ci skip]\nSuite.\n' $'fix: corrige x\n\nExplication.\nSuite.'
strips "marqueur au milieu d'une ligne du corps" $'fix: corrige x\n\nUn [no ci] au milieu.\n' $'fix: corrige x\n\nUn au milieu.'
strips "deux marqueurs" $'fix: corrige x [skip ci]\n\nCorps [ci skip]\n' $'fix: corrige x\n\nCorps'
strips "trailer skip-checks: true" $'fix: corrige x\n\nCorps.\n\n\nskip-checks: true\n' $'fix: corrige x\n\nCorps.'
strips "trailer skip-checks:true" $'fix: corrige x\n\nCorps.\n\n\nskip-checks:true\n' $'fix: corrige x\n\nCorps.'
strips "trailer Skip-Checks: TRUE" $'fix: corrige x\n\nCorps.\n\n\nSkip-Checks: TRUE\n' $'fix: corrige x\n\nCorps.'
# GitHub compte tout « commit message contains » : un marqueur cité entre backticks ou dans un bloc de code saute aussi la CI.
strips "marqueur cité entre backticks" $'docs: explique le saut\n\nLe marqueur `[skip ci]` désactive les workflows.\n' $'docs: explique le saut\n\nLe marqueur `` désactive les workflows.'
strips "marqueur cité dans un bloc de code" $'docs: explique le saut\n\n```\necho "[ci skip]"\n```\n' $'docs: explique le saut\n\n```\necho ""\n```'
# Message vide après retrait : le hook ne refuse pas, c'est git qui rejette un message vide.
run_hook $'[skip ci]\n'
[ "$rc" = 0 ] || err "message réduit au marqueur : le hook a échoué (code $rc)"
[ -z "$(norm <"$tmp/msg")" ] || err "message réduit au marqueur : reste '$(cat "$tmp/msg")'"
[ -s "$tmp/err" ] || err "message réduit au marqueur : retrait non annoncé"

# Un message sans marqueur reste identique à l'octet, sans bruit sur stderr (commentaires, absence de retour final, mots proches compris).
for msg in $'feat: ajoute x\n\nCorps sur deux lignes\navec un skip et un ci séparés, [skip] et [ci], skip-checks: false.\n# commentaire git\n' 'fix: sans retour final' $'chore: [skip ci\n'; do
  run_hook "$msg"
  [ "$rc" = 0 ] || err "message sans marqueur : code $rc"
  cmp -s <(printf '%s' "$msg") "$tmp/msg" || err "message sans marqueur modifié : '$(cat "$tmp/msg")'"
  [ ! -s "$tmp/err" ] || err "message sans marqueur : stderr non vide : $(cat "$tmp/err")"
done

# Chemin réel : git commit avec le hook installé laisse un commit sans marqueur, et le commit réussit.
repo=$tmp/repo
git init -q "$repo"
mkdir "$tmp/hooks"
cp "$hook" "$tmp/hooks/commit-msg"
chmod +x "$tmp/hooks/commit-msg"
(
  unset $(git rev-parse --local-env-vars)
  export GIT_CONFIG_GLOBAL=/dev/null GIT_CONFIG_SYSTEM=/dev/null
  cd "$repo"
  git config core.hooksPath "$tmp/hooks"
  git -c user.name=t -c user.email=t@example.com commit -q --allow-empty -m "fix: corrige x [skip ci]" -m "Corps." -m "skip-checks: true" 2>"$tmp/commit-err" ||
    { echo "FAIL: git commit refusé : $(cat "$tmp/commit-err")" >&2; exit 1; }
  body=$(git log -1 --format=%B)
  if grep -qiE "$marker_re" <<<"$body"; then echo "FAIL: le commit réel porte encore un marqueur : $body" >&2; exit 1; fi
  [[ $body == "fix: corrige x"* ]] || { echo "FAIL: titre du commit réel perdu : $body" >&2; exit 1; }
) || err "commit réel avec le hook"

exit "$fail"
