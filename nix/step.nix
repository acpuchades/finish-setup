# One step's options, shared by the system module and the home-manager one.
# A plain function of lib, not a module (the flake's lib.mkStepType).
{ lib }:

lib.types.submodule (
  { config, options, ... }: {
    # What a helper suggests, unless the configuration says how itself: with
    # `run`, `actions`, or `instructions` (a helper's own are mkDefault).
    config.actions = lib.mkIf (
      config.run == null && options.instructions.highestPrio >= (lib.mkDefault null).priority
    ) (lib.mkDefault config.suggested);

    options = {
      suggested = lib.mkOption {
        type = lib.types.listOf (import ./action.nix { inherit lib; });
        default = [ ];
        internal = true;
      };

      description = lib.mkOption {
        type = lib.types.str;
        example = "Log this machine in to the tailnet (a browser login).";
        description = ''
          What the step does and what it asks of you, in one line: the step's
          title in every listing.
        '';
      };

      details = lib.mkOption {
        type = lib.types.lines;
        default = "";
        example = "Have the router's root password at hand; nothing else changes on it.";
        description = ''
          More about the step, for whoever decides whether to run it now: why
          it is needed, what it changes, what to have at hand (a password, the
          box itself, a reboot's time). Shown in the checklist's pane and
          before the step runs.
        '';
      };

      check = lib.mkOption {
        type = lib.types.lines;
        example = lib.literalExpression ''config.lib.finish-setup.checks.file "/var/lib/example/key"'';
        description = ''
          Shell: exits 0 when the step is not needed (done, or nothing to do
          here), 1 when it is, printing why (shown as "Why it is needed"). Any
          other exit, or 60 seconds passing, means the check itself is broken:
          listed apart, the step never offered. So end a check whose last
          command may exit otherwise (`jq -e`, `curl`, a missing program) with
          `|| exit 1`; `config.lib.finish-setup.checks` has helpers that do.
          It is the only record there is, asked every time: a step that comes
          undone (a lapsed login, a reset firmware) is needed again. A state it
          cannot tell (a server out of reach) should count as done, so a
          switch away from home asks nothing it cannot finish
          (`checks.onlyIf`).
        '';
      };

      run = lib.mkOption {
        type = lib.types.nullOr lib.types.lines;
        default = null;
        example = "tailscale up";
        description = ''
          Shell, on your terminal, under `set -eu`: does the step (it may
          prompt, open an app, wait for you). The check decides afterwards
          whether it worked. Leave it out for a step done by hand: then the
          `instructions` are shown and it waits for Enter.
        '';
      };

      actions = lib.mkOption {
        type = lib.types.listOf (import ./action.nix { inherit lib; });
        default = [ ];
        example = lib.literalExpression ''
          [
            {
              title = "Paste the API token";
              ask = { name = "TOKEN"; secret = true; };
            }
            (config.lib.finish-setup.actions.sops {
              file = "/etc/nixos/secrets/box.yaml";
              key = [ "api" "token" ];
              value = "TOKEN";
            })
            {
              title = "Rebuild";
              run = "nixos-rebuild switch";
            }
          ]
        '';
        description = ''
          Instead of `run`, for a step in several parts: questions, commands
          and things done by hand, one after another, each shown with its place
          in the whole and what came of it. Answers go to the later actions, as
          environment variables. `config.lib.finish-setup.actions` has some
          ready-made. With actions, the step's `instructions` are not used.
        '';
      };

      instructions = lib.mkOption {
        type = lib.types.lines;
        default = "";
        example = ''
          On the router, add a WireGuard peer with this machine's public key
          (`wg pubkey < /var/lib/wireguard/key`) and allowed IPs 10.0.1.32/32.
        '';
        description = ''
          What to do by hand, for a step without `run`: shown before it waits
          for Enter. (With a `run`, say it in `details` or have `run` print
          it.)
        '';
      };

      after = lib.mkOption {
        type = lib.types.listOf lib.types.str;
        default = [ ];
        example = [ "secure-boot" ];
        description = ''
          Steps (of the same system or user) this one comes after: listed and
          run after them, and, while one of them is still needed, it waits
          rather than runs. Steps are otherwise in name order.
        '';
      };
    };
  }
)
