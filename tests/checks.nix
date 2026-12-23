# The check helpers (../nix/checks.nix), and the check of `actions.sops`
# where there is no key at all: each exits 0 or 1, saying why.
{
  pkgs,
  checks,
  actions,
}:

let
  inherit (pkgs) lib;
  hasKey = file: key: (actions.sops { inherit file key; }).check;
  nested = [
    "api"
    "token"
  ];
  sopsCases =
    lib.concatMap
      (file: [
        [
          "sops: a value in ${file}"
          (hasKey file nested)
          0
          ""
        ]
        [
          "sops: an empty one in ${file}"
          (hasKey file [
            "api"
            "empty"
          ])
          1
          "api.empty has no value in ${file} yet."
        ]
        [
          "sops: none in ${file}"
          (hasKey file (nested ++ [ "deeper" ]))
          1
          "api.token.deeper has no value in ${file} yet."
        ]
      ])
      [
        "box.yaml"
        "box.json"
        "box.ini"
      ]
    ++ [
      [
        "sops: a value in box.env"
        (hasKey "box.env" [ "TOKEN" ])
        0
        ""
      ]
      [
        "sops: an empty one in box.env"
        (hasKey "box.env" [ "EMPTY" ])
        1
        "EMPTY has no value"
      ]
      [
        "sops: an item of a list"
        (hasKey "box.yaml" [
          "list"
          1
        ])
        0
        ""
      ]
      [
        "sops: not encrypted"
        (hasKey "plain.yaml" nested)
        1
        "plain.yaml is not a file encrypted with sops."
      ]
      [
        "sops: no file"
        (hasKey "nowhere.yaml" nested)
        1
        "nowhere.yaml does not exist here yet."
      ]
    ];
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
  # Encrypted for a key that is then gone.
  recipient=$(${pkgs.age}/bin/age-keygen 2> /dev/null | ${pkgs.age}/bin/age-keygen -y)
  printf 'api:\n  token: abc\n  empty: ""\nlist: [1, 2]\n' | tee plain.yaml > box.yaml
  echo '{"api": {"token": "abc", "empty": ""}}' > box.json
  printf '[api]\ntoken = abc\nempty =\n' > box.ini
  printf 'TOKEN=abc\nEMPTY=\n' > box.env
  for f in box.*; do ${pkgs.sops}/bin/sops encrypt --age "$recipient" -i "$f"; done
  ${lib.concatMapStrings run (cases ++ sopsCases)}
  touch $out
''
