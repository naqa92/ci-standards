# conformance

Le juge vérifie que les blocs viennent de `naqa92/ci-standards` et portent tous le SHA du workflow exécuté. Le fichier `release.txt`, développé par `export-subst` dans l’archive de l’action, confirme le commit de l’action. Le juge résout le tag auprès du dépôt public avec `git ls-remote`, car une archive téléchargée avant la release peut ignorer ce tag. Le juge vérifie aussi les blocs requis selon les fichiers de l’application, leurs dépendances, les permissions, les secrets nommés, les paramètres GitOps et les règles Renovate conservées depuis la base de la PR. `extends` porte le preset commun, suivi au plus de celui de [fusion automatique](preset-renovate.md#fusion-automatique).

Un job qui appelle un bloc d'un autre dépôt ne déclare pas de `permissions`. Seule exception : `naqa92/infra-modules/.github/workflows/deploy-cloudflare.yml`, épinglé par SHA complet, avec au plus `contents: read` et `statuses: write`.

Un job qui lance `task test` ne fige pas un runner `ubuntu-*` : il porte `runs-on: ${{ vars.CI_RUNNER || 'ubuntu-latest' }}` ([Choisir le runner](index.md#choisir-le-runner)). Un runner macOS et les jobs de déploiement ne sont pas concernés.

Deux garde-fous évitent de payer des minutes pour rien, dans tous les fichiers de `.github/workflows/` :

- chaque job local porte `timeout-minutes` : sans lui, GitHub laisse tourner un job bloqué 6 heures ;
- chaque workflow lancé sur `pull_request` porte `concurrency` avec `cancel-in-progress` : un nouveau commit annule le run du précédent. L'expression `${{ github.event_name == 'pull_request' }}` garde les runs de la branche par défaut. Un workflow dont chaque job règle sa propre `concurrency`, avec annulation ou file d'attente (`queue`), est admis : un déploiement avec état ne se coupe pas en cours.

Chaque lockfile suivi par git, hors `fixtures/` et `node_modules/`, doit avoir le délai de 3 jours avant une nouvelle version dans la config de son gestionnaire. Renovate l'applique à ses PR ; ce réglage couvre les installations et les mises à jour faites à la main.

| Lockfile | Fichier | Réglage |
|---|---|---|
| `package-lock.json` | `.npmrc` du même dossier | `min-release-age=3` |
| `pnpm-lock.yaml` | `pnpm-workspace.yaml` du même dossier | `minimumReleaseAge: 4320` |
| `yarn.lock` | `.yarnrc.yml` du dossier ou d'un parent | `npmMinimalAgeGate: 3d` |
| `bun.lock` | `bunfig.toml` du même dossier, section `[install]` | `minimumReleaseAge = 259200` |
| `uv.lock` | `pyproject.toml`, section `[tool.uv]`, ou `uv.toml` du même dossier | `exclude-newer = "3 days"` |
| `Cargo.lock` | `.cargo/config.toml` du dossier ou d'un parent, section `[registry]` | `global-min-publish-age = "3 days"` |

Chaque outil d'un `devbox.lock` suivi par git doit être fourni compilé par `cache.nixos.org` pour Linux x86-64 : sinon chaque job sans cache le compile (Terraform : 10 minutes). Le juge interroge le cache pour chaque chemin du lock. Un flake (`github:`, `path:`) ou un paquet `runx:` n'a pas de chemin dans le lock et n'est pas jugé : à l'auteur de vérifier qu'il télécharge un binaire. Correction d'un refus : une autre version de l'outil présente dans le cache, ou un flake qui télécharge le binaire officiel, comme [celui de Terraform](outils-devbox.md).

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
