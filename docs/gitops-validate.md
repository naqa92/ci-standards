# gitops-validate

Par défaut, rend le dossier choisi avec Kustomize s’il contient une kustomization, ou avec Helm s’il contient un `Chart.yaml`. Pour les manifests bruts, il lit les fichiers YAML des dossiers visibles sous le dossier choisi. kube-linter et kubeconform vérifient le même rendu avec des binaires dont la version et le SHA-256 sont épinglés. kubeconform consulte les catalogues épinglés Kubernetes et Datree CRDs, qui couvrent notamment les Applications et ApplicationSets ArgoCD. Une erreur de rendu, de lint ou de schéma, y compris un schéma absent ou indisponible, fait échouer le job.

Pour contrôler un rendu produit par un autre job du même run, publier un artefact contenant uniquement un fichier ordinaire `manifests.yaml` non vide. Déclarer ce job dans `needs` et passer sa sortie `artifact-id` (fournie par `actions/upload-artifact`) à `manifest-artifact-id`. Cette entrée attend un seul identifiant décimal positif et vaut une chaîne vide par défaut. Avec un identifiant, laisser `working-directory` à `.` et `exclude-regex` vide. kube-linter, kubeconform en mode strict et Checkov contrôlent les manifests de l’artefact.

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
