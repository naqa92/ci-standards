# Preset Renovate

Dans `renovate.json`, utiliser `{"extends":["github>naqa92/ci-standards"]}`. Les règles locales qui regroupent les actions doivent exclure `!naqa92/ci-standards`.

Il fixe : `config:recommended`, les commits sémantiques, le groupe `group:allNonMajor`, l'épinglage des actions par SHA avec la version en commentaire `# vX.Y.Z`, des PR le lundi de 0 h à 5 h (`Europe/Paris`), un suivi de la version de Task (`with.version` de `go-task/setup-task`, par un `customManagers` sur `go-task/task`) avec une note de PR qui rappelle de mettre à jour `with.checksum` (règle `prBodyNotes`, PR à part « task » pour que l'ancien checksum ne bloque pas la PR groupée), un délai de 3 jours pour les patchs et les digests (épinglages d'actions) et de 7 jours pour les minors et majeures.

Les mises à jour de `naqa92/ci-standards` ont leur propre PR au même créneau hebdomadaire, sans délai et sans fusion automatique. Elles couvrent aussi un flake de ci-standards appelé par un `devbox.json` au tag de release. Pour un correctif urgent, cocher sa case dans le Dependency Dashboard du dépôt : Renovate ouvre la PR hors créneau.

Le fichier `renovate.json` de la source suit les versions de jactionlint, Gitleaks, uv et Terraform téléchargées par les workflows ou leurs actions composites. Mettre à jour leurs sommes SHA-256 dans les PR proposées par Renovate, celle de Terraform aussi dans `nix/terraform/flake.nix`.

Dans `gitops-validate.yml`, mettre à jour manuellement les versions dans les URL de téléchargement de kubectl, Helm, kube-linter et kubeconform, ainsi que leurs sommes SHA-256 dans la même PR.

Dans `tests/fixtures/lint-dotnet/vuln/Fixture.csproj`, Renovate laisse `Newtonsoft.Json` en version `12.0.1` pour que le test vérifie la détection de la vulnérabilité par NuGetAudit. Dans `tests/fixtures/lint-dotnet/below-high/Fixture.csproj`, il laisse de même `NuGet.Packaging` et `System.IdentityModel.Tokens.Jwt`, pour que le test garde ses avis low et moderate. Ces exceptions restent locales à la source.

Le délai de 3 jours sur les digests vise un tag d'action tiers déplacé vers un commit malveillant. Sa limite : avec github-tags, l'âge se mesure au `committedDate`, que l'attaquant peut antidater. Le délai ne bloque donc qu'un déplacement de tag non antidaté.

Renovate lit `default.json` sur la branche par défaut. Valider le preset résolu avant toute fusion.
