# A step for a secret the configuration needs on the machine, whatever
# provides it (a secrets manager, a vault agent, a person): a file that must
# exist and not be empty. `config.lib.finish-setup.secret` in the modules,
# `lib.mkSecret { inherit lib; }` in the flake:
#
#   finish-setup.steps.backup-password = config.lib.finish-setup.secret {
#     description = "the backup repository's password";
#     file = cfg.passwordFile;
#   };
#
# An ordinary step: its name, its source, `after` and every option as any
# other. Nothing here knows a secrets manager: the default instructions only
# name the file, at mkDefault priority, so the configuration that knows how
# its secrets arrive can say so (`finish-setup.steps.<name>.instructions`).
{ lib }:

let
  q = lib.escapeShellArg;
in
{
  description,
  file,
  details ? "",
  instructions ? null,
  after ? [ ],
  # How to provide it from here, step by step (./actions.nix), instead of
  # the instructions.
  actions ? [ ],
}:
{
  description = "Provide ${description} (${file}).";
  inherit details after actions;
  instructions =
    if instructions != null then
      instructions
    else
      lib.mkDefault ''
        Provide ${description} at ${file}, however this machine gets its
        secrets (a secrets manager, or by hand), then rebuild if that is how
        they arrive.
      '';
  check = "[ -s ${q file} ] || { echo ${q "${file} is missing or empty."}; exit 1; }";
}
