#!/usr/bin/env bash
# update-gitops rejoué : les étapes `run:` du workflow sont extraites du YAML et exécutées sur des fixtures, `gh` seul étant remplacé.
# Mise à jour : `values.yaml` Helm (image.tag) et copie du CR App du pilote (spec.image, chaîne complète) ; PR : remote bare, clone
# `--depth 1 --single-branch`, branche de release présente ou non sur le remote.
# À exécuter depuis la racine du repo : devbox run -- bash tests/static/update-gitops-replay.sh
set -euo pipefail
source "$(dirname "${BASH_SOURCE[0]}")/lib.sh"

f=$PWD/.github/workflows/update-gitops.yml
fx=$PWD/tests/fixtures/gitops
[ -f "$f" ] || { echo "FAIL: $f absent" >&2; exit 1; }
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT

job=$(yq '.jobs | keys | .[0]' "$f")

# Inputs : valeur passée, sinon défaut déclaré par le workflow ; secrets et jeton de l'App : valeur factice.
declare -A inputs
set_inputs() { # <app> <version> <values-file> [<image-path> <image>]
  inputs=([app]=$1 [version]=$2 [values-file]=$3 [gitops-repo]=o/r)
  for i in image-path image; do inputs[$i]=$(yq ".on.workflow_call.inputs.\"$i\".default // \"\"" "$f"); done
  [ -z "${4:-}" ] || inputs[image-path]=$4
  [ -z "${5:-}" ] || inputs[image]=$5
}
resolve() { # remplace ${{ inputs.x }}, ${{ secrets.x }} et ${{ steps.<id>.outputs.token }}
  local s=$1 k
  for k in "${!inputs[@]}"; do s=${s//"\${{ inputs.$k }}"/${inputs[$k]}}; done
  s=$(echo "$s" | sed -E 's/\$\{\{ *(secrets\.[A-Za-z_]+|steps\.[a-z-]+\.outputs\.token) *\}\}/dummy-token/g')
  printf '%s' "$s"
}

# run_step <sélecteur yq du step> : exécute son `run:` comme le runner (`bash -eo pipefail`), avec le `env:` du job et du step résolus.
run_step() {
  local sel=$1 script envs k v
  script=$(yq ".jobs.\"$job\".steps[] | select($sel) | .run" "$f")
  [ -n "$script" ] && [ "$script" != null ] || { echo "FAIL: étape $sel introuvable" >&2; return 99; }
  envs=$( { yq ".jobs.\"$job\".env // {} | to_entries | .[] | .key + \"=\" + (.value | tostring)" "$f"; yq ".jobs.\"$job\".steps[] | select($sel) | .env // {} | to_entries | .[] | .key + \"=\" + (.value | tostring)" "$f"; } )
  (
    while IFS= read -r line; do
      [ -n "$line" ] || continue
      k=${line%%=*}; v=$(resolve "${line#*=}")
      case "$v" in *'${{'*) echo "FAIL: env $k = '$v' : seules \${{ inputs.<nom> }}, \${{ secrets.<nom> }} et le jeton de l'App sont rejouables (le calcul va dans le shell)" >&2; return 98 ;; esac
      export "$k=$v"
    done <<<"$envs"
    bash -eo pipefail -c "$script"
  )
}
bump_sel='(.run // "") | test("yq ")'
pr_sel='(.run // "") | test("gh +pr +create")'

# --- Interface de la mise à jour ---
[ "$(yq '.on.workflow_call.inputs."image-path".default' "$f")" = ".image.tag" ] || err "$f : input image-path de défaut .image.tag attendu"
[ "$(yq '.on.workflow_call.inputs."image-path".required // false' "$f")" = false ] || err "$f : image-path doit être optionnel"
[ "$(yq '.on.workflow_call.inputs.image.type' "$f")" = string ] || err "$f : input image (string) attendu"
[ "$(yq '.on.workflow_call.inputs.image.required // false' "$f")" = false ] || err "$f : image doit être optionnel"
# Le chemin est lu par strenv dans une expression yq entre apostrophes : jamais concaténé par le shell.
expr=$(yq ".jobs.\"$job\".steps[] | select($bump_sel) | .run" "$f" | sed -nE "s/.*yq[^']*'([^']*)'.*/\1/p")
case "$expr" in *'$'*) err "$f : expression yq construite par le shell ('$expr')" ;; esac

# --- Mise à jour de la valeur ---
bump() { # <fixture> <app> <version> <image-path> <image> -> fichier modifié dans $tmp/work
  rm -rf "$tmp/work"; mkdir "$tmp/work"; cp "$fx/$1" "$tmp/work/f.yaml"
  set_inputs "$2" "$3" "$tmp/work/f.yaml" "$4" "$5"
  ( cd "$tmp/work" && run_step "$bump_sel" ) || err "étape de mise à jour en échec sur $1"
}
rest() { yq "del($2)" "$1"; } # le fichier sans la clé réécrite

# Helm : image.tag reçoit la version, en chaîne (1.10 reste 1.10).
bump values.yaml app 1.10 "" ghcr.io/example/app
[ "$(yq '.image.tag' "$tmp/work/f.yaml")" = 1.10 ] || err "values.yaml : image.tag = '$(yq '.image.tag' "$tmp/work/f.yaml")' au lieu de 1.10"
[ "$(yq '.image.tag | tag' "$tmp/work/f.yaml")" = '!!str' ] || err "values.yaml : image.tag n'est pas une chaîne"
[ "$(rest "$tmp/work/f.yaml" .image.tag)" = "$(rest "$fx/values.yaml" .image.tag)" ] || err "values.yaml : une autre clé a changé"
bump values.yaml app 1.10 "" ghcr.io/example/app; cp "$tmp/work/f.yaml" "$tmp/once.yaml"
set_inputs app 1.10 "$tmp/work/f.yaml" "" ghcr.io/example/app; ( cd "$tmp/work" && run_step "$bump_sel" ) || err "seconde mise à jour en échec"
cmp -s "$tmp/once.yaml" "$tmp/work/f.yaml" || err "values.yaml : la valeur déjà bonne produit un diff"

printf 'backend:\n  image: {registry: ghcr.io, repository: example/app, tag: "1.0"}\n' > "$tmp/work/f.yaml"
set_inputs app 1.10 "$tmp/work/f.yaml" .backend.image.tag ghcr.io/example/app
( cd "$tmp/work" && run_step "$bump_sel" ) || err "sous-chart refusé"
[ "$(yq '.backend.image.tag' "$tmp/work/f.yaml")" = 1.10 ] || err "sous-chart : tag incorrect"
cp "$tmp/work/f.yaml" "$tmp/once.yaml"
for wrong in ghcr.io/example/other docker.io/example/app; do
  set_inputs app 1.11 "$tmp/work/f.yaml" .backend.image.tag "$wrong"
  if ( cd "$tmp/work" && run_step "$bump_sel" ) >/dev/null 2>&1; then err "image divergente acceptée"; fi
  cmp -s "$tmp/once.yaml" "$tmp/work/f.yaml" || err "image divergente : fichier modifié"
done

# CR App du pilote : spec.image = <image>:<version>, le reste intact, idempotent.
bump app-cr.yaml demo-app 0.3.0 .spec.image ghcr.io/example-org/demo-app
[ "$(yq '.spec.image' "$tmp/work/f.yaml")" = ghcr.io/example-org/demo-app:0.3.0 ] || err "app-cr.yaml : spec.image = '$(yq '.spec.image' "$tmp/work/f.yaml")' au lieu de ghcr.io/example-org/demo-app:0.3.0"
[ "$(yq 'has("image")' "$tmp/work/f.yaml")" = false ] || err "app-cr.yaml : une clé image ajoutée à la racine"
[ "$(rest "$tmp/work/f.yaml" .spec.image)" = "$(rest "$fx/app-cr.yaml" .spec.image)" ] || err "app-cr.yaml : une autre clé a changé"
cp "$tmp/work/f.yaml" "$tmp/once.yaml"
set_inputs demo-app 0.3.0 "$tmp/work/f.yaml" .spec.image ghcr.io/example-org/demo-app; ( cd "$tmp/work" && run_step "$bump_sel" ) || err "seconde mise à jour du CR en échec"
cmp -s "$tmp/once.yaml" "$tmp/work/f.yaml" || err "app-cr.yaml : la valeur déjà bonne produit un diff"

# Un chemin hors forme `.clé(.clé)*` est refusé avant yq : code non nul, fichier intact (`.image["tag"]` serait accepté par yq et réécrit la valeur).
for bad in '.image["tag"]' '.image.tag|.image'; do
  rm -rf "$tmp/work"; mkdir "$tmp/work"; cp "$fx/values.yaml" "$tmp/work/f.yaml"
  set_inputs app 1.10 "$tmp/work/f.yaml" "$bad" ""
  rc=0; ( cd "$tmp/work" && run_step "$bump_sel" ) >/dev/null 2>&1 || rc=$?
  [ "$rc" != 0 ] || err "image-path '$bad' : l'étape de mise à jour réussit au lieu de refuser un chemin hors forme .clé(.clé)*"
  cmp -s "$tmp/work/f.yaml" "$fx/values.yaml" || err "image-path '$bad' : le fichier a été modifié malgré le refus"
done

# Repo GitOps découpé en propriétaire et nom pour le jeton de l'App ; une valeur hors forme owner/nom est refusée.
split_sel='.id == "gitops"'
set_inputs app 1.10 values.yaml
inputs[gitops-repo]=example-org/deployments
rm -f "$tmp/out"; GITHUB_OUTPUT=$tmp/out run_step "$split_sel" >/dev/null 2>&1 || err "gitops-repo valide : l'étape de découpe échoue"
[ "$(cat "$tmp/out")" = $'owner=example-org\nname=deployments' ] || err "gitops-repo : sortie de la découpe '$(tr '\n' ' ' <"$tmp/out")' au lieu de owner=example-org name=deployments"
for bad in deployments a/b/c 'a/b;c' ''; do
  inputs[gitops-repo]=$bad
  rc=0; GITHUB_OUTPUT=$tmp/out run_step "$split_sel" >/dev/null 2>&1 || rc=$?
  [ "$rc" != 0 ] || err "gitops-repo '$bad' : l'étape de découpe réussit au lieu de refuser une valeur hors forme owner/nom"
done

# --- Ouverture de la PR : branche de release déjà présente sur le remote, absente du checkout ---
mkdir "$tmp/bin"
# Stub de gh. `--fill` calcule `git log --cherry origin/main...<head>` (cli/cli v2.106.0, pkg/cmd/pr/create/create.go:708) : le stub
# refait ce calcul, qui échoue (code 128) quand la branche n'existe pas dans le checkout.
cat >"$tmp/bin/gh" <<'EOF'
#!/usr/bin/env bash
case "$1 $2" in
  "auth setup-git") exit 0 ;;
  "pr list")
    # `gh pr list` n'accepte aucun argument positionnel (cli/cli v2.106.0, pkg/cmd/pr/list/list.go:91, NoArgsQuoteReminder) ; sans --head il liste toutes les PR ouvertes.
    shift 2; head=""
    while [ $# -gt 0 ]; do
      case "$1" in --head|--base|--state|--json|--jq) [ "$1" = --head ] && head=$2; shift 2 ;; -*) exit 1 ;; *) echo "accepts 0 arg(s), received 1" >&2; exit 1 ;; esac
    done
    while read -r h n; do if [ -z "$head" ] || [ "$h" = "$head" ]; then echo "$n"; fi; done <"$GH_PRS"
    exit 0 ;;
  "pr create")
    printf '%s\n' "$@" >>"$GH_LOG"
    head=""; fill=0; prev=""
    for a in "$@"; do [ "$prev" = --head ] && head=$a; [ "$a" = --fill ] && fill=1; prev=$a; done
    if [ "$fill" = 1 ]; then git log --cherry "origin/main...$head" >/dev/null || exit 128; fi
    exit 0 ;;
esac
echo "gh inattendu : $*" >&2; exit 97
EOF
chmod +x "$tmp/bin/gh"

mk_remote() { # <présence de la branche : yes|no> -> $tmp/remote.git, $tmp/clone
  rm -rf "$tmp/remote.git" "$tmp/seed" "$tmp/clone"
  git init -q --bare -b main "$tmp/remote.git"
  git init -q -b main "$tmp/seed"
  ( cd "$tmp/seed"; git config user.name t; git config user.email t@t
    cp "$fx/values.yaml" values.yaml; git add values.yaml; git commit -qm init
    git remote add origin "file://$tmp/remote.git"; git push -q origin main
    if [ "$1" = tag ]; then git switch -q -c side; echo "# side" >>values.yaml; git commit -qam side; git tag release/app-0.2.0; git push -q origin release/app-0.2.0; git switch -q main; fi
    if [ "$1" = yes ]; then git switch -q -c release/app-0.2.0; echo "# bump" >>values.yaml; git commit -qam bump; git push -q origin release/app-0.2.0; fi )
  git clone -q --depth 1 --single-branch --branch main "file://$tmp/remote.git" "$tmp/clone"
  ( cd "$tmp/clone" && echo "# edit" >>values.yaml )
}
open_pr() { # rejoue l'étape qui ouvre la PR dans $tmp/clone ; stub de gh en tête du PATH ; $1 = PR ouvertes "<branche> <numéro>" lues par `gh pr list`
  : >"$tmp/gh.log"; printf '%s' "${1:-}" >"$tmp/gh.prs"
  set_inputs app 0.2.0 values.yaml
  ( cd "$tmp/clone" && PATH="$tmp/bin:$PATH" GH_LOG="$tmp/gh.log" GH_PRS="$tmp/gh.prs" run_step "$pr_sel" )
}

mk_remote yes
main_before=$(git -C "$tmp/remote.git" rev-parse main)
open_pr || err "branche release/app-0.2.0 déjà sur le remote sans PR : l'étape échoue (code $?)"
args=$(tr '\n' ' ' <"$tmp/gh.log")
case " $args " in *" --head release/app-0.2.0 "*) ;; *) err "gh pr create sans --head release/app-0.2.0 (args : $args)" ;; esac
case " $args " in *" --base main "*) ;; *) err "gh pr create sans --base main (args : $args)" ;; esac
case " $args " in *" --fill "*) err "gh pr create --fill (échoue quand la branche n'est pas dans le checkout)" ;; esac
case " $args " in *" --title "*) ;; *) err "gh pr create sans --title explicite" ;; esac
case " $args " in *" --body "*) ;; *) err "gh pr create sans --body explicite" ;; esac
[ "$(git -C "$tmp/remote.git" rev-parse main)" = "$main_before" ] || err "main du repo GitOps modifiée"

# Branche absente du remote : elle y est poussée, main reste intacte.
mk_remote no
main_before=$(git -C "$tmp/remote.git" rev-parse main)
open_pr || err "branche absente du remote : l'étape échoue (code $?)"
git -C "$tmp/remote.git" rev-parse --verify -q refs/heads/release/app-0.2.0 >/dev/null || err "la branche release/app-0.2.0 n'est pas poussée sur le remote"
[ "$(git -C "$tmp/remote.git" rev-parse main)" = "$main_before" ] || err "commit poussé directement sur main du repo GitOps"
[ "$(git -C "$tmp/remote.git" show release/app-0.2.0:values.yaml | tail -1)" = "# edit" ] || err "la branche poussée ne porte pas la modification"
args=$(tr '\n' ' ' <"$tmp/gh.log")
case " $args " in *" --head release/app-0.2.0 "*) ;; *) err "gh pr create sans --head release/app-0.2.0 (args : $args)" ;; esac

# Une PR est déjà ouverte pour la branche : aucune seconde PR ; une PR ouverte pour une autre branche ne compte pas.
mk_remote yes
open_pr $'release/app-0.2.0 12\nrelease/app-0.1.0 7\n' || err "PR déjà ouverte pour la branche : l'étape échoue (code $?)"
[ ! -s "$tmp/gh.log" ] || err "PR déjà ouverte pour release/app-0.2.0 : une seconde PR est ouverte ($(tr '\n' ' ' <"$tmp/gh.log"))"
mk_remote yes
open_pr $'release/app-0.1.0 7\n' || err "PR ouverte pour une autre branche : l'étape échoue (code $?)"
[ -s "$tmp/gh.log" ] || err "seule une PR d'une autre branche est ouverte : aucune PR n'est ouverte pour release/app-0.2.0"

# Un tag du même nom que la branche de release n'est pas la branche : elle est poussée.
mk_remote tag
open_pr || err "tag release/app-0.2.0 sans branche : l'étape échoue (code $?)"
git -C "$tmp/remote.git" rev-parse --verify -q refs/heads/release/app-0.2.0 >/dev/null || err "un tag homonyme tient lieu de branche : release/app-0.2.0 n'est pas poussée"

# Statique : un seul push, vers la branche de release.
runs=$(yq ".jobs.\"$job\".steps[] | .run // \"\"" "$f")
[ "$(echo "$runs" | grep -cE 'git +push')" = 1 ] || err "$f : exactement un git push attendu"
grep -qE 'git +push +origin +"\$BRANCH"( |$)' <<<"$runs" || err "$f : le git push ne vise pas \"\$BRANCH\""

exit "$fail"
