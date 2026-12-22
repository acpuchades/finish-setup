# Ready-made actions for a step's `actions`: `config.lib.finish-setup.actions`
# in the modules, `lib.mkActions { inherit lib pkgs; }` in the flake. Each
# returns an ordinary action, so `actions.edit { … } // { details = "…"; }`
# changes what it does not take.
{ lib, pkgs }:

let
  q = lib.escapeShellArg;
  # A path for the shell; a leading ~/ is the home of the step's user.
  path = p: if lib.hasPrefix "~/" p then ''"$HOME"/${q (lib.removePrefix "~/" p)}'' else q p;
  # The person's editor; nano where none is set (root's often is not).
  editor = "\${VISUAL:-\${EDITOR:-${pkgs.nano}/bin/nano}}";
  answer = name: ''"''${${name}?no answer for ${name}: its question was passed over}"'';

  # Whether what is stored (a word for the shell) is the answer just given;
  # where the question was passed over, any value will do.
  matches = name: stored: ''[ -z "''${${name}:-}" ] || [ ${stored} = "''${${name}:-}" ]'';

  # Exits 0 on one of these machines, 1 elsewhere: an action's `when`.
  onHost = hosts: ''
    h=$(${pkgs.coreutils}/bin/uname -n)
    case ''${h%%.*} in ${lib.concatMapStringsSep "|" q (lib.toList hosts)}) ;; *) exit 1 ;; esac
  '';
in
{
  inherit onHost;

  # Opens a file in the person's editor.
  edit =
    {
      file,
      title ? "Edit ${file}",
      check ? null,
      details ? "",
    }:
    {
      inherit title check details;
      run = ''
        f=${path file}
        ${editor} "$f"
      '';
    };

  # Shows a link, and opens it where there is a desktop to open it on.
  open =
    {
      url,
      title ? "Open ${url}",
      details ? "",
    }:
    {
      inherit title details;
      run = ''
        echo ${q "  ${url}"}
        if [ "$(${pkgs.coreutils}/bin/id -u)" != 0 ]; then
          if [ "$(${pkgs.coreutils}/bin/uname)" = Darwin ]; then
            /usr/bin/open ${q url} || true
          elif [ -n "''${WAYLAND_DISPLAY:-}''${DISPLAY:-}" ] && command -v xdg-open > /dev/null; then
            xdg-open ${q url} > /dev/null 2>&1 || true
          fi
        fi
      '';
    };

  # Writes an answer to a file, only its owner's to read.
  write =
    {
      file,
      value,
      mode ? "0600",
      title ? "Write ${file}",
      details ? "",
    }:
    {
      inherit title details;
      check = ''
        f=${path file}
        [ -s "$f" ] || { echo ${q "${file} is missing or empty."}; exit 1; }
        ${matches value ''"$(${pkgs.coreutils}/bin/cat "$f")"''} || { echo ${q "${file} has another value."}; exit 1; }
      '';
      run = ''
        f=${path file}
        umask 077
        ${pkgs.coreutils}/bin/mkdir -p "$(${pkgs.coreutils}/bin/dirname "$f")"
        # Whole or not at all, and never readable by others on the way.
        tmp=$(${pkgs.coreutils}/bin/mktemp "$f.XXXXXX")
        trap '${pkgs.coreutils}/bin/rm -f "$tmp"' EXIT
        printf '%s\n' ${answer value} > "$tmp"
        ${pkgs.coreutils}/bin/chmod ${q mode} "$tmp"
        ${pkgs.coreutils}/bin/mv "$tmp" "$f"
      '';
    };

  # A file encrypted with sops, in a checkout on this machine: opened in the
  # editor, or, with `value` (the name of an answer), `key` set to it. Where
  # the file is not at hand (another machine, or not one of `hosts`), says
  # what to do on the right one.
  sops =
    {
      file,
      # The path to one value in it, as a list: [ "wifi" "password" ]. The
      # action is done once that has a value.
      key ? null,
      value ? null,
      hosts ? [ ],
      # For sops: SOPS_AGE_KEY_FILE and the like.
      environment ? { },
      title ?
        if key == null then
          "Edit ${file} with sops"
        else
          "Set ${lib.concatMapStringsSep "." toString key} in ${file}",
      otherwise ? ''
        ${
          if hosts == [ ] then
            "On a machine with ${file} and a key that opens it"
          else
            "On ${lib.concatStringsSep " or " hosts}"
        }, run:
          sops ${file}
        ${
          lib.optionalString (key != null) "and set ${lib.concatMapStringsSep "." toString key}. "
        }Then bring the change here.
      '',
      details ? "",
    }:
    let
      sops = "${pkgs.sops}/bin/sops";
      index = q (lib.concatMapStrings (k: "[${builtins.toJSON k}]") key);
      # sops looks for .sops.yaml from the current directory up.
      setup = ''
        f=${path file}
        ${lib.concatStrings (lib.mapAttrsToList (n: v: "export ${n}=${path (toString v)}\n") environment)}
        cd "$(${pkgs.coreutils}/bin/dirname "$f")"
      '';
    in
    assert lib.assertMsg (
      value == null || key != null
    ) "finish-setup: actions.sops needs a `key` to put `value` in.";
    {
      inherit title otherwise details;
      when = ''
        ${lib.optionalString (hosts != [ ]) (onHost hosts)}
        f=${path file}
        # There to be changed, or to be made.
        if [ -e "$f" ]; then [ -w "$f" ]; else [ -w "$(${pkgs.coreutils}/bin/dirname "$f")" ]; fi || exit 1
      '';
      check =
        if key == null then
          null
        else
          ''
            f=${path file}
            [ -e "$f" ] || { echo ${q "${file} does not exist yet."}; exit 1; }
            ${setup}
            if v=$(${sops} decrypt --extract ${index} "$f" 2> /dev/null); then
              if [ -n "$v" ]; then
                ${if value == null then "exit 0" else "${matches value ''"$v"''} && exit 0"}
                echo ${q "${lib.concatMapStringsSep "." toString key} has another value in ${file}."}
                exit 1
              fi
            elif ! ${sops} decrypt "$f" > /dev/null 2>&1; then
              echo ${q "${file} cannot be decrypted here: is this machine's key one of its recipients?"}
              exit 1
            fi
            echo ${q "${lib.concatMapStringsSep "." toString key} has no value in ${file} yet."}
            exit 1
          '';
      run =
        setup
        + (
          if value != null then
            ''
              v=${answer value}
              # By stdin: an argument would show in the process list.
              printf '%s' "$v" | ${pkgs.jq}/bin/jq -Rs . | ${sops} set --value-stdin "$f" ${index}
            ''
          else
            ''
              export SOPS_EDITOR="''${SOPS_EDITOR:-${editor}}"
              code=0
              ${sops} edit "$f" || code=$?
              # 200: closed without a change (it says so), which may be fine.
              [ "$code" != 200 ] || code=0
              exit "$code"
            ''
        );
    };
}
