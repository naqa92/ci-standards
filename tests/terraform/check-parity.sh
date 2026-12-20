#!/usr/bin/env bash
# terraform-check : rejeu local du job tel que le workflow le déclare, avec le vrai terraform, le vrai uv et le vrai Checkov (installé par
# uv sync --locked depuis le pyproject et uv.lock de l'action), sur les fixtures tests/fixtures/terraform/*. Le scan est rejoué derrière un puits de connexions : aucun appel sortant.
# Écrit la durée mesurée d'installation et de scan de Checkov. Usage : bash tests/terraform/check-parity.sh [scénario]
# Scénarios : clean badformat invalid misconfig backend nolock network (tous par défaut).
set -euo pipefail
source "$(dirname "${BASH_SOURCE[0]}")/../static/lib.sh"

only=${1:-all}
name=terraform-check
workflow=.github/workflows/$name.yml
root=$PWD
for tool in terraform node yq uv jq; do command -v "$tool" >/dev/null || { echo "FAIL: $tool absent du PATH" >&2; exit 1; }; done
[ -f "$workflow" ] || { err "$workflow absent"; exit "$fail"; }

work=$(mktemp -d)
sink_pid=""
cleanup() { [ -z "$sink_pid" ] || kill "$sink_pid" 2>/dev/null || true; rm -rf "$work"; }
trap cleanup EXIT

# Le test ne lit rien hors du dépôt : HOME, caches uv et Terraform, plugins sont dans le dossier jetable.
export HOME=$work/home XDG_CACHE_HOME=$work/xdg UV_CACHE_DIR=$work/uv-cache TF_PLUGIN_CACHE_DIR=$work/plugins
export TF_IN_AUTOMATION=1 TF_INPUT=0
mkdir -p "$HOME" "$XDG_CACHE_HOME" "$TF_PLUGIN_CACHE_DIR"

# uv à la version et au sha256 que l'action épingle pour setup-uv : un uv local plus ancien ne connaît pas le Python 3.15 exigé par le pyproject de l'action.
action=.github/actions/terraform-check/action.yml
uv_version=$(yq '.runs.steps[] | select(.uses == "astral-sh/setup-uv*") | .env.UV_VERSION' "$action")
uv_sha=$(yq '.runs.steps[] | select(.uses == "astral-sh/setup-uv*") | .env.UV_SHA256' "$action")
mkdir -p "$work/uv-bin"
curl -fsSL -o "$work/uv.tar.gz" "https://github.com/astral-sh/uv/releases/download/$uv_version/uv-x86_64-unknown-linux-gnu.tar.gz"
echo "$uv_sha  $work/uv.tar.gz" | sha256sum -c - >/dev/null || { err "uv $uv_version : sha256 différent de celui de l'action"; exit "$fail"; }
tar -xzf "$work/uv.tar.gz" --strip-components=1 -C "$work/uv-bin"
export PATH=$work/uv-bin:$PATH

# Noms d'étapes lus par le self-test (verdict par l'API Actions) : contrat du reusable.
FMT='Terraform fmt' INIT='Terraform init' VALIDATE='Terraform validate' SCAN='Checkov scan'

# replay <scénario> <dossier de la fixture> <inputs JSON> [racine du rejeu] : le job dans une copie du dépôt réduite à la fixture, rangée sous
# tests/fixtures/terraform/<son nom> ; JSON du rejeu dans $work/<scénario>.json.
replay() {
  local scenario=$1 source=$2 inputs=$3 base=${4:-$root} workspace=$work/$1
  mkdir -p "$workspace/tests/fixtures/terraform"
  cp -R "$source" "$workspace/tests/fixtures/terraform/$(basename "$source")"
  local rc=0
  node "$root/tests/checks/replay.mjs" "$base" "$workspace" "$work" "$name" "$inputs" >"$work/$scenario.json" 2>"$work/$scenario.log" || rc=$?
  [ "$rc" = 0 ] || { err "$scenario : le rejeu s'interrompt (code $rc) : $(tail -3 "$work/$scenario.log" | tr '\n' ' ')"; echo '{}' >"$work/$scenario.json"; }
}
inputs() { jq -cn --arg dir "tests/fixtures/terraform/$1" --argjson block "${2:-false}" '{"working-directory": $dir, "fail-on-findings": $block}'; }
# expect <scénario> <condition jq> <message> : la condition porte sur {result, outputs, steps}.
expect() { jq -e "$2" "$work/$1.json" >/dev/null || err "$1 : $3 ($(jq -c '{result, outputs, steps: [.steps[]? | {name, outcome}]}' "$work/$1.json"); $(tail -2 "$work/$1.log" | tr '\n' ' '))"; }
step_is() { echo ".steps | any(.[]; .name == \"$1\" and .outcome == \"$2\")"; }
wanted() { [ "$only" = all ] || [ "$only" = "$1" ]; }

if wanted clean; then
  # Premier rejeu : caches vides, c'est la durée d'une installation et d'un scan à froid.
  replay clean tests/fixtures/terraform/clean "$(inputs clean)"
  expect clean '.result == "success" and .outputs.findings == "false"' "fixture propre : job vert et findings=false attendus"
  for step in "$FMT" "$INIT" "$VALIDATE" "$SCAN"; do expect clean "$(step_is "$step" success)" "étape '$step' non exécutée avec succès"; done
  install_ms=$(jq '[.steps[] | select((.run // "") | test("uv sync")) | .ms] | add // 0' "$work/clean.json")
  scan_ms=$(jq --arg n "$SCAN" '[.steps[] | select(.name == $n) | .ms] | add // 0' "$work/clean.json")
  echo "MESURE Checkov sur la fixture clean, caches uv vides : installation $(awk -v ms="$install_ms" 'BEGIN { printf "%.1f", ms / 1000 }') s, scan $(awk -v ms="$scan_ms" 'BEGIN { printf "%.1f", ms / 1000 }') s"
  [ "$install_ms" -gt 0 ] || err "clean : aucune étape d'installation (uv sync) rejouée"

  replay clean-blocking tests/fixtures/terraform/clean "$(inputs clean true)"
  expect clean-blocking '.result == "success" and .outputs.findings == "false"' "fail-on-findings=true : une fixture sans trouvaille reste verte"
fi

if wanted badformat; then
  # La racine est propre : seul le sous-module modules/x est mal formaté, donc seul `fmt -check -recursive` refuse la fixture.
  replay badformat tests/fixtures/terraform/badformat "$(inputs badformat)"
  expect badformat '.result == "failure"' "fixture mal formatée : le job doit échouer, quel que soit fail-on-findings"
  expect badformat "$(step_is "$FMT" failure)" "seul 'fmt -check -recursive' doit refuser le sous-module mal formaté d'une racine propre"
fi

if wanted invalid; then
  replay invalid tests/fixtures/terraform/invalid "$(inputs invalid)"
  expect invalid '.result == "failure"' "fixture invalide : le job doit échouer"
  expect invalid "$(step_is "$FMT" success)" "la fixture invalide est bien formatée : fmt doit passer"
  expect invalid "$(step_is "$VALIDATE" failure)" "seul 'validate' doit refuser la fixture invalide"
fi

if wanted misconfig; then
  replay misconfig tests/fixtures/terraform/misconfig "$(inputs misconfig)"
  expect misconfig '.result == "success" and .outputs.findings == "true"' "scan informatif par défaut : job vert, findings=true"
  expect misconfig "$(step_is "$VALIDATE" success)" "la fixture misconfig est valide : validate doit passer"
  expect misconfig "$(step_is "$INIT" success)" "misconfig porte son .terraform.lock.hcl : init -lockfile=readonly doit passer"
  replay misconfig-blocking tests/fixtures/terraform/misconfig "$(inputs misconfig true)"
  expect misconfig-blocking '.result == "failure" and .outputs.findings == "true"' "fail-on-findings=true : le job doit échouer sur une trouvaille"
  expect misconfig-blocking "$(step_is "$VALIDATE" success)" "le blocage vient du scan, pas de validate"
fi

if wanted backend; then
  # Un backend distant déclaré par l'appelant ne doit jamais être lu : init -backend=false.
  mkdir -p "$work/src/backend"
  cp tests/fixtures/terraform/clean/main.tf "$work/src/backend/"
  printf 'terraform {\n  backend "s3" {\n    bucket = "fixture-absent"\n    key    = "state"\n    region = "eu-west-3"\n  }\n}\n' >"$work/src/backend/backend.tf"
  replay backend "$work/src/backend" "$(inputs backend)"
  expect backend '.result == "success"' "backend s3 déclaré : init doit l'ignorer (-backend=false), sans réseau ni identifiants"
fi

if wanted nolock; then
  # Sans .terraform.lock.hcl, un provider déclaré n'est jamais résolu en silence : init -lockfile=readonly échoue (le lock de l'appelant fait foi).
  mkdir -p "$work/src/nolock"
  cp tests/fixtures/terraform/misconfig/main.tf "$work/src/nolock/"
  replay nolock "$work/src/nolock" "$(inputs nolock)"
  expect nolock '.result == "failure"' "provider déclaré sans .terraform.lock.hcl : le job doit échouer"
  expect nolock "$(step_is "$FMT" success)" "la fixture nolock est bien formatée : fmt doit passer"
  expect nolock "$(step_is "$INIT" failure)" "seul 'init -lockfile=readonly' doit refuser un provider sans lock"
fi

if wanted network; then
  # Puits de connexions : tout appel sortant du scan passe par HTTP(S)_PROXY et laisse une ligne ; uv hors ligne (UV_OFFLINE) lit son cache,
  # rempli par le rejeu `clean`. Le téléchargement de Terraform (releases.hashicorp.com) est écarté du rejeu : le vrai terraform vient du PATH. Témoin : le même scan sans CKV_SKIP_PACKAGE_UPDATE_CHECK (renommée) appelle PyPI, preuve que le puits voit les appels.
  cat >"$work/sink.mjs" <<'JS'
import { createServer } from "node:net";
import { appendFileSync, writeFileSync } from "node:fs";
const [log, portFile] = process.argv.slice(2);
writeFileSync(log, "");
const server = createServer((socket) => socket.once("data", (data) => {
  appendFileSync(log, data.toString().split("\n")[0] + "\n");
  socket.destroy();
}));
server.listen(0, "127.0.0.1", () => writeFileSync(portFile, String(server.address().port)));
JS
  node "$work/sink.mjs" "$work/hits.log" "$work/port" &
  sink_pid=$!
  for _ in $(seq 50); do [ -s "$work/port" ] && break; sleep 0.1; done
  [ -s "$work/port" ] || { err "network : le puits de connexions ne démarre pas"; exit "$fail"; }
  proxy=http://127.0.0.1:$(cat "$work/port")
  offline() { # <scénario> <racine du rejeu>
    : >"$work/hits.log"
    export UV_OFFLINE=1 HTTP_PROXY=$proxy HTTPS_PROXY=$proxy ALL_PROXY=$proxy http_proxy=$proxy https_proxy=$proxy XDG_CACHE_HOME=$work/xdg-$1 \
      REPLAY_SKIP_RUN='releases\.hashicorp\.com'
    replay "$1" tests/fixtures/terraform/clean "$(inputs clean)" "$2"
    unset UV_OFFLINE HTTP_PROXY HTTPS_PROXY ALL_PROXY http_proxy https_proxy REPLAY_SKIP_RUN
    export XDG_CACHE_HOME=$work/xdg
  }
  if [ ! -d "$UV_CACHE_DIR" ] || [ -z "$(ls -A "$UV_CACHE_DIR")" ]; then replay warmup tests/fixtures/terraform/clean "$(inputs clean)"; fi

  offline network "$root"
  expect network '.result == "success"' "scan hors ligne : le job doit réussir avec le cache d'uv seul"
  hits=$(wc -l <"$work/hits.log")
  [ "$hits" = 0 ] || err "network : $hits connexion(s) sortante(s) pendant l'installation et le scan : $(sort -u "$work/hits.log" | tr '\n' ' ')"

  mkdir -p "$work/control-root"
  cp -R .github "$work/control-root/"
  grep -rl CKV_SKIP_PACKAGE_UPDATE_CHECK "$work/control-root/.github" | xargs -r sed -i 's/CKV_SKIP_PACKAGE_UPDATE_CHECK/CKV_SKIP_DISABLED_BY_THE_TEST/g'
  offline network-control "$work/control-root"
  grep -q 'pypi.org' "$work/hits.log" || err "network-control : sans CKV_SKIP_PACKAGE_UPDATE_CHECK, Checkov n'appelle pas PyPI (puits sans effet, ou variable lue ailleurs)"
fi

exit "$fail"
