{
  description = "NixOS infrastructure";

  inputs = {
    nixpkgs.url = "git+https://github.com/NixOS/nixpkgs?ref=master&shallow=1";

    disko = {
      url = "git+https://github.com/nix-community/disko?ref=refs/tags/v1.13.0&shallow=1";
      inputs.nixpkgs.follows = "nixpkgs";
    };
  };

  outputs = { nixpkgs, disko, ... }: {
    nixosConfigurations = {
      ovh = nixpkgs.lib.nixosSystem {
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
