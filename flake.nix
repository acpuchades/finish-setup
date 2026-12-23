{
  description = "Declare the setup steps a rebuild cannot do alone, each a check and a run, and walk through the pending ones after a switch";

  # Only the tests and the formatter use it: the modules take the importing
  # system's pkgs.
  inputs.nixpkgs.url = "github:NixOS/nixpkgs/nixos-unstable";

  outputs =
    { self, nixpkgs }:
    let
      inherit (nixpkgs) lib;
      systems = [
        "x86_64-linux"
        "aarch64-linux"
        "x86_64-darwin"
        "aarch64-darwin"
      ];
      forAll = f: lib.genAttrs systems (system: f nixpkgs.legacyPackages.${system});
    in
    {
      nixosModules.default = ./modules/system.nix;
      darwinModules.default = ./modules/system.nix;
      homeModules.default = ./modules/home.nix;
      # The name older home-manager configurations look for.
      homeManagerModules.default = ./modules/home.nix;

      lib = {
        # The step type: `mkStepType { inherit lib; }`, for a module that
        # builds steps of its own (a function returning one).
        mkStepType = import ./nix/step.nix;
        # The command from steps, without a module: `mkCommand { inherit lib
        # pkgs; } { groups = [ { user; steps; } ]; }`.
        mkCommand = import ./nix/command.nix;
        # The check helpers: `mkChecks { inherit lib pkgs; }` (in the
        # modules: `config.lib.finish-setup.checks`).
        mkChecks = import ./nix/checks.nix;
        # Ready-made actions: `mkActions { inherit lib pkgs; }` (in the
        # modules: `config.lib.finish-setup.actions`).
        mkActions = import ./nix/actions.nix;
        # A step for a secret file: `mkSecret { inherit lib; } { description;
        # file; }` (in the modules: `config.lib.finish-setup.secret`).
        mkSecret = import ./nix/secrets.nix;
        # A step to back up a key made on the machine: `mkBackup { inherit
        # lib pkgs; stateDir; } { description; file; where; }` (in the
        # modules: `config.lib.finish-setup.backup`).
        mkBackup = import ./nix/backup.nix;
      };

      templates.default = {
        path = ./templates/default;
        description = "A NixOS system with example finish-setup steps";
      };

      formatter = forAll (pkgs: pkgs.nixfmt-tree);

      checks = forAll (
        pkgs:
        let
          mkCommand = import ./nix/command.nix { inherit lib pkgs; };
        in
        {
          ui = import ./tests/ui.nix {
            inherit pkgs mkCommand;
            actions = import ./nix/actions.nix { inherit lib pkgs; };
          };
          helpers = import ./tests/checks.nix {
            inherit pkgs;
            checks = import ./nix/checks.nix { inherit lib pkgs; };
            actions = import ./nix/actions.nix { inherit lib pkgs; };
          };
          detect = pkgs.runCommand "finish-setup-detect" { } (
            lib.concatStrings (
              lib.mapAttrsToList
                (
                  name: c:
                  lib.throwIf (lib.head c != lib.last c) "${name}: got \"${lib.head c}\", not \"${lib.last c}\""
                    "echo ${lib.escapeShellArg "ok: ${name}"}\n"
                )
                (import ./tests/detect.nix {
                  inherit pkgs;
                  module = self.nixosModules.default;
                }).cases
            )
            + "touch $out"
          );
          shellcheck = pkgs.runCommand "finish-setup-shellcheck" { } ''
            ${pkgs.shellcheck}/bin/shellcheck -s bash ${./finish-setup.sh} ${./finish-setup-actions.sh}
            touch $out
          '';
        }
        // lib.optionalAttrs pkgs.stdenv.hostPlatform.isLinux {
          nixos = import ./tests/nixos.nix {
            inherit pkgs;
            module = self.nixosModules.default;
          };
        }
      );
    };
}
