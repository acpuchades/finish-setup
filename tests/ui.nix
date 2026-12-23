# The checklist driven in a terminal emulator (./ui.py), with the steps of
# ./steps.nix run as the build's own user; then steps in several parts
# (./actions.nix, ./actions.py), sops and all.
{
  pkgs,
  mkCommand,
  actions,
}:

let
  commandFor =
    steps:
    mkCommand {
      # Replaced by the build user's name below: steps run as their user.
      groups = [
        {
          user = "@user@";
          inherit steps;
        }
      ];
    };
  python = pkgs.python3.withPackages (ps: [ ps.pyte ]);
in
pkgs.runCommand "finish-setup-ui-test" { } ''
  as_me() {
    sed "s/'@user@'/$(id -un)/; s/ @user@ / $(id -un) /" "$1/bin/finish-setup" > "$2"
    chmod +x "$2"
  }
  as_me ${commandFor (import ./steps.nix)} finish-setup
  mkdir state
  ${python}/bin/python3 ${./ui.py} "$PWD/finish-setup" "$PWD/state"

  as_me ${commandFor (import ./actions.nix { inherit pkgs actions; })} with-actions
  cp ${./ui.py} ui.py
  cp ${./actions.py} actions.py
  export HOME=$PWD/home
  mkdir -p "$HOME/secrets"
  ${pkgs.age}/bin/age-keygen -o "$HOME/age.txt"
  echo "creation_rules: [{ age: $(${pkgs.age}/bin/age-keygen -y "$HOME/age.txt") }]" > "$HOME/secrets/.sops.yaml"
  (cd "$HOME/secrets" && echo 'other: kept' > box.yaml && ${pkgs.sops}/bin/sops encrypt -i box.yaml && printf 'other: kept\ndeep:\n  new: ""\n' > locked.yaml && ${pkgs.sops}/bin/sops encrypt -i locked.yaml)
  export PATH=${pkgs.sops}/bin:${pkgs.age}/bin:$PATH
  ${python}/bin/python3 actions.py "$PWD/with-actions" "$HOME"
  touch $out
''
