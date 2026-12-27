# release

Crée le tag `v<version>` sur le SHA construit et la release GitHub avec notes générées (`gh release create`). Le job ne tourne que sur un événement `push` sur la branche `main` de l'appelant ; il ne crée aucun commit et ne pousse rien.

| | |
|---|---|
| Inputs | `version` (requis) : version de la release, par exemple la sortie du workflow `version` |
| Secrets | aucun : la release se crée avec le jeton du job |
| Permissions | `contents: write` sur le job d'appel (GitHub refuse au démarrage un job appelé qui demande plus que son appelant) |

Exemple (remplacer le SHA et la version par ceux de la dernière release) :

```yaml
name: ci

on:
  push:
    branches: [main]

permissions: {}

jobs:
  version:
    permissions:
      contents: read
    uses: naqa92/ci-standards/.github/workflows/version.yml@be393d3d799f2022899e59a497eba9da3a304ada # v1.0.1

  build-scan-push:
    needs: [version]
    permissions:
      contents: read
      packages: write
    uses: naqa92/ci-standards/.github/workflows/build-scan-push.yml@be393d3d799f2022899e59a497eba9da3a304ada # v1.0.1
    with:
      version: ${{ needs.version.outputs.version }}

  release:
    needs: [version, build-scan-push]
    permissions:
      contents: write
    uses: naqa92/ci-standards/.github/workflows/release.yml@be393d3d799f2022899e59a497eba9da3a304ada # v1.0.1
    with:
      version: ${{ needs.version.outputs.version }}
```
