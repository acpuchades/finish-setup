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
  sourcesOf = import ../nix/sources.nix { inherit lib; };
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
      default = sourcesOf options.finish-setup.steps;
    };
  };

  config = lib.mkMerge [
    # Helpers for a step's check (../nix/checks.nix).
    {
      lib.finish-setup.checks = import ../nix/checks.nix { inherit lib pkgs; };
      # Ready-made actions for a step's `actions` (../nix/actions.nix).
      lib.finish-setup.actions = import ../nix/actions.nix { inherit lib pkgs; };
      # A step for a secret the machine needs (../nix/secrets.nix).
      lib.finish-setup.secret = import ../nix/secrets.nix { inherit lib; };
      # A step for backing up a secret made on the machine (../nix/backup.nix).
      lib.finish-setup.backup = import ../nix/backup.nix {
        inherit lib pkgs;
        stateDir = "${config.xdg.stateHome}/finish-setup/backed-up";
      };
    }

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
