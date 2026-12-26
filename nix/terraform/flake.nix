{
  description = "Terraform tel que HashiCorp le publie : cache.nixos.org ne le fournit pas compilé (licence BUSL)";

  inputs.nixpkgs.url = "github:NixOS/nixpkgs/nixpkgs-unstable";

  outputs = { nixpkgs, ... }:
    let
      TERRAFORM_VERSION = "1.17.3";
      TERRAFORM_SHA256 = "c020da3e2b9e6ab1484119034bfe4233aa2b1669fc10e2455edded020ccd0510";
      pkgs = nixpkgs.legacyPackages.x86_64-linux;
    in
    {
      packages.x86_64-linux.default = pkgs.runCommand "terraform-${TERRAFORM_VERSION}"
        {
          src = pkgs.fetchurl {
            url = "https://releases.hashicorp.com/terraform/${TERRAFORM_VERSION}/terraform_${TERRAFORM_VERSION}_linux_amd64.zip";
            sha256 = TERRAFORM_SHA256;
          };
          nativeBuildInputs = [ pkgs.unzip ];
        } "unzip -q $src terraform && install -Dm755 terraform $out/bin/terraform";
    };
}
