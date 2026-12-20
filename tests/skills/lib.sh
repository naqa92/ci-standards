# Délégateur : le helper des juges vit dans l'action composite conformance, seule source de sa logique.
source "$(dirname "${BASH_SOURCE[0]}")/../../.github/actions/conformance/lib.sh"

owner_name() {
  case "$1" in
    account) echo example-user ;;
    org) echo example-org ;;
    *) return 1 ;;
  esac
}
