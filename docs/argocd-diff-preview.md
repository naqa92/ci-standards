# argocd-diff-preview

Sur une PR issue du même dépôt, compare le commit de base au merge proposé par GitHub avec argocd-diff-preview v0.2.20 épinglé par digest. Un job en lecture seule rend le diff. Avant de créer ou de mettre à jour le commentaire du bot, le second job vérifie que le rendu correspond à la tête courante de la PR.

Le rendu utilise le chart Argo CD `10.20.12` par défaut et récupère Redis depuis `docker.io/library/redis` avec le tag fourni par ce chart. Pour reproduire le moteur du cluster, passer sa version exacte de chart au format `X.Y.Z` dans `argocd-chart-version`. Les deux révisions utilisent le même moteur. L’expression régulière optionnelle `diff-ignore` indique les lignes à ignorer dans le diff. Par défaut, le bloc ne filtre aucune ligne.

Si les sources Kustomize déclarent des charts dans `helmCharts`, passer `enable-helm: true` pour activer `--enable-helm` dans les valeurs éphémères d’Argo CD. L’option vaut `false` par défaut.

| | |
|---|---|
| Inputs | `file-regex` (optionnel, vide par défaut) filtre les fichiers YAML des Applications et ApplicationSets par chemin relatif à la racine du dépôt. |
| Secrets | aucun. Pour un dépôt privé, les sources HTTPS du dépôt appelant utilisent le jeton de lecture du job de rendu. |
| Permissions | `contents: read` pour le rendu et `pull-requests: write` pour le commentaire. |

Remplacer le SHA et la version de cet exemple par ceux d’une release qui contient le bloc.

```yaml
name: ci

on:
  pull_request:

permissions: {}

jobs:
  argocd-diff-preview:
    permissions:
      contents: read
      pull-requests: write
    uses: naqa92/ci-standards/.github/workflows/argocd-diff-preview.yml@0000000000000000000000000000000000000000 # vX.Y.Z
    with:
      file-regex: '^applications/.*[.]ya?ml$'
```
