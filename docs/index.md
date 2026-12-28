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

## Choisir le runner

Chaque bloc tourne sur le runner nommé par la variable `CI_RUNNER` du dépôt appelant (ou de son organisation), et sur `ubuntu-latest` ou `ubuntu-slim` quand elle est absente. Le même aiguillage vaut pour les jobs propres au dépôt :

```yaml
runs-on: ${{ vars.CI_RUNNER || 'ubuntu-latest' }}
```

Un runner auto-hébergé qui construit pour plusieurs architectures fournit un démon Docker au stockage d'images containerd (défaut d'une installation neuve de Docker 29) ; sur les runners de GitHub, [build-scan-push](build-scan-push.md) l'active lui-même.

Ne pas poser `CI_RUNNER` sur un dépôt public avec un runner auto-hébergé : une PR venue d'un fork y exécuterait son code.
