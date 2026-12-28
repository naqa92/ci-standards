{
  description = "CLI Revyl telle que RevylAI la publie, empreinte vérifiée : nixpkgs ne la fournit pas";

  inputs.nixpkgs.url = "github:NixOS/nixpkgs/nixpkgs-unstable";

  outputs = { nixpkgs, ... }:
    let
      REVYL_VERSION = "0.3.46";
      # L'asset de chaque système et le SHA-256 que publie la release.
      assets = {
        x86_64-linux = { nom = "linux-amd64"; sha256 = "e693ee29f99c414ac8b61aaa3900675be75af344d02396694006e9b895eeeca1"; };
        aarch64-linux = { nom = "linux-arm64"; sha256 = "ed68f8ce50bbd3a960479189566ad253e05f0beb8fc5e208441a7465f1000b84"; };
        x86_64-darwin = { nom = "darwin-amd64"; sha256 = "b1b507442168d9834d9cb09f84b8c141c83ac2b1d56723342bdd3215dab9c96d"; };
        aarch64-darwin = { nom = "darwin-arm64"; sha256 = "7d0e81b9a3f5b1be1b753eb877bae7c861b4bc179a966ff9bbc125ec760c75dd"; };
      };
    in
    {
      packages = builtins.mapAttrs
        (system: { nom, sha256 }:
          let pkgs = nixpkgs.legacyPackages.${system}; in {
            default = pkgs.runCommand "revyl-${REVYL_VERSION}"
              {
                src = pkgs.fetchurl {
                  url = "https://github.com/RevylAI/revyl-cli/releases/download/v${REVYL_VERSION}/revyl-${nom}";
                  inherit sha256;
                };
              } "install -Dm755 $src $out/bin/revyl";
          })
        assets;
    };
}
