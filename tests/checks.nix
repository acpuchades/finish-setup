# The check helpers (../nix/checks.nix): each exits 0 or 1, saying why.
{ pkgs, checks }:

let
  inherit (pkgs) lib;
  # case name, snippet, expected exit, expected output (a substring)
  cases = [
    [
      "file missing"
      (checks.file "/nonexistent/key")
      1
      "/nonexistent/key does not exist yet."
    ]
    [
      "file present"
      (checks.file "/bin/sh")
      0
      ""
    ]
    [
      "command fails"
      (checks.command "false" "it is not set up")
      1
      "it is not set up"
    ]
    [
      "command succeeds"
      (checks.command "true" "unused")
      0
      ""
    ]
    [
      "all: the first that fails says why"
      (checks.all [
        (checks.command "true" "a")
        (checks.command "false" "b fails")
        (checks.command "false" "c fails")
      ])
      1
      "b fails"
    ]
    [
      "all: every one passes"
      (checks.all [
        (checks.command "true" "a")
        (checks.file "/bin/sh")
      ])
      0
      ""
    ]
    [
      "onlyIf: condition false counts as done"
      (checks.onlyIf "false" (checks.command "false" "never asked"))
      0
      ""
    ]
    [
      "onlyIf: condition true asks the check"
      (checks.onlyIf "true" (checks.command "false" "asked"))
      1
      "asked"
    ]
    [
      "reachable: nothing listens"
      (checks.reachable "127.0.0.1" 9)
      1
      "127.0.0.1:9 does not answer."
    ]
  ];
  run =
    c:
    let
      script = pkgs.writeShellScript "check" (lib.elemAt c 1);
    in
    ''
      got=$(${script} 2>&1) && code=0 || code=$?
      if [ "$code" != ${toString (lib.elemAt c 2)} ] || [[ "$got" != *${lib.escapeShellArg (lib.elemAt c 3)}* ]]; then
        echo "FAIL: ${lib.elemAt c 0}: exit $code, output: $got"
        exit 1
      fi
      echo "ok: ${lib.elemAt c 0}"
    '';
in
pkgs.runCommand "finish-setup-checks-test" { } ''
  ${lib.concatMapStrings run cases}
  touch $out
''
