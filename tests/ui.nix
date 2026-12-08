# The checklist driven in a terminal emulator (./ui.py), with the steps of
# ./steps.nix run as the build's own user.
{ pkgs, mkCommand }:

let
  command = mkCommand {
    # Replaced by the build user's name below: steps run as their user.
    groups = [
      {
        user = "@user@";
        steps = import ./steps.nix;
      }
    ];
  };
  python = pkgs.python3.withPackages (ps: [ ps.pyte ]);
in
pkgs.runCommand "finish-setup-ui-test" { } ''
  sed "s/'@user@'/$(id -un)/; s/ @user@ / $(id -un) /" ${command}/bin/finish-setup > finish-setup
  chmod +x finish-setup
  mkdir state
  ${python}/bin/python3 ${./ui.py} "$PWD/finish-setup" "$PWD/state"
  touch $out
''
