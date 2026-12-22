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
  # nh's option, where it is a path on the machine and not one in the store.
  nhFlake =
    let
      f = toString (config.programs.nh.flake or "");
    in
    if lib.hasPrefix "/" f && !lib.hasPrefix builtins.storeDir f then f else null;
  editor = config.environment.variables.EDITOR or null;
  actions = import ../nix/actions.nix {
    inherit lib pkgs;
    inherit (cfg) checkout;
    editor = if lib.isString editor then editor else null;
  };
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

    checkout = lib.mkOption {
      type = lib.types.nullOr lib.types.str;
      default = nhFlake;
      defaultText = lib.literalMD "`programs.nh.flake`, if set";
      example = "/home/me/nix-config";
      description = ''
        Where this configuration's checkout is on the machine, for steps that
        change a file in it (an encrypted secret). Null: looked for in the
        usual places (`$NH_FLAKE`, `/etc/nixos`, `~/.config/home-manager`,
        `~/nix-config`…).
      '';
    };

    secretBackend = lib.mkOption {
      type = lib.types.nullOr (lib.types.functionTo (lib.types.listOf lib.types.raw));
      default = null;
      example = lib.literalExpression ''
        file: lib.optional (lib.hasPrefix "/run/vault/" file) {
          title = "Put it in the vault";
          run = "vault kv put secret/''${baseNameOf file} value=-";
        }
      '';
      description = ''
        How this configuration provides its secrets, for a backend
        finish-setup does not find by itself (it knows sops-nix and agenix):
        from a secret's file to the actions that provide it, or [ ] to leave
        that file to what it finds. Set where the backend is chosen, not in
        the modules that need secrets.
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
      lib.finish-setup.actions = actions;
      # A step for a secret the machine needs (../nix/secrets.nix).
      lib.finish-setup.secret = import ../nix/secrets.nix {
        inherit lib;
        # As this configuration's secrets manager provides it.
        suggest = import ../nix/detect.nix {
          inherit lib actions;
          configs = [ config ];
        };
      };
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
