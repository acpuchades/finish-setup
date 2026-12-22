# The system module, for NixOS and nix-darwin alike (nixosModules.default
# and darwinModules.default): the system's steps, run as root, and every
# home-manager user's (homeModules.default), run as that user.
{
  config,
  lib,
  options,
  pkgs,
  ...
}:

let
  cfg = config.finish-setup;
  isDarwin = options ? launchd;
  sourcesOf = import ../nix/sources.nix { inherit lib; };

  # Every user's steps from home-manager, where a system has it.
  hmUsers = if options ? home-manager then config.home-manager.users else { };

  command = import ../nix/command.nix { inherit lib pkgs; } {
    inherit isDarwin;
    groups = [
      {
        user = "root";
        inherit (cfg) steps;
        sources = sourcesOf options.finish-setup.steps;
      }
    ]
    ++ lib.mapAttrsToList (_: u: {
      user = u.home.username;
      steps = u.finish-setup.steps or { };
      sources = u.finish-setup.sources or { };
    }) hmUsers;
  };
in
{
  options.finish-setup = {
    steps = lib.mkOption {
      type = lib.types.attrsOf (import ../nix/step.nix { inherit lib; });
      default = { };
      description = ''
        Setup steps a rebuild cannot do alone (a login, a key on another
        machine, an approval in a settings app, a firmware menu): each a
        `check` that says whether it is needed and the `run` that does it.
        Run as root by `finish-setup`; users' own steps are home-manager's
        `finish-setup.steps`.
      '';
    };

    afterSwitch = lib.mkOption {
      type = lib.types.enum [
        "run"
        "list"
        "none"
      ];
      default = if isDarwin then "run" else "list";
      defaultText = lib.literalExpression ''if isDarwin then "run" else "list"'';
      description = ''
        What a switch does once it is active: `run` the checklist of the
        pending steps on the terminal it was started from (nix-darwin only:
        darwin-rebuild activates on your terminal), `list` them, or nothing.
        NixOS cannot run them: nixos-rebuild activates in a detached unit,
        with no terminal, before the services restart; `sudo finish-setup`
        then does them.
      '';
    };

    package = lib.mkOption {
      type = lib.types.package;
      readOnly = true;
      default = command;
      defaultText = lib.literalMD "the `finish-setup` command for these steps";
      description = "The `finish-setup` command, as installed.";
    };
  };

  config = lib.mkMerge [
    {
      # Helpers for a step's check (../nix/checks.nix).
      lib.finish-setup.checks = import ../nix/checks.nix { inherit lib pkgs; };
      # Ready-made actions for a step's `actions` (../nix/actions.nix).
      lib.finish-setup.actions = import ../nix/actions.nix { inherit lib pkgs; };
      # A step for a secret the machine needs (../nix/secrets.nix).
      lib.finish-setup.secret = import ../nix/secrets.nix { inherit lib; };
      # A step for backing up a secret made on the machine (../nix/backup.nix).
      lib.finish-setup.backup = import ../nix/backup.nix {
        inherit lib pkgs;
        stateDir = "/var/lib/finish-setup/backed-up";
      };
      environment.systemPackages = [ command ];
      assertions = [
        {
          assertion = isDarwin || cfg.afterSwitch != "run";
          message = ''finish-setup.afterSwitch = "run" needs a terminal at activation: nix-darwin only (NixOS: "list").'';
        }
      ];
    }

    # After home-manager's own activation (also in postActivation).
    (lib.optionalAttrs isDarwin {
      system.activationScripts.postActivation.text = lib.mkAfter (
        lib.optionalString (cfg.afterSwitch == "run") ''
          ${command}/bin/finish-setup || true
        ''
        + lib.optionalString (cfg.afterSwitch == "list") ''
          ${command}/bin/finish-setup --list || true
        ''
      );
    })

    # Not at boot (NIXOS_ACTION unset) nor on dry-activate: a switch or test.
    (lib.optionalAttrs (!isDarwin) {
      system.activationScripts.finish-setup.text = lib.optionalString (cfg.afterSwitch == "list") ''
        case "''${NIXOS_ACTION:-}" in
          switch | test) ${command}/bin/finish-setup --list || true ;;
        esac
      '';
    })
  ];
}
