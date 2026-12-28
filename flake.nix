{
  description = "NixOS infrastructure";

  inputs = {
    nixpkgs.url = "git+https://github.com/NixOS/nixpkgs?ref=master&shallow=1";

    disko = {
      url = "git+https://github.com/nix-community/disko?ref=refs/tags/v1.13.0&shallow=1";
      inputs.nixpkgs.follows = "nixpkgs";
    };

    i915 = {
      url = "github:strongtz/i915-sriov-dkms/2026.11.26";
      inputs.nixpkgs.follows = "nixpkgs";
    };

    personalPkgs.url = "github:dsoyet/nixpkgs";
  };

  outputs =
    {
      nixpkgs,
      disko,
      personalPkgs,
      i915,
      self,
      ...
    }:
    {
      checks.x86_64-linux = import ./tests/checks.nix self.nixosConfigurations;
      formatter.x86_64-linux = nixpkgs.legacyPackages.x86_64-linux.nixfmt;
      nixosConfigurations = {
        intel-13500h = nixpkgs.lib.nixosSystem {
          modules = [
            i915.nixosModules.default
            ./hosts/intel-13500h.nix
          ];
        };

        amd-7945hx = nixpkgs.lib.nixosSystem {
          modules = [ ./hosts/amd-7945hx.nix ];
        };

        ovh = nixpkgs.lib.nixosSystem {
          specialArgs = { inherit personalPkgs; };
          modules = [
            disko.nixosModules.disko
            ./ovh.nix
          ];
        };

        aliyun = nixpkgs.lib.nixosSystem {
          modules = [
            disko.nixosModules.disko
            ./aliyun.nix
          ];
        };
      };
    };
}
