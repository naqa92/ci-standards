# terraform-check

Vérifie un module racine Terraform sans identifiant ni état distant : `terraform fmt -check -recursive`, `terraform init -backend=false -lockfile=readonly`, `terraform validate`, puis un scan Checkov. `init` n'écrit pas le `.terraform.lock.hcl` : le dépôt appelant le commite, et un provider déclaré sans lock fait échouer le job. Terraform et uv se téléchargent avec un sha256 épinglé dans `action.yml`. Checkov s'installe avec `uv sync --locked --no-build` depuis le `pyproject.toml` et l'`uv.lock` à hashes de l'action (wheels seules, aucun sdist compilé), sous Python 3.15 géré par uv, sans lire l'`uv.toml` du dépôt appelant ; les versions d'outils sont dans `action.yml` et `pyproject.toml`, que Renovate tient à jour. Les appels à Terraform ne contactent pas le service checkpoint de HashiCorp, et le scan ne contacte ni Prisma Cloud (`--skip-download`, `--skip-results-upload`, aucune clé) ni PyPI (`CKV_SKIP_PACKAGE_UPDATE_CHECK`). Le scan télécharge les modules externes (registre Terraform, hôte git) sous `$RUNNER_TEMP`, comme `init` : sans eux, Checkov ne verrait pas les ressources déclarées dans un module `terraform-aws-modules`. Un format, un `init` ou un `validate` en échec fait échouer le job ; une trouvaille Checkov ne le fait échouer que si `fail-on-findings` vaut `true`. Le bloc ne lance ni plan ni apply : plan et apply se font depuis le poste, avec les identifiants de l'opérateur.

| | |
|---|---|
| Inputs | `working-directory` (optionnel, défaut `.`) : dossier du module racine ; `fail-on-findings` (boolean, défaut `false`) : fait échouer le job quand Checkov signale une trouvaille, le scan est informatif tant que l'appelant ne le demande pas |
| Outputs | `findings` : `'true'` si Checkov a signalé une trouvaille, sinon `'false'` |
| Secrets | aucun |
| Permissions | `contents: read` |

Exemple (remplacer le SHA et la version par ceux de la dernière release) :

```yaml
name: ci

on:
  pull_request:
  push:
    branches: [main]

permissions: {}

jobs:
  terraform-check:
    permissions:
      contents: read
    uses: naqa92/ci-standards/.github/workflows/terraform-check.yml@be393d3d799f2022899e59a497eba9da3a304ada # v1.0.1
```
