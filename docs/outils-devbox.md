# Outils Devbox

`cache.nixos.org` ne fournit pas Terraform compilé, à cause de sa licence. Le flake `nix/terraform` installe le binaire publié par HashiCorp, somme SHA-256 vérifiée, à la même version que `terraform-check`. Dans `devbox.json`, à la place de `terraform@<version>` (Linux, x86-64 et ARM64) :

```json
"github:naqa92/ci-standards/<tag ou SHA>?dir=nix/terraform"
```

Renovate suit la référence quand c'est un tag de release.

Le flake `nix/revyl` (`?dir=nix/revyl`) installe de même la CLI `revyl` depuis sa release GitHub, sommes vérifiées, pour Linux et macOS. Sa version ne se monte qu'à la main, avec les quatre sommes.

Entrées de `jetify-com/devbox-install-action` dans un job :

| Entrée | Valeur | Raison |
|---|---|---|
| `devbox-version`, `sha256-checksum` | toujours, la même version que le poste | sans elles, l'action prend la dernière version. La somme n'est vérifiée qu'au téléchargement, pas quand le CLI vient du cache |
| `enable-cache` | absente | restaurer le store Nix prend autant de temps que télécharger des paquets compilés (46 s contre 40 à 50 s) et occupe plus de 1 Go du quota de cache par lock et par branche |
| `refresh-cli` | absente, `true` pour un job qui ne doit rien lire du cache | le cache du CLI (8 Mo) évite un téléchargement |
| `disable-nix-access-token` | `true` pour un job aux permissions d'écriture | sinon le jeton du job est écrit dans `~/.config/nix/nix.conf` ; il ne sert qu'à la limite d'appels à l'API GitHub des flakes |
