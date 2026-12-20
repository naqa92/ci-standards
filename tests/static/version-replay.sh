#!/usr/bin/env bash
# version.yml : le checkout lit la ref de l'input `ref`, à défaut le SHA de l'appelant ; le calcul de version est rejoué par tests/version/compute.sh.
# À exécuter depuis la racine du repo : devbox run -- bash tests/static/version-replay.sh
set -euo pipefail
source "$(dirname "${BASH_SOURCE[0]}")/lib.sh"

wf=.github/workflows/version.yml
expect_if "$wf" '[.jobs[].steps[] | select(.uses // "" | test("actions/checkout")) | .with.ref // ""] | .[0]' "inputs.ref || github.sha"
bash tests/version/compute.sh || err "tests/version/compute.sh échoue"

exit "$fail"
