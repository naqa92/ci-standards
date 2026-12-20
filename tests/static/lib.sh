# Helper sourcé par les tests statiques : racine du repo, expressions yq des déclencheurs, comptage des échecs.
# Usage : source "$(dirname "${BASH_SOURCE[0]}")/lib.sh"   (puis `exit "$fail"` en fin de script)
cd "$(git rev-parse --show-toplevel)"

# lib.sh se source : lancé seul comme un test il échoue, ce qui prouve que scripts/static-tests.sh l'écarte de sa boucle.
(return 0 2>/dev/null) || { echo "FAIL: lib.sh est un helper à sourcer, pas un test" >&2; exit 1; }

# Déclencheurs d'un workflow, quelle que soit la forme de `on:` (scalaire, liste ou map).
triggers='[.on | (select(tag == "!!str"), (select(tag == "!!map") | keys | .[]), (select(tag == "!!seq") | .[]))]'
is_call="$triggers | contains([\"workflow_call\"])"
on_pr="$triggers | contains([\"pull_request\"])"

fail=0
err() { echo "FAIL: $*" >&2; fail=1; }

# Le self-test est un workflow par bloc : self-test-<bloc>.yml, chacun filtré par `paths` sur son bloc.
selftest_files=(.github/workflows/self-test-*.yml)

# selftest_merged <fichier> : écrit les jobs de tous les self-test réunis en un document `{jobs: …}` (noms de jobs uniques entre fichiers).
selftest_merged() { yq ea '. as $d ireduce ({}; . * {"jobs": $d.jobs})' "${selftest_files[@]}" >"$1"; }

# Expression d'un `if:` lue sur stdin, normalisée : `${{ }}` retirés, blancs réduits.
norm_if() { sed -E 's/^[[:space:]]*\$\{\{[[:space:]]*//; s/[[:space:]]*\}\}[[:space:]]*$//; s/[[:space:]]+/ /g; s/^ //; s/ $//'; }

# expect_if <fichier> <expression yq qui rend un `if:`> <expression exacte attendue> [<autre expression acceptée>] :
# une condition de garde se compare à son expression entière, jamais à la présence de ses mots.
expect_if() {
  local f=$1 q=$2 got want ok=0
  got=$(yq "$q // \"\"" "$f" | norm_if)
  shift 2
  for want in "$@"; do [ "$got" = "$want" ] && ok=1; done
  [ "$ok" = 1 ] || err "$f : condition '$got' au lieu de '$1' ($q)"
}

# Lit les étapes de l'action effectivement appelée, ou les étapes du workflow autonome.
workflow_action() {
  local workflow=$1 name=${2:-$(basename "$1" .yml)}
  ACTION_REF="\$/.github/actions/$name" yq -r '.jobs[].steps[] | select(.uses == strenv(ACTION_REF)) | .uses' "$workflow"
}

query_workflow_steps() {
  local workflow=$1 query=$2 action
  action=$(workflow_action "$workflow")
  if [ -n "$action" ]; then
    yq ".runs.steps[] | $query" "${action#\$/}/action.yml"
  else
    yq ".jobs[].steps[] | $query" "$workflow"
  fi
}

# Place en tête du PATH l'uv de la CI (version et SHA256 lus dans l'étape `Install uv` de lint-python.yml), téléchargé une fois dans
# .devbox/ci-uv : devbox s'arrête à une version d'uv plus ancienne, et le verdict local doit être celui du runner.
use_ci_uv() {
  local wf=.github/workflows/lint-python.yml dir=.devbox/ci-uv version sha tgz
  version=$(query_workflow_steps "$wf" 'select(.name == "Install uv") | .env.UV_VERSION')
  sha=$(query_workflow_steps "$wf" 'select(.name == "Install uv") | .env.UV_SHA256')
  if [ ! -x "$dir/$version/uv" ]; then
    mkdir -p "$dir/$version"
    tgz=$(mktemp)
    curl -fsSL -o "$tgz" "https://github.com/astral-sh/uv/releases/download/${version}/uv-x86_64-unknown-linux-gnu.tar.gz"
    echo "$sha  $tgz" | sha256sum -c - >/dev/null || { echo "FAIL: SHA256 d'uv $version différent de lint-python.yml" >&2; rm -f "$tgz"; return 1; }
    tar -xzf "$tgz" -C "$dir/$version" --strip-components=1
    rm -f "$tgz"
  fi
  PATH="$PWD/$dir/$version:$PATH"
  [ "$(uv --version | cut -d' ' -f2)" = "$version" ] || { echo "FAIL: uv $(uv --version) au lieu de $version" >&2; return 1; }
}

# Prépare le résultat de l'installation d'uv pour les rejeux qui commencent après cette étape.
prepare_uv_replay() {
  export RUNNER_TEMP="$1"
  ln -s "$(dirname "$(command -v uv)")" "$RUNNER_TEMP/uv-bin"
}

# Place en tête du PATH le Grype de la CI (version lue dans l'étape `Install Grype` de build-scan-push.yml), téléchargé une fois dans
# .devbox/ci-grype et vérifié par la somme du fichier de checksums de sa release : devbox n'épingle pas la version du runner.
use_ci_grype() {
  local wf=.github/workflows/build-scan-push.yml dir=.devbox/ci-grype version base tgz
  [ -f "$wf" ] || { echo "FAIL: $wf absent" >&2; return 1; }
  version=$(yq '.jobs[].steps[] | select(.name == "Install Grype") | .with."grype-version"' "$wf")
  case "$version" in v[0-9]*.[0-9]*.[0-9]*) ;; *) echo "FAIL: grype-version '$version' illisible dans $wf" >&2; return 1 ;; esac
  if [ ! -x "$dir/$version/grype" ]; then
    mkdir -p "$dir/$version"
    base="https://github.com/anchore/grype/releases/download/$version/grype_${version#v}"
    tgz=$(mktemp)
    curl -fsSL -o "$tgz" "${base}_linux_amd64.tar.gz"
    curl -fsSL "${base}_checksums.txt" | grep "linux_amd64.tar.gz" | sed "s#  .*#  $tgz#" | sha256sum -c - >/dev/null \
      || { echo "FAIL: SHA256 de Grype $version différent du fichier de checksums de sa release" >&2; rm -f "$tgz"; return 1; }
    tar -xzf "$tgz" -C "$dir/$version" grype
    rm -f "$tgz"
  fi
  PATH="$PWD/$dir/$version:$PATH"
  [ "$(grype version | awk '/^Version:/ {print "v" $2}')" = "$version" ] || { echo "FAIL: grype $(grype version | awk '/^Version:/ {print $2}') au lieu de $version" >&2; return 1; }
}
