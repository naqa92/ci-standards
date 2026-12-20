# Helper sourcé par les vérificateurs de sortie des skills : échecs comptés, propriétaire attendu, release attendue.
# Usage : source "$(dirname "${BASH_SOURCE[0]}")/lib.sh"   (puis `exit "$fail"` en fin de script)
fail=0
err() { echo "FAIL: $*" >&2; fail=1; }
usage() { echo "usage: $1" >&2; exit 2; }

# Un tag de release est vX.Y.Z, son SHA fait 40 hexadécimaux.
check_release_args() {
  [[ "$1" =~ ^v[0-9]+\.[0-9]+\.[0-9]+$ ]] || usage "tag de release attendu : vX.Y.Z (reçu '$1')"
  [[ "$2" =~ ^[0-9a-f]{40}$ ]] || usage "SHA de release attendu : 40 hexadécimaux (reçu '$2')"
}

command -v yq >/dev/null && command -v jq >/dev/null || { echo "yq et jq requis : devbox run -- bash $0" >&2; exit 2; }
