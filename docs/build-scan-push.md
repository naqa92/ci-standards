# build-scan-push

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
