# Développement

`devbox run -- scripts/lint.sh` lance jactionlint (`--profile correctness`), zizmor et le validateur Renovate (`default.json`, `automerge.json`, `renovate.json`) sur le repo ; la CI de PR (`lint.yml`) lance le même point d'entrée, puis les tests `tests/static/*.sh`, `tests/renovate/preset-resolved.sh` et `tests/renovate/automerge-resolved.sh`. `devbox run -- bash scripts/static-tests.sh` lance les tests `tests/static/*.sh` en local ; `.test-suite.json` déclare ces mêmes scripts (sauf `lib.sh`) et `tests/terraform/*.sh` comme tests des mutants, lancés chacun par `devbox run -- bash`. Les autres tests qui demandent Docker ou le réseau (`tests/build-scan-push/`, `tests/checks/`, `tests/lint-node/`, `tests/lint-python/`, `tests/renovate/`, `tests/terraform/`) se lancent en local. Le self-test, un workflow par bloc (`self-test-<bloc>.yml`), appelle son reusable workflow par `uses: $/.github/workflows/<nom>.yml` sur des fixtures. Sur une PR du dépôt officiel, le self-test de `argocd-diff-preview` publie puis met à jour un commentaire de diff synthétique. Un self-test ne se déclenche (PR, push de `main`) que si son bloc, ses fixtures, son propre fichier ou un fichier que le bloc lit changent (filtre `paths`, contrôlé par `tests/static/self-test-paths.sh`), et un nouveau push de PR annule le run en cours (`concurrency`). Un fichier lu par un bloc hors de ses dossiers s'ajoute à ses `paths` ; la branche `fixtures/secrets-leak` se construit avec `tests/fixtures/secrets/build-leak-branch.sh`.

Les jobs de maintenance et les dérogations de test de `checks` et `conformance` sont réservés à `naqa92/ci-standards`.

## Documentation

Chaque bloc a sa page `docs/<bloc>.md` et sa ligne dans le tableau du README. `tests/static/docs-examples.sh` le contrôle et vérifie les exemples d'appel. `uv run --locked mkdocs serve` affiche le site en local. `publish-docs.yml` le publie à chaque push de `main` qui change la documentation.

## Release

Après les autotests du commit de `main`, créer une release SemVer sur ce SHA. Utiliser un tag complet et immuable.

```sh
tag=vX.Y.Z
sha=$(git rev-parse HEAD)
gh release create "$tag" --target "$sha" --generate-notes
archive=$(mktemp)
gh api "repos/naqa92/ci-standards/tarball/$sha" |
  tar -xzO --wildcards '*/.github/actions/conformance/release.txt' >"$archive"
devbox run -- bash .github/actions/conformance/check-release.sh "$archive" "$tag" "$sha"
rm "$archive"
```

Majeur quand un input ou un secret disparaît, change de nom ou de sens, ou quand l'appelant doit modifier son appel ; mineur pour un ajout compatible ; patch pour un correctif. Renovate propose ensuite la PR « ci-standards » dans chaque repo appelant.
