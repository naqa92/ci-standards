# update-gitops

Ouvre sur le repo GitOps une PR qui passe la valeur de l'image (par défaut `image.tag`, sinon le chemin `image-path`) du fichier à `version`, sur la branche `release/<app>-<version>`. Le job ne tourne que sur un événement `push` sur la branche `main` de l'appelant. Le commit est attribué à `github-actions[bot]`, non signé. Le workflow est rejouable : sans changement à faire il s'arrête, et une branche ou une PR déjà ouverte n'est ni recréée ni dupliquée.

| | |
|---|---|
| Inputs | `gitops-repo` (requis) : repo GitOps, `owner/nom` ; `values-file` (requis) : chemin du fichier de l'app dans ce repo (values Helm ou manifeste) ; `app` (requis) : nom de l'app, utilisé dans la branche et le message de commit ; `version` (requis) : version écrite ; `image-path` (défaut `.image.tag`) : chemin yq de la valeur à mettre à jour, clés simples `.clé(.clé)*` en `[A-Za-z0-9_-]+`, toute autre forme est refusée ; `image` (défaut vide) : référence d'image sans tag, obligatoire pour vérifier le dépôt Helm avant d’écrire le tag seul, ou préfixe de la version dans `.spec.image` |
| Secrets | `GITOPS_APP_CLIENT_ID` (requis) : identifiant client de la GitHub App installée sur le repo GitOps (permissions Contents et Pull requests en écriture) ; `GITOPS_APP_PRIVATE_KEY` (requis) : sa clé privée (PEM). Le job crée avec `actions/create-github-app-token` un jeton d'installation d'une heure, limité à ce seul repo, qui checkout et ouvre la PR ; une PR ouverte avec le jeton du job ne déclencherait aucune CI |
| Permissions | aucune sur le repo appelant (`permissions: {}`) |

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

  update-gitops:
    needs: [version, release]
    permissions: {}
    uses: naqa92/ci-standards/.github/workflows/update-gitops.yml@be393d3d799f2022899e59a497eba9da3a304ada # v1.0.1
    with:
      gitops-repo: example-org/deployments
      values-file: apps/prod/demo-app/resources/app.yaml
      image-path: .spec.image
      image: ghcr.io/example-org/demo-app
      app: demo-app
      version: ${{ needs.version.outputs.version }}
    secrets:
      GITOPS_APP_CLIENT_ID: ${{ secrets.GITOPS_APP_CLIENT_ID }}
      GITOPS_APP_PRIVATE_KEY: ${{ secrets.GITOPS_APP_PRIVATE_KEY }}
```
