# ci-standards

Les workflows GitHub Actions et le preset Renovate de ce dépôt sont utilisables depuis des dépôts publics et privés.

## Règles d'appel

- Épingler l'appel par SHA de 40 caractères suivi de la version en commentaire : `naqa92/ci-standards/.github/workflows/<nom>.yml@<sha> # vX.Y.Z`. Renovate met à jour le SHA et le commentaire.
- Passer chaque secret par son nom dans `secrets:` ; le passage en bloc de tous les secrets est interdit.
- Le job appelant accorde au plus les permissions listées ci-dessous pour chaque workflow.

## secrets-scan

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

## lint-python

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

## lint-node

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

## lint-go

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

## lint-rust

Installe le toolchain fixé par `channel = "X.Y.Z"` dans le `rust-toolchain.toml` de l'appelant, que Renovate fait monter sans configuration (manager `rust-toolchain`). Lance ensuite `cargo fmt --all --check` et `cargo clippy --workspace --all-targets --locked -- -D warnings`, puis cargo-audit sur le `Cargo.lock`. cargo-audit est téléchargé et vérifié par SHA256, et lit les avis écartés dans le `.cargo/audit.toml` du repo. Le cache de compilation (`Swatinem/rust-cache`) n'est sauvegardé que sur `main`. Sans `Cargo.toml`, `Cargo.lock` ou `channel` en version exacte, le job échoue avec un message, même avec `fail-on-findings: false`. Les tests restent dans le dépôt appelant.

| | |
|---|---|
| Inputs | `working-directory` (optionnel, défaut `.`) : dossier du projet Rust (`Cargo.toml`, `Cargo.lock` et `rust-toolchain.toml`) ; `fail-on-findings` (boolean, défaut `true`) : fait échouer le job quand rustfmt, clippy ou l'audit signale un problème. `false` est réservé au self-test, un appelant réel ne le passe jamais |
| Outputs | `findings` : `'true'` si rustfmt, clippy ou l'audit a signalé un problème, sinon `'false'` |
| Secrets | aucun |
| Permissions | `contents: read` |

Exemple (remplacer le SHA et la version par ceux de la dernière release) :

```yaml
name: ci

on:
  pull_request:

permissions: {}

jobs:
  lint-rust:
    permissions:
      contents: read
    uses: naqa92/ci-standards/.github/workflows/lint-rust.yml@be393d3d799f2022899e59a497eba9da3a304ada # v1.0.1
    with:
      working-directory: .
```

## lint-dotnet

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

Kotlin et Java n'ont pas encore de bloc (`docs/ROADMAP.md`) : leur lint reste un job du dépôt appelant.

## version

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

## build-scan-push

Construit l'image Docker, la scanne avec Grype (vulnérabilités HIGH ou CRITICAL **corrigées** seulement : une vulnérabilité sans correctif ne bloque pas), puis la pousse sur GHCR sous les tags `<version>` et `latest`. Le push n'a lieu que sur un événement `push` sur la branche `main` de l'appelant, après un scan sans finding, avec l'image scannée (jamais reconstruite). Aucune connexion au registre de l'image de base. L'image est poussée sous `ghcr.io/<propriétaire>/<image-name>` en minuscules. Par défaut, `image-name` reprend le nom du dépôt appelant. Si plusieurs plateformes sont demandées, Grype scanne chacune et un seul finding bloque la publication de l'image multi-plateforme. La base de vulnérabilités est mise à jour avant chaque scan, qui utilise donc toujours la dernière publiée ; elle est mise en cache entre les runs, et le premier run après chaque nouvelle base est plus long.

| | |
|---|---|
| Inputs | `version` (requis) : tag de l'image, par exemple la sortie du workflow `version` ; `context` (optionnel, défaut `.`) : contexte de build ; `dockerfile` (optionnel) : chemin depuis la racine du dépôt, par défaut `Dockerfile` dans le contexte ; `image-name` (optionnel) : chemin de l’image sous le propriétaire du dépôt, sans registre ni tag ; `platforms` (optionnel) : plateformes séparées par des virgules, par défaut celle du runner ; `build-args` (optionnel) : arguments de build, un `CLE=valeur` par ligne ; `push` (boolean, défaut `true`) : `false` est réservé au self-test ; `fail-on-findings` (boolean, défaut `true`) : fait échouer le job quand le scan trouve une vulnérabilité corrigée. `false` est réservé au self-test, un appelant réel ne le passe jamais |
| Outputs | `findings` : `'true'` si le scan a trouvé une vulnérabilité HIGH ou CRITICAL corrigée, sinon `'false'` ; `artifact` : nom de l'artefact du run qui contient l'image scannée (`image.tar`, conservé un jour) ; `image-id` : identifiant Docker de cette image. `artifact` et `image-id` sont vides quand rien n'est transmis (pull request, scan en échec, `push: false`) |
| Secrets | aucun : GHCR se lit avec le jeton du job |
| Permissions | `contents: read` et `packages: write` sur le job d'appel (GitHub refuse au démarrage un job appelé qui demande plus que son appelant) |

Exemple pour deux images (remplacer le SHA et la version par ceux de la dernière release) :

```yaml
name: ci

on:
  push:
    branches: [main]
  pull_request:

permissions: {}

jobs:
  version:
    permissions:
      contents: read
    uses: naqa92/ci-standards/.github/workflows/version.yml@be393d3d799f2022899e59a497eba9da3a304ada # v1.0.1

  build-scan-push:
    needs: [version]
    strategy:
      fail-fast: false
      matrix:
        include:
          - context: services/api
            dockerfile: services/api/Dockerfile
            image-name: my-app-api
            platforms: linux/amd64,linux/arm64
          - context: services/worker
            dockerfile: services/worker/Dockerfile
            image-name: my-app-worker
            platforms: linux/amd64
    permissions:
      contents: read
      packages: write
    uses: naqa92/ci-standards/.github/workflows/build-scan-push.yml@be393d3d799f2022899e59a497eba9da3a304ada # v1.0.1
    with:
      version: ${{ needs.version.outputs.version }}
      context: ${{ matrix.context }}
      dockerfile: ${{ matrix.dockerfile }}
      image-name: ${{ matrix.image-name }}
      platforms: ${{ matrix.platforms }}
```

Un job du même run déploie l'image scannée à partir de `artifact` et `image-id`. Il teste d'abord que `artifact` n'est pas vide : avec un `name` vide, `actions/download-artifact` télécharge tous les artefacts du run. Chargée, l'image porte le tag local `build-scan-push:scan`. Avec une matrice, les sorties sont celles d'une seule de ses lignes : appeler le bloc sans matrice pour l'image à déployer. Avec une plateforme autre que `linux/amd64`, le job active d'abord le magasin d'images containerd (`docker/setup-docker-action` avec `containerd-snapshotter`), comme le job `push` du bloc : sans lui, l'identifiant diffère. Remplacer le SHA et la version de cet exemple par ceux d'une release qui expose ces sorties.

```yaml
name: ci

on:
  push:
    branches: [main]

permissions: {}

jobs:
  build-scan-push:
    permissions:
      contents: read
      packages: write
    uses: naqa92/ci-standards/.github/workflows/build-scan-push.yml@0000000000000000000000000000000000000000 # vX.Y.Z
    with:
      version: 1.0.0

  deploy:
    needs: [build-scan-push]
    if: needs.build-scan-push.outputs.artifact != ''
    runs-on: ubuntu-latest
    permissions: {}
    steps:
      - uses: actions/download-artifact@9000827ccba6bdab643e8b6fd33ac0654aef8333 # v8.0.2
        with:
          name: ${{ needs.build-scan-push.outputs.artifact }}
          path: ${{ runner.temp }}

      - name: Load the scanned image and check its ID
        env:
          EXPECTED_ID: ${{ needs.build-scan-push.outputs.image-id }}
        run: |
          docker load -i "$RUNNER_TEMP/image.tar"
          test "$(docker image inspect -f '{{.Id}}' build-scan-push:scan)" = "$EXPECTED_ID"
```

## publish-chart

Valide chaque chart avec `helm lint`, puis l’empaquette avec la version de l’application dans `version` et `appVersion`. Le lot est validé et empaqueté avant toute publication. Seul un événement `push` sur `main` de l’appelant publie les archives sous `oci://ghcr.io/<propriétaire>/charts`, sans modifier le dépôt.

| | |
|---|---|
| Inputs | `charts` (requis) : chemins des répertoires de charts depuis la racine du dépôt, un par ligne ; `version` (requis) : version SemVer de l’application ; `push` (boolean, défaut `true`) : `false` désactive la publication, comme dans le self-test |
| Secrets | aucun : la connexion à GHCR utilise le jeton du job |
| Permissions | `contents: read` et `packages: write` sur le job d’appel |

Exemple pour deux charts (remplacer le SHA et la version par ceux de la dernière release) :

```yaml
name: ci

on:
  push:
    branches: [main]
  pull_request:

permissions: {}

jobs:
  version:
    permissions:
      contents: read
    uses: naqa92/ci-standards/.github/workflows/version.yml@be393d3d799f2022899e59a497eba9da3a304ada # v1.0.1

  publish-chart:
    needs: [version]
    permissions:
      contents: read
      packages: write
    uses: naqa92/ci-standards/.github/workflows/publish-chart.yml@be393d3d799f2022899e59a497eba9da3a304ada # v1.0.1
    with:
      version: ${{ needs.version.outputs.version }}
      charts: |
        charts/api
        charts/worker
```

## release

Crée le tag `v<version>` sur le SHA construit et la release GitHub avec notes générées (`gh release create`). Le job ne tourne que sur un événement `push` sur la branche `main` de l'appelant ; il ne crée aucun commit et ne pousse rien.

| | |
|---|---|
| Inputs | `version` (requis) : version de la release, par exemple la sortie du workflow `version` |
| Secrets | aucun : la release se crée avec le jeton du job |
| Permissions | `contents: write` sur le job d'appel (GitHub refuse au démarrage un job appelé qui demande plus que son appelant) |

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
```

## update-gitops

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

## conformance

Le juge vérifie que les blocs viennent de `naqa92/ci-standards` et portent tous le SHA du workflow exécuté. Le fichier `release.txt`, développé par `export-subst` dans l’archive de l’action, confirme le commit de l’action. Le juge résout le tag auprès du dépôt public avec `git ls-remote`, car une archive téléchargée avant la release peut ignorer ce tag. Le juge vérifie aussi les blocs requis selon les fichiers de l’application, leurs dépendances, les permissions, les secrets nommés, les paramètres GitOps et les règles Renovate conservées depuis la base de la PR.

Un job qui appelle un bloc d'un autre dépôt ne déclare pas de `permissions`. Seule exception : `naqa92/infra-modules/.github/workflows/deploy-cloudflare.yml`, épinglé par SHA complet, avec au plus `contents: read` et `statuses: write`.

Chaque lockfile suivi par git, hors `fixtures/` et `node_modules/`, doit avoir le délai de 3 jours avant une nouvelle version dans la config de son gestionnaire. Renovate l'applique à ses PR ; ce réglage couvre les installations et les mises à jour faites à la main.

| Lockfile | Fichier | Réglage |
|---|---|---|
| `package-lock.json` | `.npmrc` du même dossier | `min-release-age=3` |
| `pnpm-lock.yaml` | `pnpm-workspace.yaml` du même dossier | `minimumReleaseAge: 4320` |
| `yarn.lock` | `.yarnrc.yml` du dossier ou d'un parent | `npmMinimalAgeGate: 3d` |
| `bun.lock` | `bunfig.toml` du même dossier, section `[install]` | `minimumReleaseAge = 259200` |
| `uv.lock` | `pyproject.toml`, section `[tool.uv]`, ou `uv.toml` du même dossier | `exclude-newer = "3 days"` |
| `Cargo.lock` | `.cargo/config.toml` du dossier ou d'un parent, section `[registry]` | `global-min-publish-age = "3 days"` |

Chaque outil d'un `devbox.lock` suivi par git doit être fourni compilé par `cache.nixos.org` pour Linux x86-64 : sinon chaque job sans cache le compile (Terraform : 10 minutes). Le juge interroge le cache pour chaque chemin du lock. Un flake (`github:`, `path:`) ou un paquet `runx:` n'a pas de chemin dans le lock et n'est pas jugé : à l'auteur de vérifier qu'il télécharge un binaire. Correction d'un refus : une autre version de l'outil présente dans le cache, ou un flake qui télécharge le binaire officiel, comme [celui de Terraform](#outils-devbox).

Le juge contrôle chaque appel à `update-gitops`, y compris quand le job est renommé ou qu'un workflow existant est migré. Il attend les deux secrets de la GitHub App, une dépendance à `release`, la clé `.spec.image` et l'image `ghcr.io/<propriétaire>/<repo>` en minuscules d'après `origin`.

Pour Helm, le juge accepte `.image.tag` ou le même chemin sous une clé de sous-chart dans un fichier `values.yaml` ou `values.yml`. Passe dans `image` la référence GHCR sans tag du build, déterminée par le propriétaire et le nom du dépôt ou le paramètre statique `image-name`. Le build, la release et la mise à jour prennent la même version dans `checks`. Avant toute écriture, le workflow compare cette image à `repository`, précédé de `registry` si présent. Il ne change que le tag existant. Une divergence bloque la mise à jour. Pour une ressource `App`, conserve `.spec.image` et l’image complète du dépôt appelant.

| | |
|---|---|
| Inputs | `working-directory` (optionnel, défaut `.`) : dossier de l'app ; `fail-on-findings` (boolean, défaut `true`) : fait échouer le job quand un écart est trouvé ; `check-release` (boolean, défaut `true`) : vérifie le tag contre le dépôt ci-standards. `false` est réservé au self-test pour l'un comme pour l'autre : hors de `naqa92/ci-standards`, le job échoue dès qu'il est passé |
| Outputs | `findings` : `'true'` si un juge a refusé l'app, sinon `'false'` |
| Secrets | aucun |
| Permissions | `contents: read` |

Exemple (remplacer le SHA et la version par ceux de la dernière release) :

```yaml
name: ci

on:
  pull_request:

permissions: {}

jobs:
  conformance:
    permissions:
      contents: read
    uses: naqa92/ci-standards/.github/workflows/conformance.yml@be393d3d799f2022899e59a497eba9da3a304ada # v1.0.1
```

## checks

Exécute le scan de l'historique Git, le calcul de version, la conformité et le lint choisi dans un seul job avec un checkout complet. Un échec d'installation du lint fait échouer le job et préserve les sorties de version et de conformité. Chaque workflow autonome reste utilisable.

| | |
|---|---|
| Inputs | `language` (`python` par défaut, `node`, `go`, `rust`, `dotnet` ou chaîne vide sans lint), `working-directory` (dossier de l'app pour le lint et la conformité, défaut `.`), `manifest` (chemin TOML ou JSON depuis la racine du checkout, défaut `pyproject.toml`, chaîne vide pour ignorer le calcul), `tag-prefix` (défaut `v`), `audit-ignore` (identifiants d'avis Python séparés par des espaces), `fail-on-findings` et `check-release` (booléens, défaut `true`, réservés au self-test et à omettre dans les appels d'app même avec la valeur `true`) |
| Outputs | `secrets-findings`, `lint-findings` et `conformance-findings` valent `'true'` ou `'false'` pour chaque contrôle exécuté. `version` donne la prochaine version. Les sorties du lint et du calcul de version sont vides quand les étapes correspondantes sont ignorées. |
| Secrets | aucun |
| Permissions | `contents: read` |

Exemple Node (remplacer le SHA et la version par ceux de la dernière release) :

```yaml
name: ci

on:
  pull_request:

permissions: {}

jobs:
  checks:
    permissions:
      contents: read
    uses: naqa92/ci-standards/.github/workflows/checks.yml@be393d3d799f2022899e59a497eba9da3a304ada # v1.0.1
    with:
      language: node
      manifest: package.json
```

Un job qui consomme la version ajoute `needs: checks` et lit `${{ needs.checks.outputs.version }}`.

## terraform-check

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

## gitops-validate

Rend le dossier choisi avec Kustomize s’il contient une kustomization, ou avec Helm s’il contient un `Chart.yaml`. Pour les manifests bruts, il lit les fichiers YAML des dossiers visibles sous le dossier choisi. kube-linter et kubeconform vérifient le même rendu avec des binaires dont la version et le SHA-256 sont épinglés. kubeconform consulte les catalogues épinglés Kubernetes et Datree CRDs, qui couvrent notamment les Applications et ApplicationSets ArgoCD. Une erreur de rendu, de lint ou de schéma, y compris un schéma absent ou indisponible, fait échouer le job.

Le workflow et son rejeu utilisent les mêmes binaires `kubectl` et `helm`, avec version et SHA-256 épinglés. Si Helm signale une dépendance manquante et que le chart contient un `Chart.lock`, le bloc lance `helm dependency build --skip-refresh` avant le rendu et vérifie que le verrou est resté identique. Cela permet de partir d’un checkout frais pour un sous-chart local. Les dépendances déjà embarquées dans `charts/` restent utilisables. Le bloc ne configure aucun dépôt Helm HTTP.

Pour les manifests bruts, `exclude-regex` écarte les chemins qui correspondent à une expression régulière étendue POSIX, relatifs à `working-directory`. Sans filtre, tous les YAML visibles sont lus. Une expression invalide ou une sélection vide fait échouer le rendu. Le filtre ne s’applique ni à Helm ni à Kustomize.

Lorsqu’aucun catalogue ne fournit le schéma, kubeconform cherche dans `.github/kubeconform/<groupe>/<kind en minuscules>_<version>.json` à la racine du dépôt appelant. Par exemple, pour `apiVersion: example.org/v1` et `kind: Widget`, fournir `.github/kubeconform/example.org/widget_v1.json`. Les schémas des catalogues gardent la priorité.

kube-linter lit la configuration `.kube-linter.yaml` à la racine du dépôt appelant. En son absence, il applique ses contrôles par défaut avec six exclusions : `no-read-only-root-fs`, `run-as-non-root`, `no-liveness-probe`, `no-readiness-probe`, `unset-cpu-requirements` et `unset-memory-requirements`.

Checkov scanne les manifests rendus avec le framework Kubernetes et journalise les identifiants des contrôles en échec et les ressources concernées. Il partage la version et le verrou de dépendances de `terraform-check`. L’action d’installation les lit dans la source publique au SHA du workflow appelé, y compris si l’appel vient d’un autre dépôt. Le scan tourne localement sur le runner, sans téléversement de résultats. Un échec d’installation, d’exécution ou d’analyse de Checkov fait échouer le job.

Checkov 3.4.15 rejette les accolades dans les champs `name`. Pour les ApplicationSets, la copie de scan remplace les délimiteurs `{{…}}` par `((…))` dans `spec.template.metadata.name` et `spec.template.spec.destination.name`. kube-linter et kubeconform lisent le rendu original. Le contournement reste nécessaire tant que Checkov ne scanne pas directement les ApplicationSets avec ces deux noms templatisés et les ressources voisines.

| | |
|---|---|
| Inputs | `working-directory` (optionnel, défaut `.`) indique le dossier à rendre, relatif à la racine du dépôt. `fail-on-findings` (booléen, défaut `false`) fait échouer le job en cas de constat Checkov quand il vaut `true`. |
| Outputs | `findings` vaut `'true'` si Checkov remonte un constat, ou `'false'` si le scan aboutit sans constat. |
| Secrets | aucun |
| Permissions | `contents: read` |

Remplacer le SHA et la version de cet exemple par ceux d’une release qui contient le bloc.

```yaml
name: ci

on:
  pull_request:
  push:
    branches: [main]
  workflow_dispatch:

permissions: {}

jobs:
  gitops-validate:
    permissions:
      contents: read
    uses: naqa92/ci-standards/.github/workflows/gitops-validate.yml@0000000000000000000000000000000000000000 # vX.Y.Z
    with:
      working-directory: manifests
      exclude-regex: '(^|/)values[.]ya?ml$'
```

## argocd-diff-preview

Sur une PR issue du même dépôt, compare le commit de base au merge proposé par GitHub avec argocd-diff-preview v0.2.20 épinglé par digest. Un job en lecture seule rend le diff. Avant de créer ou de mettre à jour le commentaire du bot, le second job vérifie que le rendu correspond à la tête courante de la PR.

Le rendu utilise le chart Argo CD `10.20.12` par défaut et récupère Redis depuis `docker.io/library/redis` avec le tag fourni par ce chart. Pour reproduire le moteur du cluster, passer sa version exacte de chart au format `X.Y.Z` dans `argocd-chart-version`. Les deux révisions utilisent le même moteur. L’expression régulière optionnelle `diff-ignore` indique les lignes à ignorer dans le diff. Par défaut, le bloc ne filtre aucune ligne.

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

## Outils Devbox

`cache.nixos.org` ne fournit pas Terraform compilé, à cause de sa licence. Le flake `nix/terraform` installe le binaire publié par HashiCorp, somme SHA-256 vérifiée, à la même version que `terraform-check`. Dans `devbox.json`, à la place de `terraform@<version>` (Linux x86-64 seulement) :

```json
"github:naqa92/ci-standards/<tag ou SHA>?dir=nix/terraform"
```

Renovate suit la référence quand c'est un tag de release.

Entrées de `jetify-com/devbox-install-action` dans un job :

| Entrée | Valeur | Raison |
|---|---|---|
| `devbox-version`, `sha256-checksum` | toujours, la même version que le poste | sans elles, l'action prend la dernière version. La somme n'est vérifiée qu'au téléchargement, pas quand le CLI vient du cache |
| `enable-cache` | absente | restaurer le store Nix prend autant de temps que télécharger des paquets compilés (46 s contre 40 à 50 s) et occupe plus de 1 Go du quota de cache par lock et par branche |
| `refresh-cli` | absente, `true` pour un job qui ne doit rien lire du cache | le cache du CLI (8 Mo) évite un téléchargement |
| `disable-nix-access-token` | `true` pour un job aux permissions d'écriture | sinon le jeton du job est écrit dans `~/.config/nix/nix.conf` ; il ne sert qu'à la limite d'appels à l'API GitHub des flakes |

## Preset Renovate

Dans `renovate.json`, utiliser `{"extends":["github>naqa92/ci-standards"]}`. Les règles locales qui regroupent les actions doivent exclure `!naqa92/ci-standards`.

Il fixe : `config:recommended`, les commits sémantiques, le groupe `group:allNonMajor`, l'épinglage des actions par SHA avec la version en commentaire `# vX.Y.Z`, des PR le lundi de 0 h à 5 h (`Europe/Paris`), un suivi de la version de Task (`with.version` de `go-task/setup-task`, par un `customManagers` sur `go-task/task`) avec une note de PR qui rappelle de mettre à jour `with.checksum` (règle `prBodyNotes`, PR à part « task » pour que l'ancien checksum ne bloque pas la PR groupée), un délai de 3 jours pour les patchs et les digests (épinglages d'actions) et de 7 jours pour les minors et majeures.

Les mises à jour de `naqa92/ci-standards` ont leur propre PR au même créneau hebdomadaire, sans délai et sans fusion automatique. Elles couvrent aussi un flake de ci-standards appelé par un `devbox.json` au tag de release. Pour un correctif urgent, cocher sa case dans le Dependency Dashboard du dépôt : Renovate ouvre la PR hors créneau.

Le fichier `renovate.json` de la source suit les versions de jactionlint, Gitleaks, uv et Terraform téléchargées par les workflows ou leurs actions composites. Mettre à jour leurs sommes SHA-256 dans les PR proposées par Renovate, celle de Terraform aussi dans `nix/terraform/flake.nix`.

Dans `gitops-validate.yml`, mettre à jour manuellement les versions dans les URL de téléchargement de kubectl, Helm, kube-linter et kubeconform, ainsi que leurs sommes SHA-256 dans la même PR.

Dans `tests/fixtures/lint-dotnet/vuln/Fixture.csproj`, Renovate laisse `Newtonsoft.Json` en version `12.0.1` pour que le test vérifie la détection de la vulnérabilité par NuGetAudit. Dans `tests/fixtures/lint-dotnet/below-high/Fixture.csproj`, il laisse de même `NuGet.Packaging` et `System.IdentityModel.Tokens.Jwt`, pour que le test garde ses avis low et moderate. Ces exceptions restent locales à la source.

Le délai de 3 jours sur les digests vise un tag d'action tiers déplacé vers un commit malveillant. Sa limite : avec github-tags, l'âge se mesure au `committedDate`, que l'attaquant peut antidater. Le délai ne bloque donc qu'un déplacement de tag non antidaté.

Renovate lit `default.json` sur la branche par défaut. Valider le preset résolu avant toute fusion.

## Développement

`devbox run -- scripts/lint.sh` lance jactionlint (`--profile correctness`), zizmor et le validateur Renovate (`default.json`, `renovate.json`) sur le repo ; la CI de PR (`lint.yml`) lance le même point d'entrée, puis les tests `tests/static/*.sh` et `tests/renovate/preset-resolved.sh`. `devbox run -- bash scripts/static-tests.sh` lance les tests `tests/static/*.sh` en local ; `.test-suite.json` déclare ces mêmes scripts (sauf `lib.sh`) et `tests/terraform/*.sh` comme tests des mutants, lancés chacun par `devbox run -- bash`. Les autres tests qui demandent Docker ou le réseau (`tests/build-scan-push/`, `tests/checks/`, `tests/lint-node/`, `tests/lint-python/`, `tests/renovate/`, `tests/terraform/`) se lancent en local. Le self-test, un workflow par bloc (`self-test-<bloc>.yml`), appelle son reusable workflow par `uses: $/.github/workflows/<nom>.yml` sur des fixtures. Sur une PR du dépôt officiel, le self-test de `argocd-diff-preview` publie puis met à jour un commentaire de diff synthétique. Un self-test ne se déclenche (PR, push de `main`) que si son bloc, ses fixtures, son propre fichier ou un fichier que le bloc lit changent (filtre `paths`, contrôlé par `tests/static/self-test-paths.sh`), et un nouveau push de PR annule le run en cours (`concurrency`). Un fichier lu par un bloc hors de ses dossiers s'ajoute à ses `paths` ; la branche `fixtures/secrets-leak` se construit avec `tests/fixtures/secrets/build-leak-branch.sh`.

Les jobs de maintenance et les dérogations de test de `checks` et `conformance` sont réservés à `naqa92/ci-standards`.

## Release

Après les autotests du commit de `main`, créer une release SemVer sur ce SHA. Utiliser un tag complet et immuable.

```sh
tag=vX.Y.Z
sha=$(git rev-parse HEAD)
gh release create "$tag" --target "$sha" --generate-notes
archive=$(mktemp)
gh api "repos/naqa92/ci-standards/tarball/$sha" |
  tar -xzO --wildcards '*/.github/actions/conformance/release.txt' >"$archive"
devbox run -- bash .github/actions/conformance/check-release.sh "$archive" "$tag" "$sha"
rm "$archive"
```

Majeur quand un input ou un secret disparaît, change de nom ou de sens, ou quand l'appelant doit modifier son appel ; mineur pour un ajout compatible ; patch pour un correctif. Renovate propose ensuite la PR « ci-standards » dans chaque repo appelant.
