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
# other. Where the configuration's own secrets manager (sops-nix, agenix)
# provides the file, the step opens the encrypted one with its tool
# (./detect.nix). Otherwise the default instructions only name the file, at mkDefault priority, so the configuration that knows how
# its secrets arrive can say so (`finish-setup.steps.<name>.instructions`).
{
  lib,
  # From a file to the actions that provide it (./detect.nix, in the
  # modules); outside them nothing is known.
  suggest ? _: [ ],
}:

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
  inherit details after;
  ${if actions != [ ] then "actions" else null} = actions;
  # Used unless the step is given a way of its own (./step.nix).
  suggested = suggest file;
  # Below the backend's own way, and the machine's word (mkDefault): the
  # module that asks for the secret does not know how it arrives.
  instructions = lib.mkDefault (
    if instructions != null then
      instructions
    else
      ''
        Provide ${description} at ${file}, however this machine gets its
        secrets (a secrets manager, or by hand), then rebuild if that is how
        they arrive.
      ''
  );
  check = "[ -s ${q file} ] || { echo ${q "${file} is missing or empty."}; exit 1; }";
}
