#!/usr/bin/env bash
# Live : le routeur de mutation nomme les scripts qui tuent chaque mutant.
# Usage : MUTATION_RUN=<nom> mutation-killers.sh run [base]  lance le run de mutation (routeur de MUTATION_SOURCE) puis vérifie ;
#         le run écrit .reports/mutation-<nom>.json et .reports/mutation-run-<nom>.log, propres à ce nom
#         mutation-killers.sh check <rapport> <log>  vérifie un rapport (<rapport>.rules.json à côté) et la sortie du run
# Vérifie : chaque mutant `killed` nomme un script déclaré dans .test-suite.json ; `redundant_candidates` est une
# liste et la sortie porte `REDUNDANT_CANDIDATES=<n>` ; la durée (`DURATION_S=` ajoutée au log) est sous 45 min.
set -euo pipefail
cd "$(git rev-parse --show-toplevel)"

check() {
  python3 -I - "$1" "$2" <<'PY'
import glob, json, re, sys
report, log = sys.argv[1], sys.argv[2]
cfg = json.load(open(".test-suite.json"))
pats = cfg.get("tests", [])
excluded = {p for q in pats if q.startswith("!") for p in glob.glob(q[1:])}
declared = {p for q in pats if not q.startswith("!") for p in glob.glob(q)} - excluded
fails = []
if not declared:
    fails.append("aucun script déclaré dans .test-suite.json")
raw = json.load(open(report + ".rules.json"))
killed = [m for m in raw if m["status"] == "killed"]
if not killed:
    fails.append("aucun mutant killed dans le rapport brut")
for m in killed:
    by = [b.removeprefix("./") for b in m.get("killed_by") or []]
    where = f'{m["file"]}:{m["line"]}'
    if not by:
        fails.append(f"mutant killed sans killed_by : {where}")
    for b in by:
        if b not in declared:
            fails.append(f"killed_by ne nomme pas un script déclaré ({b}) : {where}")
if not isinstance(json.load(open(report)).get("redundant_candidates"), list):
    fails.append("redundant_candidates n'est pas une liste")
text = open(log).read()
if not re.search(r"^REDUNDANT_CANDIDATES=[0-9]+", text, re.M):
    fails.append("REDUNDANT_CANDIDATES=<n> absent de la sortie du run")
d = re.search(r"^DURATION_S=([0-9]+)", text, re.M)
if not d:
    fails.append("DURATION_S= absent du log")
elif int(d.group(1)) >= 45 * 60:
    fails.append(f"durée {d.group(1)} s, au moins 45 min")
for f in fails[:20]:
    print("FAIL:", f)
if fails:
    print(f"FAIL: {len(fails)} écart(s)")
    sys.exit(1)
print(f"ok: {len(killed)} mutants killed, tous par un script déclaré ; durée {d.group(1)} s")
PY
}

case ${1:-} in
  run)
    [ -n "${MUTATION_RUN:-}" ] || { echo "MUTATION_RUN=<nom> requis : il nomme le log et le rapport du run dans .reports/" >&2; exit 2; }
    base=${2:-main}
    src=${MUTATION_SOURCE:?MUTATION_SOURCE : worktree du moteur de mutation}
    name=${MUTATION_RUN:-}
    mkdir -p .reports
    report=.reports/mutation-$name.json
    log=.reports/mutation-run-$name.log
    start=$SECONDS
    uvx --from "$src" "${MUTATION_COMMAND:?commande de mutation requise}" "$PWD" --base "$base" --out "$report" | tee "$log"
    echo "DURATION_S=$((SECONDS - start))" | tee -a "$log"
    check "$report" "$log" ;;
  check) check "${2:?rapport}" "${3:?log}" ;;
  *) echo "usage: MUTATION_RUN=<nom> mutation-killers.sh run [base] | check <rapport> <log>" >&2; exit 2 ;;
esac
