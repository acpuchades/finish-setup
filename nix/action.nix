# One action of a step's `actions`, a plain function of lib like step.nix.
# Exactly one of `run`, `ask` and `instructions` (command.nix checks it, for
# raw steps too).
{ lib }:

let
  inherit (lib) mkOption types;
  shell =
    description:
    mkOption {
      type = types.nullOr types.lines;
      default = null;
      inherit description;
    };
in
types.submodule {
  options = {
    title = mkOption {
      type = types.singleLineStr;
      example = "Paste the API token";
      description = "The action in a few words (for `ask`, the question).";
    };

    details = mkOption {
      type = types.lines;
      default = "";
      description = "More about it, shown when its turn comes.";
    };

    run = shell ''
      Shell, on your terminal, under `set -eu`; earlier answers are in its
      environment. If it fails, the person is asked whether to try again, go
      back, skip it or leave the step for later.
    '';

    instructions = shell "What to do by hand: shown, then it waits for Enter.";

    ask = mkOption {
      default = null;
      description = ''
        A question. The answer is an environment variable of the step's later
        actions, and goes nowhere else: an action that needs it kept keeps it.
      '';
      type = types.nullOr (
        types.submodule {
          options = {
            name = mkOption {
              type = types.strMatching "[A-Za-z_][A-Za-z0-9_]*";
              example = "API_TOKEN";
              description = "The variable the answer goes into.";
            };
            secret = mkOption {
              type = types.bool;
              default = false;
              description = "Hide what is typed; only its length is shown.";
            };
            optional = mkOption {
              type = types.bool;
              default = false;
              description = "Accept an empty answer.";
            };
            default = mkOption {
              type = types.str;
              default = "";
              description = "The answer to start from (among choices: the one highlighted).";
            };
            choices = mkOption {
              type = types.listOf types.singleLineStr;
              default = [ ];
              description = "Pick one of these instead of typing.";
            };
            choicesFrom = shell "Shell that prints more choices, one a line (the disks here, say).";
            validate = shell ''
              Shell that exits 0 when the answer (in its variable) will do;
              otherwise what it prints is shown and the question asked again.
            '';
          };
        }
      );
    };

    check = shell ''
      Shell: exits 0 when this action is done already (it is passed over), 1
      when it is not. Asked again after the action. Give one to an action
      where you can: it is how a step left halfway goes on from there.
    '';

    when = shell ''
      Shell: exits 0 when the action applies on this machine, 1 when it does
      not: then `otherwise` is shown instead, or the action passed over.
    '';

    otherwise = mkOption {
      type = types.lines;
      default = "";
      example = "On the laptop: sops secrets/box.yaml, then push.";
      description = "Where `when` says no: what to do elsewhere, then Enter.";
    };
  };
}
