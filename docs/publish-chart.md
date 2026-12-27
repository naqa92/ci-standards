# publish-chart

Valide chaque chart avec `helm lint`, puis l’empaquette avec la version de l’application dans `version` et `appVersion`. Le lot est validé et empaqueté avant toute publication. Seul un événement `push` sur `main` de l’appelant publie les archives sous `oci://ghcr.io/<propriétaire>/charts`, sans modifier le dépôt.

| | |
|---|---|
| Inputs | `charts` (requis) : chemins des répertoires de charts depuis la racine du dépôt, un par ligne ; `version` (requis) : version SemVer de l’application ; `push` (boolean, défaut `true`) : `false` désactive la publication, comme dans le self-test |
| Secrets | aucun : la connexion à GHCR utilise le jeton du job |
| Permissions | `contents: read` et `packages: write` sur le job d’appel |

Exemple pour deux charts (remplacer le SHA et la version par ceux de la dernière release) :

```yaml
name: ci

on:
  push:
    branches: [main]
  pull_request:

permissions: {}

jobs:
  version:
    permissions:
      contents: read
    uses: naqa92/ci-standards/.github/workflows/version.yml@be393d3d799f2022899e59a497eba9da3a304ada # v1.0.1

  publish-chart:
    needs: [version]
    permissions:
      contents: read
      packages: write
    uses: naqa92/ci-standards/.github/workflows/publish-chart.yml@be393d3d799f2022899e59a497eba9da3a304ada # v1.0.1
    with:
      version: ${{ needs.version.outputs.version }}
      charts: |
        charts/api
        charts/worker
```
