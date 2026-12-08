{
  description = "A NixOS system with finish-setup steps";

  inputs = {
    nixpkgs.url = "github:NixOS/nixpkgs/nixos-unstable";
    finish-setup.url = "github:acpuchades/finish-setup";
    finish-setup.inputs.nixpkgs.follows = "nixpkgs";
  };

  outputs =
    { nixpkgs, finish-setup, ... }:
    {
      nixosConfigurations.example = nixpkgs.lib.nixosSystem {
        system = "x86_64-linux";
        modules = [
          # On nix-darwin: finish-setup.darwinModules.default. In
          # home-manager: finish-setup.homeModules.default.
          finish-setup.nixosModules.default
          ./setup-steps.nix

          # Your configuration; these lines only make the example evaluate.
          {
            fileSystems."/" = {
              device = "/dev/disk/by-label/nixos";
              fsType = "ext4";
            };
            boot.loader.grub.device = "nodev";
            system.stateVersion = "26.05";
          }
        ];
      };
    };
}
