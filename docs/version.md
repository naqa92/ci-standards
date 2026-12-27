# version

Calcule la prochaine version `majeur.mineur.patch` : majeur.mineur vient de `project.version` dans le manifeste TOML ou de `version` dans le manifeste JSON (partie patch ignorée), le patch est celui du plus haut tag `<tag-prefix><majeur>.<mineur>.*` plus un (`0` quand la série n'a aucun tag). Les tags d'une autre série sont ignorés. Le workflow ne crée ni commit ni tag.

| | |
|---|---|
| Inputs | `ref` (optionnel) : branche à lire, par défaut le SHA de l'appelant ; `manifest` (optionnel, défaut `pyproject.toml`) : chemin du manifeste depuis la racine du checkout, avec une version `majeur.mineur` ou `majeur.mineur.patch` (chaîne vide pour ignorer le calcul) ; `tag-prefix` (optionnel, défaut `v`) : préfixe des tags de version |
| Outputs | `version` : prochaine version, par exemple `1.4.3` |
| Secrets | aucun |
| Permissions | `contents: read` |

Exemple (remplacer le SHA et la version par ceux de la dernière release) :

```yaml
name: release

on:
  push:
    branches: [main]

permissions: {}

jobs:
  version:
    permissions:
      contents: read
    uses: naqa92/ci-standards/.github/workflows/version.yml@be393d3d799f2022899e59a497eba9da3a304ada # v1.0.1
    with:
      manifest: pyproject.toml
      tag-prefix: v
```
