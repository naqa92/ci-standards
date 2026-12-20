#!/usr/bin/env bash
# Sortie de `/generate-cicd` : tests lancés par `task test` (job `test` de ci.yml, tâche `test` du Taskfile, tests statiques atteints, tâches d'origine
# gardées, installation de `task` selon devbox) ; `--no-tests` : l'entrée n'a aucun test, ni job `test` ni tâche `test` ne sont inventés.
# À exécuter : devbox run -- bash tests/skills/check-task-conformance.sh <repo> [--no-tests] [--input <Taskfile.yml d'origine>]
set -euo pipefail
source "$(dirname "${BASH_SOURCE[0]}")/lib.sh"

u="check-task-conformance.sh <repo> [--no-tests] [--input <Taskfile.yml d'origine>]"
[ "$#" -ge 1 ] || usage "$u"
repo=$1
shift
no_tests=0 input=
while [ "$#" -gt 0 ]; do
  case "$1" in
    --no-tests) no_tests=1; shift ;;
    --input) input=${2:-}; [ -f "$input" ] || usage "$u"; shift 2 ;;
    *) usage "$u" ;;
  esac
done
f="$repo/.github/workflows/ci.yml"
[ -f "$f" ] || { echo "FAIL: $f absent" >&2; exit 1; }
die() { echo "FAIL: $*" >&2; exit 1; }
yq_true() { local r; r=$(yq "$1" "$2") || die "yq a échoué : $1"; [ "$r" = true ]; }
yq_true '.jobs | tag == "!!map"' "$f" 2>/dev/null || die "$f n'est pas un workflow YAML lisible"

tf=
for n in Taskfile.yml Taskfile.yaml; do [ -f "$repo/$n" ] && tf="$repo/$n" && break; done

# Tâches d'origine : chacune reste telle quelle dans le Taskfile écrit (la tâche `test` ajoutée ne réécrit pas les autres).
if [ -n "$input" ]; then
  if [ -z "$tf" ]; then err "Taskfile.yml absent : les tâches d'origine sont perdues"
  else
    while IFS= read -r t; do
      [ -n "$t" ] || continue
      [ "$(T=$t yq -o=json -I=0 '.tasks[strenv(T)]' "$input")" = "$(T=$t yq -o=json -I=0 '.tasks[strenv(T)]' "$tf")" ] || err "$(basename "$tf") : la tâche d'origine '$t' est perdue ou modifiée"
    done < <(yq -r '(.tasks // {}) | keys | .[]' "$input")
  fi
fi

if [ "$no_tests" = 1 ]; then
  yq_true '.jobs | has("test") | not' "$f" || err "sans tests : un job 'test' est inventé"
  [ -z "$tf" ] || ! yq_true '(.tasks // {}) | has("test")' "$tf" || err "sans tests : une tâche 'test' est inventée"
  exit "$fail"
fi

# Tests : un job `test` dont une étape lance `task test`, directement ou par devbox, `task test` ou `task test:<sous-tâche>` ; la commande de test brute n'apparaît dans aucune étape.
yq_true '.jobs | has("test")' "$f" || err "tests : aucun job 'test'"
runs=$(yq -r '[.jobs[] | select(tag == "!!map") | (.steps // [])[] | .run | select(. != null)] | .[]' "$f") || die "yq a échoué : lecture des étapes de $f"
yq_true '[.jobs.test.steps // [] | .[] | .run // "" | select(test("(^|[[:space:];&|(]|-- )task test(:[[:alnum:]_:-]+)?([[:space:]]|$)"))] | length > 0' "$f" \
  || err "tests : aucune étape du job 'test' ne lance 'task test'"
grep -Eq '(^|[^[:alnum:]_-])(pytest|manage\.py test)([^[:alnum:]_-]|$)' <<<"$runs" && err "tests : la commande de test brute reste dans une étape (pytest, manage.py test) : elle passe par 'task test'"

# Convention Taskfile : une tâche `test`, qui atteint les tests statiques du repo (directement ou par une tâche appelée).
if [ -z "$tf" ]; then err "Taskfile.yml absent"
elif ! yq_true '(.tasks // {}) | has("test")' "$tf"; then err "$(basename "$tf") : aucune tâche 'test'"
elif [ -f "$repo/scripts/static-tests.sh" ] || [ -n "$(find "$repo/tests/static" -maxdepth 1 -name '*.sh' 2>/dev/null)" ]; then
  seen=" " todo=test reached=
  while [ -n "$todo" ]; do
    set -- $todo; cur=$1; shift; todo="$*"
    case "$seen" in *" $cur "*) continue ;; esac
    seen="$seen$cur "
    while IFS= read -r line; do
      case "$line" in
        task:*) todo="$todo ${line#task:}" ;;
        *) reached="$reached
${line#cmd:}" ;;
      esac
    done < <(T=$cur yq -r '(.tasks[strenv(T)].cmds // [])[] | (select(tag == "!!str") | "cmd:" + .)' "$tf"; T=$cur yq -r '(.tasks[strenv(T)].cmds // [])[] | select(tag == "!!map") | (.task // "") | select(. != "") | "task:" + .' "$tf"; T=$cur yq -r '(.tasks[strenv(T)].cmds // [])[] | select(tag == "!!map") | (.cmd // "") | select(. != "") | "cmd:" + .' "$tf"; T=$cur yq -r '(.tasks[strenv(T)]) as $t | ($t.cmds // [])[] | select(tag == "!!map") | select(.for == "sources") | ($t.sources // [])[] | "cmd:" + .' "$tf")
  done
  grep -Eq 'static-tests\.sh|tests/static' <<<"$reached" || err "$(basename "$tf") : 'task test' n'atteint pas les tests statiques du repo"
fi

# Étape `go-task/setup-task` (quel que soit le job) : `@<sha 40 hex> # vX.Y.Z` avec X.Y.Z >= 2.2.0 (première version qui lit `checksum`), `with.version` en X.Y.Z, `with.checksum` en 64 hex.
setup=$(yq -r '.jobs[] | select(tag == "!!map") | (.steps // [])[] | select((.uses // "") | test("^go-task/setup-task(@|$)")) | ["x" + .uses, "x" + (.uses | line_comment), "x" + (.with.version // ""), "x" + (.with.checksum // "")] | @tsv' "$f") || die "yq a échoué : lecture des étapes setup-task de $f"
while IFS=$'\t' read -r uses comment ver sum; do
  [ -n "$uses" ] || continue
  uses=${uses#x} comment=${comment#x} ver=${ver#x} sum=${sum#x}
  [[ "$uses" =~ ^go-task/setup-task@[0-9a-f]{40}$ ]] || err "setup-task : '$uses' n'est pas épinglé sur un SHA de 40 hex"
  if [[ "$comment" =~ ^v([0-9]+)\.([0-9]+)\.([0-9]+)$ ]]; then
    { [ "${BASH_REMATCH[1]}" -gt 2 ] || { [ "${BASH_REMATCH[1]}" -eq 2 ] && [ "${BASH_REMATCH[2]}" -ge 2 ]; }; } || err "setup-task : $comment antérieure à v2.2.0, sans entrée checksum"
  else err "setup-task : commentaire de version '${comment:-absent}' au lieu de '# vX.Y.Z'"; fi
  [[ "$ver" =~ ^[0-9]+\.[0-9]+\.[0-9]+$ ]] || err "setup-task : with.version '${ver:-absent}' au lieu de X.Y.Z"
  [[ "$sum" =~ ^[0-9a-f]{64}$ ]] || err "setup-task : with.checksum '${sum:-absent}' n'a pas 64 hex"
done <<<"$setup"

# Installation de `task` : avec un devbox.json, `go-task` y figure et les appels passent par `devbox run -- task test`, sans `go-task/setup-task`.
if [ -f "$repo/devbox.json" ]; then
  yq_true '(.packages // []) | map(select(test("^go-task(@|$)"))) | length > 0' "$repo/devbox.json" || err "devbox.json : 'go-task' absent de packages"
  yq_true '[.jobs.test.steps // [] | .[] | .run // "" | select(test("devbox run -- task test(:[[:alnum:]_:-]+)?([[:space:]]|$)"))] | length > 0' "$f" \
    || err "tests : devbox.json présent, l'étape de test n'est pas 'devbox run -- task test'"
  yq_true '[.jobs.test.steps // [] | .[] | .uses // "" | select(test("^go-task/setup-task@"))] | length == 0' "$f" \
    || err "tests : devbox.json présent, 'go-task/setup-task' installe task à la place de devbox"
fi

exit "$fail"
