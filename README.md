# ci-standards

Les workflows GitHub Actions et le preset Renovate de ce dépôt sont utilisables depuis des dépôts publics et privés.

**Documentation : https://naqa92.github.io/ci-standards/**

## Règles d'appel

<!-- --8<-- [start:regles] -->
- Épingler l'appel par SHA de 40 caractères suivi de la version en commentaire : `naqa92/ci-standards/.github/workflows/<nom>.yml@<sha> # vX.Y.Z`. Renovate met à jour le SHA et le commentaire.
- Passer chaque secret par son nom dans `secrets:` ; le passage en bloc de tous les secrets est interdit.
- Le job appelant accorde au plus les permissions listées dans la page de chaque workflow.
<!-- --8<-- [end:regles] -->

## Blocs

| Bloc | Rôle |
|---|---|
| [checks](docs/checks.md) | Secrets, version, conformité et lint dans un seul job |
| [secrets-scan](docs/secrets-scan.md) | Scan gitleaks de l'historique Git |
| [lint-python](docs/lint-python.md) | Lint Python |
| [lint-node](docs/lint-node.md) | Lint Node |
| [lint-go](docs/lint-go.md) | Lint Go |
| [lint-rust](docs/lint-rust.md) | Lint Rust |
| [lint-dotnet](docs/lint-dotnet.md) | Lint C# |
| [conformance](docs/conformance.md) | Conformité de la CI d'une application aux blocs centraux |
| [socket-check](docs/socket-check.md) | Scan Socket réussi et sans alerte ouverte sur les PR Renovate |
| [version](docs/version.md) | Calcul de la prochaine version |
| [build-scan-push](docs/build-scan-push.md) | Build, scan Grype et publication GHCR des images |
| [publish-chart](docs/publish-chart.md) | Validation et publication OCI des charts Helm |
| [release](docs/release.md) | Tag et release GitHub |
| [update-gitops](docs/update-gitops.md) | PR de montée d'image sur le dépôt GitOps |
| [terraform-check](docs/terraform-check.md) | Format, validation et scan Checkov, sans identifiant |
| [gitops-validate](docs/gitops-validate.md) | Rendu, lint, schémas et scan des manifests |
| [argocd-diff-preview](docs/argocd-diff-preview.md) | Diff Argo CD en commentaire de PR |

Voir aussi : [outils Devbox](docs/outils-devbox.md), [preset Renovate](docs/preset-renovate.md), [développement et release](docs/developpement.md).
