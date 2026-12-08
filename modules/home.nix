# The home-manager module (homeModules.default): a user's own steps, run as
# that user. Under a NixOS or nix-darwin system that imports the system
# module, that system's `finish-setup` runs them (as root: every user's; as
# the user: their own). On its own (standalone home-manager, or a system
# without the module), it installs a `finish-setup` of the user's steps and
# lists the pending ones after each switch.
{
  config,
  lib,
  options,
  pkgs,
  osConfig ? null,
  ...
}:

let
  cfg = config.finish-setup;
  standalone = osConfig == null || !(osConfig ? finish-setup);
  command = import ../nix/command.nix { inherit lib pkgs; } {
    groups = [
      {
        user = config.home.username;
        inherit (cfg) steps sources;
      }
    ];
  };
in
{
  options.finish-setup = {
    steps = lib.mkOption {
      type = lib.types.attrsOf (import ../nix/step.nix { inherit lib; });
      default = { };
      description = ''
        This user's setup steps (a login, an approval in a settings app):
        each a `check` that says whether it is needed and the `run` that
        does it, as this user.
      '';
    };

    afterSwitch = lib.mkOption {
      type = lib.types.enum [
        "list"
        "none"
      ];
      default = "list";
      description = ''
        Standalone only: whether a `home-manager switch` lists the pending
        steps at its end (`finish-setup` then does them). Under a system
        with the system module, its own `finish-setup.afterSwitch` decides.
      '';
    };

    # Where each step is defined, for the system's `finish-setup` to show.
    sources = lib.mkOption {
      type = lib.types.attrsOf lib.types.str;
      internal = true;
      readOnly = true;
      default = import ../nix/sources.nix { inherit lib; } options.finish-setup.steps;
    };
  };

  config = lib.mkMerge [
    # Helpers for a step's check (../nix/checks.nix).
    { lib.finish-setup.checks = import ../nix/checks.nix { inherit lib pkgs; }; }

    (lib.mkIf (standalone && cfg.steps != { }) {
      home.packages = [ command ];
      home.activation.finish-setup = lib.mkIf (cfg.afterSwitch == "list") (
        lib.hm.dag.entryAfter [ "writeBoundary" ] ''
          ${command}/bin/finish-setup --list || true
        ''
      );
    })
  ];
}
