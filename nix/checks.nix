# Helpers for a step's `check`: `config.lib.finish-setup.checks` in the
# modules, `lib.mkChecks { inherit lib pkgs; }` in the flake. Each is a
# shell snippet that exits 0 (done) or 1 (needed, saying why), never
# anything else, so it can never read as a broken check.
#
#   check = checks.all [
#     (checks.file "/var/lib/example/key")
#     (checks.command "example status" "example is not logged in")
#   ];
{ lib, pkgs }:

let
  q = lib.escapeShellArg;
in
rec {
  # Done once the file exists and is not empty.
  file = path: "[ -s ${q path} ] || { echo ${q "${path} does not exist yet."}; exit 1; }";

  # Done once the command succeeds (its output hidden); else needed, with
  # `why` as the reason.
  command = cmd: why: ''
    ( ${cmd} ) > /dev/null 2>&1 || { echo ${q why}; exit 1; }
  '';

  # Done once the systemd unit is active.
  unit =
    name: command "${pkgs.systemd}/bin/systemctl is-active --quiet ${q name}" "${name} is not running.";

  # Done once something listens on host:port (within 5 seconds).
  reachable =
    host: port:
    command "${pkgs.coreutils}/bin/timeout 5 ${pkgs.bash}/bin/bash -c ${q "</dev/tcp/${host}/${toString port}"}" "${host}:${toString port} does not answer.";

  # Done once every check passes; the first that does not says why.
  all = checks: lib.concatMapStrings (c: "( ${c}\n) || exit $?\n") checks;

  # The check applies only while `condition` (a command) succeeds; otherwise
  # the step counts as done: a step for some machines only, or a state that
  # cannot be told from here (`onlyIf (reachable "router.lan" 22) …`).
  onlyIf = condition: check: ''
    if ( ${condition} ) > /dev/null 2>&1; then
      ( ${check}
      ) || exit $?
    fi
  '';
}
