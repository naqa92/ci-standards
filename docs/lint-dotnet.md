# lint-dotnet

Installe le SDK .NET fixé par `sdk.version` (`X.Y.Z`) dans le `global.json` de l'appelant, que Renovate fait monter sans configuration (manager `nuget`, dépendance `dotnet-sdk`). Restaure les dépendances sur les `packages.lock.json` (`--locked-mode` : un lockfile qui ne suit plus le projet fait échouer le job), lance `dotnet format --verify-no-changes`, puis audite les dépendances par une restauration avec NuGetAudit, transitifs compris : un avis high (NU1903) ou critical (NU1904) fait échouer le job, un avis low ou moderate reste un avertissement au journal (le `TreatWarningsAsErrors` du projet ne s'applique pas à cette restauration) ; un avis écarté par un `NuGetAuditSuppress` du projet n'est plus signalé. Le dossier contient exactement un `.sln`, `.slnx` ou `.csproj`, et chaque projet son `packages.lock.json` (`RestorePackagesWithLockFile`) ; sinon le job échoue avec un message, même avec `fail-on-findings: false`. Les tests restent dans le dépôt appelant.

| | |
|---|---|
| Inputs | `working-directory` (optionnel, défaut `.`) : dossier du projet .NET (`global.json`, la solution ou le projet, les `packages.lock.json`) ; `fail-on-findings` (boolean, défaut `true`) : fait échouer le job quand `dotnet format` ou l'audit signale un problème. `false` est réservé au self-test, un appelant réel ne le passe jamais |
| Outputs | `findings` : `'true'` si `dotnet format` ou l'audit a signalé un problème, sinon `'false'` |
| Secrets | aucun |
| Permissions | `contents: read` |

Exemple (remplacer le SHA et la version par ceux de la dernière release) :

```yaml
name: ci

on:
  pull_request:

permissions: {}

jobs:
  lint-dotnet:
    permissions:
      contents: read
    uses: naqa92/ci-standards/.github/workflows/lint-dotnet.yml@be393d3d799f2022899e59a497eba9da3a304ada # v1.0.1
    with:
      working-directory: .
```

Kotlin et Java n'ont pas encore de bloc : leur lint reste un job du dépôt appelant.
