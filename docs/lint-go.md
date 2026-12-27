# lint-go

Lance `golangci-lint run` (linters et formateurs de la configuration du repo) et `golangci-lint fmt --diff` (gofmt sans configuration de formateurs), avec la version fixée par la ligne `golangci-lint X.Y.Z` du `.tool-versions` de l'appelant. Renovate fait monter cette ligne sans configuration (manager `asdf`). Le job lance ensuite `govulncheck ./...`, qui ne signale que les vulnérabilités atteintes par le code. Go est installé à la version du `go.mod`. Sans `go.mod` ni ligne `golangci-lint` dans `.tool-versions`, le job échoue avec un message, même avec `fail-on-findings: false`. Les tests restent dans le dépôt appelant.

| | |
|---|---|
| Inputs | `working-directory` (optionnel, défaut `.`) : dossier du module Go (`go.mod` et `.tool-versions`) ; `fail-on-findings` (boolean, défaut `true`) : fait échouer le job quand golangci-lint ou govulncheck signale un problème. `false` est réservé au self-test, un appelant réel ne le passe jamais |
| Outputs | `findings` : `'true'` si golangci-lint ou govulncheck a signalé un problème, sinon `'false'` |
| Secrets | aucun |
| Permissions | `contents: read` |

Exemple (remplacer le SHA et la version par ceux de la dernière release) :

```yaml
name: ci

on:
  pull_request:

permissions: {}

jobs:
  lint-go:
    permissions:
      contents: read
    uses: naqa92/ci-standards/.github/workflows/lint-go.yml@be393d3d799f2022899e59a497eba9da3a304ada # v1.0.1
    with:
      working-directory: .
```
