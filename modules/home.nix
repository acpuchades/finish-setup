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
  # nh's option, where it is a path on the machine and not one in the store.
  nhFlake =
    let
      f = toString (config.programs.nh.flake or "");
    in
    if lib.hasPrefix "/" f && !lib.hasPrefix builtins.storeDir f then f else null;
  editor = config.home.sessionVariables.EDITOR or null;
  actions = import ../nix/actions.nix {
    inherit lib pkgs;
    inherit (cfg) checkout;
    editor = if lib.isString editor then editor else null;
  };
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

    checkout = lib.mkOption {
      type = lib.types.nullOr lib.types.str;
      default = if nhFlake != null then nhFlake else osConfig.finish-setup.checkout or null;
      defaultText = lib.literalMD "`programs.nh.flake`, if set, else the system's";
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
      lib.finish-setup.actions = actions;
      # A step for a secret the machine needs (../nix/secrets.nix).
      lib.finish-setup.secret = import ../nix/secrets.nix {
        inherit lib;
        # As this configuration's secrets manager provides it.
        suggest = import ../nix/detect.nix {
          inherit lib actions;
          # The user's own first, then the system's, which may provide it.
          configs = [ config ] ++ lib.optional (osConfig != null) osConfig;
        };
      };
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
