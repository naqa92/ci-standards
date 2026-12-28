{
  description = "Terraform tel que HashiCorp le publie : cache.nixos.org ne le fournit pas compilé (licence BUSL)";

  inputs.nixpkgs.url = "github:NixOS/nixpkgs/nixpkgs-unstable";

  outputs = { nixpkgs, ... }:
    let
      TERRAFORM_VERSION = "1.17.3";
      TERRAFORM_SHA256 = "c020da3e2b9e6ab1484119034bfe4233aa2b1669fc10e2455edded020ccd0510";
      TERRAFORM_SHA256_ARM64 = "f776c79bfd8ab9c2ddef36a2a2c27b8b44f9cd0ab56f7e6ce1e39e5884a985db";
      terraform = system: arch: sha256:
        let pkgs = nixpkgs.legacyPackages.${system}; in
        pkgs.runCommand "terraform-${TERRAFORM_VERSION}"
          {
            src = pkgs.fetchurl {
              url = "https://releases.hashicorp.com/terraform/${TERRAFORM_VERSION}/terraform_${TERRAFORM_VERSION}_linux_${arch}.zip";
              inherit sha256;
            };
            nativeBuildInputs = [ pkgs.unzip ];
          } "unzip -q $src terraform && install -Dm755 terraform $out/bin/terraform";
    in
    {
      packages.x86_64-linux.default = terraform "x86_64-linux" "amd64" TERRAFORM_SHA256;
      packages.aarch64-linux.default = terraform "aarch64-linux" "arm64" TERRAFORM_SHA256_ARM64;
    };
}
