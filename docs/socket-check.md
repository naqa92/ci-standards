# socket-check

Sur une PR ouverte par Renovate, échoue quand le scan de l'App Socket Security manque, n'aboutit pas ou laisse une alerte non acquittée. Renovate ignore un check absent et Socket garde son check vert sur une alerte « Warn » : ce job rend les deux visibles à la [fusion automatique](preset-renovate.md#fusion-automatique). Il est sauté sur les autres PR.

| | |
|---|---|
| Inputs | aucun |
| Secrets | aucun |
| Permissions | `checks: read`, `pull-requests: read` |

Le job attend le scan 3 minutes au plus. Une alerte s'acquitte par un commentaire `@SocketSecurity ignore <paquet>@<version>` ou `@SocketSecurity ignore-all` d'un propriétaire, membre ou collaborateur du dépôt ; relancer ensuite le job.

Exemple (remplacer le SHA et la version par ceux de la dernière release) :

```yaml
name: ci

on:
  pull_request:

permissions: {}

jobs:
  socket-check:
    permissions:
      checks: read
      pull-requests: read
    uses: naqa92/ci-standards/.github/workflows/socket-check.yml@be393d3d799f2022899e59a497eba9da3a304ada # v1.0.1
```
