# How the configuration provides a secret, from its own secrets manager's
# options: the actions that put the secret at `file` (secrets.nix suggests
# them). sops-nix and agenix (ragenix too) in NixOS, nix-darwin and
# home-manager; [ ] where neither knows the file. Their options are only read
# if they are there: nothing here depends on their modules.
{
  lib,
  # The whole configurations to look in, first to last: read at the end, as
  # merged, so a backend is seen wherever the configuration chose it.
  configs,
  actions,
}:
file:

let
  own = config: config.finish-setup.secretBackend or null;
  from =
    config:
    let
      told = if own config != null then own config file else [ ];
    in
    if told != [ ] then told else found config;

  found =
    config:
    let
      path = toString file;
      byPath = secrets: lib.findFirst (s: toString s.path == path) null (lib.attrValues secrets);

      # sops-nix: the declared secret that ends up there.
      sops = config.sops or { };
      sopsSecret = byPath (sops.secrets or { });
      # Not declared yet (sops-nix refuses to activate with a secret its file
      # lacks, so it may be declared only once it is there): where the default
      # file would put it.
      sopsDir = "${config.sops.defaultSymlinkPath or "/run/secrets"}/";
      # Has no default: reading it unset throws.
      sopsDefault =
        let
          r = builtins.tryEval (sops.defaultSopsFile or null);
        in
        if r.success then r.value else null;
      undeclared = sopsSecret == null && sopsDefault != null && lib.hasPrefix sopsDir path;
      sopsName = lib.removePrefix sopsDir path;
      sopsKey =
        if undeclared then
          sopsName
        else if sopsSecret.format or "yaml" == "binary" then
          ""
        else
          sopsSecret.key;
      sopsKeys = sops.age or { };

      ageSecret = byPath (config.age.secrets or { });

      rebuild = extra: {
        title = "Rebuild this machine";
        instructions = ''
          ${extra}Rebuild as you usually do, in another terminal: that puts the
          secret at ${path}.
        '';
        check = "[ -s ${lib.escapeShellArg path} ] || exit 1";
      };
    in
    if sopsSecret != null || undeclared then
      [
        (actions.sops {
          file = if undeclared then sopsDefault else sopsSecret.sopsFile;
          # sops-nix writes a nested key as a/b, and "" for the whole file.
          key = if sopsKey == "" then null else lib.splitString "/" sopsKey;
          ageKeyFile = sopsKeys.keyFile or null;
          # sops reads one, of the type age can use.
          ageSshKeyFile = lib.findFirst (lib.hasInfix "ed25519") null (
            map toString (sopsKeys.sshKeyPaths or [ ])
          );
        })
        (rebuild (
          lib.optionalString undeclared ''
            Declare it, if it is not: sops.secrets."${sopsName}" = { };
          ''
        ))
      ]
    else if ageSecret != null then
      [
        (actions.agenix {
          inherit (ageSecret) file;
          identities = map toString (config.age.identityPaths or [ ]);
        })
        (rebuild "")
      ]
    else
      [ ];
in
lib.findFirst (a: a != [ ]) [ ] (map from configs)
