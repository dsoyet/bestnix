{
  description = "NixOS infrastructure";

  inputs = {
    nixpkgs.url = "git+https://github.com/NixOS/nixpkgs?ref=master&shallow=1";

    disko = {
      url = "git+https://github.com/nix-community/disko?ref=refs/tags/v1.13.0&shallow=1";
      inputs.nixpkgs.follows = "nixpkgs";
    };

    personalPkgs.url = "git+https://github.com/dsoyet/nixpkgs?ref=main&shallow=1";
  };

  outputs = { nixpkgs, disko, personalPkgs, ... }: {
    nixosConfigurations = {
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
