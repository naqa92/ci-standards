# Preset Renovate

Dans `renovate.json`, utiliser `{"extends":["github>naqa92/ci-standards"]}`. Les règles locales qui regroupent les actions doivent exclure `!naqa92/ci-standards`.

Il fixe : `config:recommended`, les commits sémantiques, le groupe `group:allNonMajor`, l'épinglage des actions par SHA avec la version en commentaire `# vX.Y.Z`, des PR le lundi de 0 h à 5 h (`Europe/Paris`), un suivi de la version de Task (`with.version` de `go-task/setup-task`, par un `customManagers` sur `go-task/task`) avec une note de PR qui rappelle de mettre à jour `with.checksum` (règle `prBodyNotes`, PR à part « task » pour que l'ancien checksum ne bloque pas la PR groupée), un délai de 3 jours pour les patchs et les digests (épinglages d'actions) et de 7 jours pour les minors et majeures.

Une PR majeure lance sa CI une fois, à son ouverture : Renovate ne la rebase ni ne la met à jour seul (`rebaseWhen: never`), même en conflit ou à la sortie d'une version suivante. Cocher sa case de rebase avant de la fusionner.

Les mises à jour de `naqa92/ci-standards` ont leur propre PR le premier lundi du mois, à la même heure, sans délai et sans fusion automatique par défaut. Elles couvrent aussi un flake de ci-standards appelé par un `devbox.json` au tag de release. Pour un correctif urgent, cocher sa case dans le Dependency Dashboard du dépôt : Renovate ouvre la PR hors créneau.

## Fusion automatique

Un dépôt dont la CI prouve ses mises à jour l'active en ajoutant le second preset, après le premier :

```json
{ "extends": ["github>naqa92/ci-standards", "github>naqa92/ci-standards:automerge"] }
```

Renovate fusionne alors les minors, les patchs et les digests, `naqa92/ci-standards` compris, quand tous les checks de la PR sont verts ; jamais une majeure. Une PR groupée n'est fusionnée que si toutes ses mises à jour le permettent : une règle locale `"automerge": false` retient donc tout son groupe, sauf si elle porte aussi son propre `groupName`.

- Renovate fusionne lui-même (`platformAutomerge: false`) : la fusion automatique de GitHub n'attend pas les tests quand aucune protection de branche ne les exige.
- Une PR non majeure n'est rebasée que sur conflit (`rebaseWhen: conflicted`), pour ne pas relancer la CI de toutes les PR à chaque fusion. Deux mises à jour fusionnées à la suite ne sont donc testées ensemble que par la CI de la branche par défaut.
- La fusion n'a lieu que dans le créneau du preset commun. Une CI qui finit après attend le créneau suivant, un mois plus tard pour `naqa92/ci-standards`.
- ci-standards appelé par un `devbox.json` garde une PR à part, « ci-standards-devbox », à fusionner à la main : Renovate ne met pas à jour `devbox.lock`.
- Un check absent ne bloque pas la fusion, et le seul check vert d'une App suffit : ne pas l'activer sur un dépôt sans CI de PR, ni là où une fusion met en production sans étape manuelle.
- Un scan Socket absent ou une alerte « Warn » ne bloquent pas non plus : appeler [socket-check](socket-check.md) dans la CI de PR.

## Maintenance de la source

Le fichier `renovate.json` de la source suit les versions de jactionlint, Gitleaks, uv et Terraform téléchargées par les workflows ou leurs actions composites. Mettre à jour leurs sommes SHA-256 dans les PR proposées par Renovate, celle de Terraform aussi dans `nix/terraform/flake.nix`.

Dans `gitops-validate.yml`, mettre à jour manuellement les versions dans les URL de téléchargement de kubectl, Helm, kube-linter et kubeconform, ainsi que leurs sommes SHA-256 dans la même PR.

Dans `tests/fixtures/lint-dotnet/vuln/Fixture.csproj`, Renovate laisse `Newtonsoft.Json` en version `12.0.1` pour que le test vérifie la détection de la vulnérabilité par NuGetAudit. Dans `tests/fixtures/lint-dotnet/below-high/Fixture.csproj`, il laisse de même `NuGet.Packaging` et `System.IdentityModel.Tokens.Jwt`, pour que le test garde ses avis low et moderate. Ces exceptions restent locales à la source.

Le délai de 3 jours sur les digests vise un tag d'action tiers déplacé vers un commit malveillant. Sa limite : avec github-tags, l'âge se mesure au `committedDate`, que l'attaquant peut antidater. Le délai ne bloque donc qu'un déplacement de tag non antidaté.

Renovate lit `default.json` et `automerge.json` sur la branche par défaut. Valider le preset résolu avant toute fusion.
