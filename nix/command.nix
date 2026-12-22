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
  # What an action is: the one of these it has.
  kindOf =
    stepName: a:
    let
      kinds = lib.filter (k: (a.${k} or null) != null) [
        "run"
        "ask"
        "instructions"
      ];
    in
    if lib.length kinds == 1 then
      lib.head kinds
    else
      throw "finish-setup: step ${stepName}, action \"${a.title}\": give it exactly one of `run`, `ask` and `instructions`.";

  # The run script of a step with actions: ../finish-setup-actions.sh, after
  # one `action` call each (field=value; shell snippets as script files).
  actionsScript =
    stepName: actions:
    let
      script =
        field: text:
        lib.optional (
          text != null
        ) "${field}=${pkgs.writeShellScript "finish-setup-${field}-${stepName}" text}";
      flag = field: on: lib.optional on "${field}=1";
      call =
        a:
        let
          ask = a.ask or null;
        in
        "  action ${
            lib.escapeShellArgs (
              [
                "title=${a.title}"
                "kind=${kindOf stepName a}"
                "details=${a.details or ""}"
                "otherwise=${a.otherwise or ""}"
                "instructions=${if (a.instructions or null) != null then a.instructions else ""}"
              ]
              ++ script "when" (a.when or null)
              ++ script "check" (a.check or null)
              ++ script "run" (if (a.run or null) != null then "set -eu\n${a.run}" else null)
              ++ lib.optionals (ask != null) (
                [
                  "name=${ask.name}"
                  "default=${ask.default or ""}"
                  "choices=${lib.concatStringsSep "\n" (ask.choices or [ ])}"
                ]
                ++ flag "secret" (ask.secret or false)
                ++ flag "optional" (ask.optional or false)
                ++ script "choicesFrom" (ask.choicesFrom or null)
                ++ script "validate" (ask.validate or null)
              )
            )
          }";
    in
    # finish-setup tells where it stopped by an exit status of 100 + n.
    lib.throwIf (lib.length actions > 99) "finish-setup: step ${stepName} has over 99 actions." (
      # bashInteractive: writeShellScript's bash has no readline, which
      # `read -e` needs to offer an answer to edit.
      pkgs.writeScript "finish-setup-run-${stepName}" ''
        #!${pkgs.bashInteractive}/bin/bash
        set -u
        # Again here: becoming another user may reset them (sudo on darwin).
        PATH=${tools}:$PATH
        export FINISH_SETUP_RUNNING=1
        all_actions() {
        ${lib.concatMapStringsSep "\n" call actions}
        }

        ${builtins.readFile ../finish-setup-actions.sh}
      ''
    );

  tools = lib.makeBinPath (
    [
      pkgs.coreutils
      pkgs.fzf
      pkgs.gawk
      pkgs.gnugrep
      pkgs.gnused
      pkgs.jq
    ]
    ++ lib.optional (!isDarwin) pkgs.getent
  );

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
      actions = s.actions or [ ];
      run =
        if actions != [ ] then
          lib.throwIf ((s.run or null) != null)
            "finish-setup: step ${stepName} has both `run` and `actions`: make the run one of the actions."
            (actionsScript stepName actions)
        else
          pkgs.writeShellScript "finish-setup-run-${stepName}" ''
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
          (lib.concatMapStringsSep "\n" (a: "${kindOf stepName a}\t${a.title}") actions)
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
  PATH=${tools}:/run/wrappers/bin:/run/current-system/sw/bin:/usr/bin:/bin:/usr/sbin:/sbin:$PATH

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
