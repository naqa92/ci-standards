# lint-node

Installe les dépendances du projet à partir de son unique lockfile, en mode figé avec npm, pnpm ou Yarn et sans scripts d’installation. Yarn Classic est pris en charge, ainsi que Yarn Berry à partir de 2.4. Le job vérifie le format avec la version de Prettier installée par le projet et exclut les artefacts Plug’n’Play ajoutés pendant l’installation. Une erreur d’installation ou d’exécution de Prettier fait échouer le job même avec `fail-on-findings: false`. ESLint, le typecheck et les tests restent dans le dépôt appelant.

| | |
|---|---|
| Inputs | `working-directory` (optionnel, défaut `.`) indique le dossier qui contient `package.json` et le lockfile. `fail-on-findings` (boolean, défaut `true`) fait échouer le job si Prettier signale un écart de format. La valeur `false` est réservée au self-test |
| Outputs | `findings` vaut `'true'` si Prettier signale un écart de format et `'false'` si le format est conforme |
| Secrets | aucun |
| Permissions | `contents: read` |

Remplacer le SHA et la version de cet exemple par ceux de la release utilisée.

```yaml
name: ci

on:
  pull_request:

permissions: {}

jobs:
  lint-node:
    permissions:
      contents: read
    uses: naqa92/ci-standards/.github/workflows/lint-node.yml@be393d3d799f2022899e59a497eba9da3a304ada # v1.0.1
    with:
      working-directory: .
```
