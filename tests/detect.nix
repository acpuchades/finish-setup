# The same module, needing a secret, in configurations with other backends:
# finish-setup finds each one's from the configuration alone. The backends'
# options are stand-ins (sops-nix's and agenix's, as far as they are read).
{ pkgs, module }:

let
  inherit (pkgs) lib;
  inherit (lib) mkOption types;

  # Knows its file, and nothing of how it arrives.
  needsSecret =
    { config, ... }:
    {
      options.token = mkOption { type = types.str; };
      config.finish-setup.steps.token = config.lib.finish-setup.secret {
        description = "the token";
        file = config.token;
        instructions = "The module's own words.";
      };
    };

  any = mkOption {
    type = types.raw;
    default = null;
  };
  secretsOf =
    dir: extra:
    mkOption {
      default = { };
      type = types.attrsOf (
        types.submodule (
          { name, ... }:
          {
            options = {
              path = mkOption { default = "${dir}/${name}"; };
            }
            // extra name;
          }
        )
      );
    };
  sopsNix =
    { config, ... }:
    {
      options.sops = {
        defaultSopsFile = mkOption { type = types.path; };
        age = {
          keyFile = any;
          sshKeyPaths = mkOption { default = [ "/etc/ssh/ssh_host_ed25519_key" ]; };
        };
        secrets = secretsOf "/run/secrets" (name: {
          key = mkOption { default = name; };
          format = mkOption { default = "yaml"; };
          sopsFile = mkOption { default = config.sops.defaultSopsFile; };
        });
      };
    };
  agenix = {
    options.age = {
      identityPaths = mkOption { default = [ "/etc/ssh/ssh_host_ed25519_key" ]; };
      secrets = secretsOf "/run/agenix" (_: {
        file = mkOption { type = types.path; };
      });
    };
  };

  # As a flake's own files are: copies in the store.
  source = pkgs.writeTextDir "secrets/box.yaml" "";

  stepOf =
    machine:
    (import (pkgs.path + "/nixos/lib/eval-config.nix") {
      system = null;
      modules = [
        module
        needsSecret
        { nixpkgs.pkgs = pkgs; }
      ]
      ++ machine;
    }).config.finish-setup.steps.token;
in
{
  # For ./actions.nix, to run.
  inherit
    sopsNix
    agenix
    stepOf
    source
    ;

  cases =
    let
      first = m: (lib.head (stepOf m).actions).title;
      sops = {
        sops.defaultSopsFile = "${source}/secrets/box.yaml";
      };
    in
    {
      "sops-nix, declared" = [
        (first [
          sopsNix
          sops
          {
            token = "/run/secrets/token";
            sops.secrets.token.key = "api/token";
          }
        ])
        "Set api.token in secrets/box.yaml with sops"
      ];
      "sops-nix, not declared yet: the default file" = [
        (first [
          sopsNix
          sops
          { token = "/run/secrets/api/token"; }
        ])
        "Set api.token in secrets/box.yaml with sops"
      ];
      "agenix" = [
        (first [
          agenix
          (
            { config, ... }:
            {
              token = config.age.secrets.token.path;
              age.secrets.token.file = "${source}/secrets/token.age";
            }
          )
        ])
        "Edit secrets/token.age with agenix"
      ];
      "both: the one that has this file" = [
        (first [
          sopsNix
          sops
          agenix
          {
            token = "/run/agenix/token";
            age.secrets.token.file = "${source}/secrets/token.age";
          }
        ])
        "Edit secrets/token.age with agenix"
      ];
      "a backend of the configuration's own" = [
        (first [
          sopsNix
          sops
          {
            token = "/run/secrets/token";
            finish-setup.secretBackend = file: [
              {
                title = "Vault: ${file}";
                run = "true";
              }
            ];
          }
        ])
        "Vault: /run/secrets/token"
      ];
      "no backend: the module's instructions" =
        let
          s = stepOf [ { token = "/etc/token"; } ];
        in
        [
          "${toString (lib.length s.actions)} ${s.instructions}"
          "0 The module's own words."
        ];
      "the machine's own instructions win" =
        let
          s = stepOf [
            sopsNix
            sops
            {
              token = "/run/secrets/token";
              finish-setup.steps.token.instructions = "Ask Bob.";
            }
          ];
        in
        [
          "${toString (lib.length s.actions)} ${s.instructions}"
          "0 Ask Bob."
        ];
    };
}
