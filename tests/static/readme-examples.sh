#!/usr/bin/env bash
# Les exemples d'appel du README sont exécutés : chaque bloc ```yaml qui appelle un reusable workflow de
# naqa92/ci-standards est un workflow complet qui passe actionlint, et ses `with:`/`secrets:` correspondent
# aux déclarations du reusable workflow appelé. Chaque reusable workflow a au moins un exemple.
# À exécuter depuis la racine du repo : devbox run -- bash tests/static/readme-examples.sh
set -euo pipefail
source "$(dirname "${BASH_SOURCE[0]}")/lib.sh"


[ -f README.md ] || { echo "FAIL: README.md absent" >&2; exit 1; }

work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
git init -q "$work"
mkdir -p "$work/.github/workflows"

# Extraction : un fichier par bloc ```yaml contenant un appel de reusable workflow central.
target=${1:-}
awk -v target="$target" -v dir="$work/.github/workflows" '
  /^```ya?ml[[:space:]]*$/ { inblock = 1; buf = ""; next }
  /^```[[:space:]]*$/ && inblock {
    inblock = 0
    if (buf ~ /naqa92\/ci-standards\/\.github\/workflows\// &&
        (target == "" || index(buf, "/.github/workflows/" target ".yml@"))) {
      n++; f = sprintf("%s/example-%02d.yml", dir, n); printf "%s", buf > f; close(f)
    }
    next
  }
  inblock { buf = buf $0 "\n" }
' README.md

shopt -s nullglob
examples=("$work"/.github/workflows/example-*.yml)
if [ "${#examples[@]}" = 0 ]; then
  if [ -n "$target" ]; then err "README : aucun exemple d'appel pour $target"; exit "$fail"; fi
  err "aucun exemple d'appel dans README.md"
fi

if [ "${#examples[@]}" -gt 0 ]; then
  (cd "$work" && jactionlint --profile correctness) || err "un exemple du README échoue jactionlint --profile correctness"
fi

covered=""
matrix_example=false
for ex in "${examples[@]}"; do
  while IFS= read -r uses; do
    [ -n "$uses" ] || continue
    name=$(echo "$uses" | sed -E 's#^.*/\.github/workflows/([^@]+)\.yml@.*$#\1#')
    [ -z "$target" ] || [ "$target" = "$name" ] || continue
    callee=".github/workflows/$name.yml"
    if [ ! -f "$callee" ]; then err "$(basename "$ex") appelle $name : reusable workflow inexistant"; continue; fi
    covered="$covered $name "
    jobs=$(yq ".jobs | to_entries | .[] | select(.value.uses == \"$uses\") | .key" "$ex")
    job=${jobs%%$'\n'*}

    for key in $(yq ".jobs.\"$job\".with | keys | .[]" "$ex" 2>/dev/null); do
      [ "$(yq ".on.workflow_call.inputs | has(\"$key\")" "$callee")" = true ] || err "$name : input '$key' de l'exemple non déclaré"
    done
    for key in $(yq '.on.workflow_call.inputs | to_entries | .[] | select(.value.required == true) | .key' "$callee"); do
      [ "$(yq ".jobs.\"$job\".with | has(\"$key\")" "$ex")" = true ] || err "$name : input requis '$key' absent de l'exemple"
    done

    # Le job appelant accorde `packages: write` à build-scan-push, dont le job de publication le demande ; sans lui l'appel est refusé au démarrage.
    if [ "$name" = build-scan-push ]; then
      if [ "$(yq ".jobs.\"$job\".strategy | has(\"matrix\")" "$ex")" = true ]; then
        matrix_example=true
        image=$(yq ".jobs.\"$job\".with.\"image-name\"" "$ex")
        [[ "$image" == *'matrix.'* ]] || err "$name : l'exemple matriciel doit donner un nom d'image propre à sa ligne"
      fi
      [ "$(yq ".jobs.\"$job\".permissions.\"packages\"" "$ex")" = write ] || err "$name : l'exemple n'accorde pas packages: write au job appelant"
    fi

    # Le job appelant accorde `contents: write` à release, dont l'unique job le demande.
    if [ "$name" = release ]; then
      [ "$(yq ".jobs.\"$job\".permissions.\"contents\"" "$ex")" = write ] || err "$name : l'exemple n'accorde pas contents: write au job appelant"
    fi

    if [[ "$name" = publish-chart || "$name" = lint-node || "$name" = deploy-cloudflare || "$name" = checks ]]; then
      for scope in contents packages; do
        if [ "$name" != publish-chart ]; then
          permission=$(yq ".permissions.$scope as \$workflow | [.jobs[] | (.permissions.$scope // \$workflow // \"none\")] | unique | .[]" "$callee")
        else
          permission=$(yq "[.jobs[].permissions.$scope // \"none\"] | unique | .[]" "$callee")
        fi
        caller_permission=$(yq ".jobs.\"$job\".permissions.$scope // .permissions.$scope" "$ex")
        if grep -qx write <<<"$permission"; then
          [ "$caller_permission" = write ] || err "$name : l'exemple doit accorder $scope: write"
        elif grep -qx read <<<"$permission"; then
          [ "$caller_permission" = read ] || [ "$caller_permission" = write ] || err "$name : l'exemple doit accorder $scope: read"
        fi
      done
    fi

    if [ "$name" = argocd-diff-preview ]; then
      permissions=$(yq -o=json ".jobs.\"$job\".permissions // .permissions" "$ex")
      jq -e '. == {"contents":"read","pull-requests":"write"}' <<<"$permissions" >/dev/null ||
        err "$name : l'exemple doit accorder uniquement contents: read et pull-requests: write"
      [ "$(yq ".jobs.\"$job\".secrets // \"\"" "$ex")" = "" ] ||
        err "$name : les identifiants du dépôt appelant utilisent le jeton GitHub, sans secret déclaré"
    fi

    if [ "$name" = gitops-validate ]; then
      permission=$(yq ".jobs.\"$job\".permissions.contents // .permissions.contents" "$ex")
      [ "$permission" = read ] || err "$name : l'exemple doit accorder contents: read"
      [ "$(yq ".jobs.\"$job\".secrets // \"\"" "$ex")" = "" ] || err "$name : l'exemple passe des secrets"
    fi

    if [ "$name" = deploy-cloudflare ]; then
      for input in worker-name project; do
        [ -n "$(yq ".jobs.\"$job\".with.\"$input\" // \"\"" "$ex")" ] ||
          err "$name : input '$input' nécessaire au déploiement absent de l'exemple"
      done
      for secret in CLOUDFLARE_API_TOKEN CLOUDFLARE_ACCOUNT_ID; do
        reference=$(yq ".jobs.\"$job\".secrets.$secret // \"\"" "$ex")
        [[ "$reference" =~ ^'${{'[[:space:]]*secrets\.[a-zA-Z_][a-zA-Z0-9_]*[[:space:]]*'}}'$ ]] ||
          err "$name : référence au secret '$secret' nécessaire au déploiement absente de l'exemple"
      done
      [ "$(yq ".jobs.\"$job\".with.\"dry-run\"" "$ex")" != true ] ||
        err "$name : l'exemple doit permettre le déploiement sur main"
    fi

    [ "$(yq ".jobs.\"$job\".secrets" "$ex")" = inherit ] && err "$name : l'exemple passe 'secrets: inherit'"
    for key in $(yq ".jobs.\"$job\".secrets | keys | .[]" "$ex" 2>/dev/null); do
      [ "$(yq ".on.workflow_call.secrets | has(\"$key\")" "$callee")" = true ] || err "$name : secret '$key' de l'exemple non déclaré"
    done
    for key in $(yq '.on.workflow_call.secrets | to_entries | .[] | select(.value.required == true) | .key' "$callee"); do
      [ "$(yq ".jobs.\"$job\".secrets | has(\"$key\")" "$ex")" = true ] || err "$name : secret requis '$key' absent de l'exemple"
    done
  done < <(yq '.jobs[] | select(has("uses")) | .uses' "$ex" | grep -E '/\.github/workflows/' || true)
done

[ -z "$target" ] || exit "$fail"

[ "$matrix_example" = true ] || err "README : aucun exemple matriciel de build-scan-push"

# Le README a une section par bloc Terraform livré, avec son exemple d'appel (vérifié plus bas).
grep -qx '## terraform-check' README.md || err "README : section '## terraform-check' absente"

# Surface publique : un exemple d'appel par reusable workflow.
for name in secrets-scan lint-python version build-scan-push release update-gitops conformance terraform-check; do
  case "$covered" in *" $name "*) ;; *) err "README : aucun exemple d'appel pour $name" ;; esac
done

for f in .github/workflows/*.yml; do
  [ "$(yq "$is_call" "$f")" = true ] || continue
  name=$(basename "$f" .yml)
  case "$covered" in *" $name "*) ;; *) err "README : aucun exemple d'appel pour $name" ;; esac
done

exit "$fail"
