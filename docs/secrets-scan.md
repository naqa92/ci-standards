# secrets-scan

Quand le `devbox.json` racine déclare Gitleaks dans sa liste de paquets, le scan exige la même version exacte que le bloc central. Cette vérification vaut aussi pour `checks`.

Scanne avec gitleaks l'historique accessible depuis la ref scannée (l'input `ref`, par défaut le SHA de l'appelant ; `--log-opts=HEAD`), sans les autres branches (binaire téléchargé et vérifié par SHA256). Le job échoue si un commit de cet historique contient un secret ; la valeur est masquée dans la sortie (`--redact`).

| | |
|---|---|
| Inputs | `ref` (optionnel) : ref à scanner, par défaut le SHA de l'appelant ; `fail-on-findings` (boolean, défaut `true`) : fait échouer le job quand un secret est trouvé. `false` est réservé au self-test, un appelant réel ne le passe jamais |
| Outputs | `findings` : `'true'` si le scan a trouvé un secret, sinon `'false'` |
| Secrets | aucun |
| Permissions | `contents: read` |

Exemple (remplacer le SHA et la version par ceux de la dernière release) :

```yaml
name: ci

on:
  pull_request:

permissions: {}

jobs:
  secrets-scan:
    permissions:
      contents: read
    uses: naqa92/ci-standards/.github/workflows/secrets-scan.yml@be393d3d799f2022899e59a497eba9da3a304ada # v1.0.1
```
