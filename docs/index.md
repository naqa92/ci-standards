# ci-standards

Les workflows GitHub Actions et le preset Renovate de ce dépôt sont utilisables depuis des dépôts publics et privés.

Ce site décrit la branche `main`. Pour une version épinglée, lire `docs/` au tag correspondant.

## Règles d'appel

--8<-- "README.md:regles"

## Choisir ses blocs

- **Application** : [checks](checks.md) regroupe le scan de secrets, la version, la conformité et le lint dans un seul job. Chaque contrôle existe aussi en bloc autonome.
- **Image Docker** : [version](version.md), [build-scan-push](build-scan-push.md), puis [release](release.md).
- **Charts Helm** : [publish-chart](publish-chart.md), à la version de l'application.
- **Déploiement GitOps** : [update-gitops](update-gitops.md) après la release.
- **Dépôt Terraform** : [terraform-check](terraform-check.md).
- **Dépôt GitOps** : [gitops-validate](gitops-validate.md) et [argocd-diff-preview](argocd-diff-preview.md).
