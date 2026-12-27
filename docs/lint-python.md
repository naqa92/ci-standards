# lint-python

Lance ruff (`check` et `format --check`) avec la version verrouillée par le `uv.lock` de l'appelant (`uv run ruff`), puis `uv audit --frozen` sur tout le lock, dépendances de dev comprises. uv est téléchargé et vérifié par SHA256. Seul un avis high ou critical, ou de gravité inconnue, fait échouer le job ; un avis sans correctif se déclare dans `audit-ignore`. La gravité est lue dans OSV (`api.osv.dev`, sur l'ID puis ses alias GHSA) : un avis low ou moderate est écrit au journal puis écarté ; une gravité absente (cas des paquets malveillants) ou une source injoignable n'écarte rien. Un statut de projet que `uv audit` refuse fait aussi échouer le job.

| | |
|---|---|
| Inputs | `working-directory` (optionnel, défaut `.`) : dossier du projet Python (`pyproject.toml` et `uv.lock`) ; `audit-ignore` (optionnel, défaut vide) : IDs d'avis séparés par des blancs que l'audit écarte, uniquement tant qu'aucun correctif n'existe (`--ignore-until-fixed`) ; `fail-on-findings` (boolean, défaut `true`) : fait échouer le job quand ruff ou l'audit signale un problème. `false` est réservé au self-test, un appelant réel ne le passe jamais |
| Outputs | `findings` : `'true'` si ruff ou l'audit a signalé un problème, sinon `'false'` |
| Secrets | aucun |
| Permissions | `contents: read` |

Exemple (remplacer le SHA et la version par ceux de la dernière release) :

```yaml
name: ci

on:
  pull_request:

permissions: {}

jobs:
  lint-python:
    permissions:
      contents: read
    uses: naqa92/ci-standards/.github/workflows/lint-python.yml@be393d3d799f2022899e59a497eba9da3a304ada # v1.0.1
    with:
      working-directory: .
```
