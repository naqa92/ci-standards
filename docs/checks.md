# checks

Exécute le scan de l'historique Git, le calcul de version, la conformité et le lint choisi dans un seul job avec un checkout complet. Un échec d'installation du lint fait échouer le job et préserve les sorties de version et de conformité. Chaque workflow autonome reste utilisable.

| | |
|---|---|
| Inputs | `language` (`python` par défaut, `node`, `go`, `rust`, `dotnet` ou chaîne vide sans lint), `working-directory` (dossier de l'app pour le lint et la conformité, défaut `.`), `manifest` (chemin TOML ou JSON depuis la racine du checkout, défaut `pyproject.toml`, chaîne vide pour ignorer le calcul), `tag-prefix` (défaut `v`), `audit-ignore` (identifiants d'avis Python séparés par des espaces), `fail-on-findings` et `check-release` (booléens, défaut `true`, réservés au self-test et à omettre dans les appels d'app même avec la valeur `true`) |
| Outputs | `secrets-findings`, `lint-findings` et `conformance-findings` valent `'true'` ou `'false'` pour chaque contrôle exécuté. `version` donne la prochaine version. Les sorties du lint et du calcul de version sont vides quand les étapes correspondantes sont ignorées. |
| Secrets | aucun |
| Permissions | `contents: read` |

Exemple Node (remplacer le SHA et la version par ceux de la dernière release) :

```yaml
name: ci

on:
  pull_request:

permissions: {}

jobs:
  checks:
    permissions:
      contents: read
    uses: naqa92/ci-standards/.github/workflows/checks.yml@be393d3d799f2022899e59a497eba9da3a304ada # v1.0.1
    with:
      language: node
      manifest: package.json
```

Un job qui consomme la version ajoute `needs: checks` et lit `${{ needs.checks.outputs.version }}`.
