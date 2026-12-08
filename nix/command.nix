# Builds the `finish-setup` command from steps. A plain function, shared by
# the system modules and the home-manager one:
#
#   import ./command.nix { inherit lib pkgs; } {
#     isDarwin = false;
#     # Each group's steps run as its user: "root" for a system's.
#     groups = [ { user = "root"; steps = { ... }; sources = { ... }; } ];
#   }
#
# The body is ../finish-setup.sh; in front of it, the tools, how to become a
# user, and every step (`all_steps`: one `step` call each).
{ lib, pkgs }:
{
  groups,
  isDarwin ? pkgs.stdenv.hostPlatform.isDarwin,
  name ? "finish-setup",
}:

let
  # One step's `step` line. A step without `run` shows its instructions
  # (or, lacking them, its description) and waits for Enter.
  entry =
    user: srcs: stepName: s:
    let
      check = pkgs.writeShellScript "finish-setup-check-${stepName}" s.check;
      byHand = ''
        cat <<'FINISH_SETUP_EOF'
        ${if (s.instructions or "") != "" then s.instructions else s.description}
        FINISH_SETUP_EOF
        read -r -p "Press Enter once it is done. " _ || true
      '';
      run = pkgs.writeShellScript "finish-setup-run-${stepName}" ''
        set -eu
        ${if (s.run or null) != null then s.run else byHand}
      '';
    in
    "  step ${
        lib.escapeShellArgs [
          user
          stepName
          s.description
          (s.details or "")
          (srcs.${stepName} or "")
          (lib.concatStringsSep " " (s.after or [ ]))
        ]
      } ${check} ${run}";

  # A group's steps in name order, except that a step comes after those it
  # names in `after` (names of no step in the group are ignored): each time,
  # the first by name whose `after` are all placed.
  ordered =
    g:
    let
      deps = n: lib.filter (d: g.steps ? ${d}) (g.steps.${n}.after or [ ]);
      go =
        placed: left:
        if left == [ ] then
          placed
        else
          let
            ready = lib.filter (n: lib.all (d: lib.elem d placed) (deps n)) left;
          in
          if ready == [ ] then
            throw "finish-setup: the steps of ${g.user} come after each other in a cycle: ${lib.concatStringsSep ", " left}"
          else
            go (placed ++ [ (lib.head ready) ]) (lib.remove (lib.head ready) left);
    in
    go [ ] (lib.attrNames g.steps);

  entries = lib.concatMap (
    g: map (n: entry g.user (g.sources or { }) n g.steps.${n}) (ordered g)
  ) groups;

  # Root running a user's step: as that user, in a login-ish environment;
  # on darwin in their GUI session too, so `open` and System Settings work.
  asUser =
    if isDarwin then
      ''/bin/launchctl asuser "$(id -u "$u")" /usr/bin/sudo -u "$u" -H -- "$@"''
    else
      ''${pkgs.util-linux}/bin/runuser -u "$u" -- env HOME="$(getent passwd "$u" | cut -d: -f6)" USER="$u" "$@"'';
in
pkgs.writeShellScriptBin name ''
  set -u
  # Tools first; then the system's, for the steps (absolute paths in a step
  # are safer: during a darwin activation /run/current-system is still the
  # previous system).
  PATH=${
    lib.makeBinPath (
      [
        pkgs.coreutils
        pkgs.fzf
        pkgs.gawk
        pkgs.jq
      ]
      ++ lib.optional (!isDarwin) pkgs.getent
    )
  }:/run/wrappers/bin:/run/current-system/sw/bin:/usr/bin:/bin:/usr/sbin:/sbin:$PATH

  as_user() {
    local u=$1
    shift
    ${asUser}
  }

  all_steps() {
  ${lib.concatLines entries}
    :
  }

  ${builtins.readFile ../finish-setup.sh}
''
