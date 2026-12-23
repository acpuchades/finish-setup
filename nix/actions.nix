# Ready-made actions for a step's `actions`: `config.lib.finish-setup.actions`
# in the modules, `lib.mkActions { inherit lib pkgs; }` in the flake. Each
# returns an ordinary action, so `actions.edit { … } // { details = "…"; }`
# changes what it does not take.
{
  lib,
  pkgs,
  # Where this configuration's checkout is on the machine
  # (`finish-setup.checkout`); null: looked for in the usual places.
  checkout ? null,
  # The configuration's $EDITOR, for where the environment has none (sudo).
  editor ? null,
}:

let
  coreutils = "${pkgs.coreutils}/bin";
  setsid = "${pkgs.util-linux}/bin/setsid";
  q = lib.escapeShellArg;
  # A path for the shell; a leading ~/ is the home of the step's user.
  path = p: if lib.hasPrefix "~/" p then ''"$HOME"/${q (lib.removePrefix "~/" p)}'' else q p;
  dotted = lib.concatMapStringsSep "." toString;

  # The person's editor, else the configuration's, else nano.
  editorCommand = "\${VISUAL:-\${EDITOR:-${
    if editor != null then editor else "${pkgs.nano}/bin/nano"
  }}}";

  # A file of the configuration itself (./secrets/box.yaml) is a copy in the
  # store, which cannot be changed: its path in the source, to be found in
  # the checkout. Null for any other path.
  inSource =
    file:
    let
      m = builtins.match "/nix/store/[^/]+/(.*)" (builtins.unsafeDiscardStringContext (toString file));
    in
    if m == null then null else lib.head m;
  nameOf = file: if inSource file == null then toString file else inSource file;

  # Shell: sets f to the file on this machine; "" if there is no checkout
  # with it, or with its directory, for a new one.
  find =
    file:
    if inSource file == null then
      "f=${path (toString file)}"
    else
      ''
        f=""
        ${
          if checkout != null then
            "dirs=(${path checkout})"
          else
            ''
              homes=("$HOME")
              # Under sudo: the person's own.
              case ''${SUDO_USER:-} in
                "" | *[!A-Za-z0-9._-]*) ;;
                *) eval "homes+=(~$SUDO_USER)" ;;
              esac
              dirs=(''${NH_FLAKE:+"$NH_FLAKE"} /etc/nixos /etc/nix-darwin)
              for h in "''${homes[@]}"; do
                for d in .config/nixos .config/nix-darwin .config/home-manager .config/nix-config nix-config nixos-config nixos nix .dotfiles dotfiles; do
                  dirs+=("$h/$d")
                done
              done
            ''
        }
        for d in "''${dirs[@]}"; do
          [ -e "$d"/${q (inSource file)} ] || continue
          f=$d/${q (inSource file)}
          break
        done
        if [ -z "$f" ]; then
          for d in "''${dirs[@]}"; do
            [ -d "$d"/${q (dirOf (inSource file))} ] || continue
            f=$d/${q (inSource file)}
            break
          done
        fi
        [ -n "$f" ] || { echo ${q "No checkout with ${inSource file} here (finish-setup.checkout says where it is)."}; exit 1; }
      '';

  # Shell: exits 0 where the file is there to be changed, or to be made.
  whenHere = hosts: file: ''
    ${lib.optionalString (hosts != [ ]) (onHost hosts)}
    ${find file}
    if [ -e "$f" ]; then [ -w "$f" ]; else [ -w "$(${coreutils}/dirname "$f")" ]; fi || exit 1
  '';
  elsewhere =
    hosts: file:
    if hosts != [ ] then
      "On ${lib.concatStringsSep " or " hosts}"
    else if inSource file != null && checkout == null then
      "No checkout of this configuration was found here (if there is one,\nset finish-setup.checkout). Where you keep it"
    else
      "On a machine with ${nameOf file} and a key that opens it";

  # Shell: sets u to the file's (or its directory's) owner, for root to work
  # as in someone's checkout; "" for no one else. as_owner runs a command so.
  asOwner = ''
    as_owner() {
      if [ -z "''${u:-}" ]; then "$@"; return; fi
      ${import ./as-user.nix {
        inherit pkgs;
        inherit (pkgs.stdenv.hostPlatform) isDarwin;
      }}
    }
  '';
  owner = ''
    ${asOwner}
    u=""
    if [ "$(${coreutils}/id -u)" = 0 ]; then
      if [ -e "$f" ]; then o=$f; else o=$(${coreutils}/dirname "$f"); fi
      u=$(${coreutils}/stat -L -c %U "$o")
      [ "$u" != root ] && ${coreutils}/id "$u" > /dev/null 2>&1 || u=""
    fi
  '';
  answer = name: ''"''${${name}?no answer for ${name}: its question was passed over}"'';

  # Whether what is stored (a word for the shell) is the answer just given;
  # where the question was passed over, any value will do.
  matches = name: stored: ''[ -z "''${${name}:-}" ] || [ ${stored} = "''${${name}:-}" ]'';

  # Exits 0 on one of these machines, 1 elsewhere: an action's `when`.
  onHost = hosts: ''
    h=$(${coreutils}/uname -n)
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
        ${editorCommand} "$f"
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
        if [ "$(${coreutils}/id -u)" != 0 ]; then
          if [ "$(${coreutils}/uname)" = Darwin ]; then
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
        ${matches value ''"$(${coreutils}/cat "$f")"''} || { echo ${q "${file} has another value."}; exit 1; }
      '';
      run = ''
        f=${path file}
        umask 077
        ${coreutils}/mkdir -p "$(${coreutils}/dirname "$f")"
        # Whole or not at all, and never readable by others on the way.
        tmp=$(${coreutils}/mktemp "$f.XXXXXX")
        trap '${coreutils}/rm -f "$tmp"' EXIT
        printf '%s\n' ${answer value} > "$tmp"
        ${coreutils}/chmod ${q mode} "$tmp"
        ${coreutils}/mv "$tmp" "$f"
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
      # Keys sops may use beside the person's own, where they can be read
      # and nothing else is set (a host's, as sops-nix has them).
      ageKeyFile ? null,
      ageSshKeyFile ? null,
      # For sops, as is: SOPS_AGE_KEY_FILE and the like.
      environment ? { },
      title ?
        if key == null then
          "Edit ${nameOf file} with sops"
        else
          "Set ${dotted key} in ${nameOf file} with sops",
      otherwise ? ''
        ${elsewhere hosts file}, run:
          sops ${nameOf file}
        ${lib.optionalString (key != null) "and set ${dotted key}. "}Then bring the change here.
      '',
      details ? "",
    }:
    let
      name = nameOf file;
      index = q (lib.concatMapStrings (k: "[${builtins.toJSON k}]") key);
      offer = var: keyFile: ''
        [ -n "''${${var}:-}" ] || ! [ -r ${path keyFile} ] || export ${var}=${path keyFile}
      '';
      # A script, to be run as the checkout's owner too.
      sops = pkgs.writeShellScript "finish-setup-sops" ''
        ${lib.concatStrings (lib.mapAttrsToList (n: v: "export ${n}=${path (toString v)}\n") environment)}
        ${lib.optionalString (ageKeyFile != null) (offer "SOPS_AGE_KEY_FILE" ageKeyFile)}
        ${lib.optionalString (ageSshKeyFile != null) (offer "SOPS_AGE_SSH_PRIVATE_KEY_FILE" ageSshKeyFile)}
        export SOPS_EDITOR="''${SOPS_EDITOR:-${editorCommand}}"
        exec ${pkgs.sops}/bin/sops "$@"
      '';
      # Shell: sets has to what `key` has in the file, without decrypting:
      # sops leaves the names readable, and an empty value empty. So it needs
      # no key, and no passphrase of one. By the extension, as sops does.
      look = ''
        case $f in
          *.env) format=props ;;
          *.ini) format=ini ;;
          *) format=yaml ;; # JSON is YAML too.
        esac
        has=$(${pkgs.yq-go}/bin/yq -p "$format" -o json 'select(document_index == 0)' "$f" 2> /dev/null |
          ${pkgs.jq}/bin/jq -r --argjson key ${q (builtins.toJSON key)} '
            if type != "object" or (any(keys[]; . == "sops" or startswith("sops_")) | not) then "no sops"
            elif (try getpath($key) catch null) | . == null or . == "" then "nothing"
            else "a value" end' 2> /dev/null)
      '';
      # sops looks for .sops.yaml from the current directory up. Root works
      # as the checkout's owner, with their keys, unless only its own open the
      # file. A key with a passphrase opens nothing quietly; that is the
      # owner's then, and sops asks for it when it edits.
      setup = ''
        ${find file}
        cd "$(${coreutils}/dirname "$f")" || exit 1
        ${asOwner}
        # Decrypts without asking anything: in a session of its own, sops has
        # no terminal to ask for a passphrase on, and fails instead.
        quietly() {
          as_owner ${coreutils}/env -u GPG_TTY ${setsid} -w ${sops} decrypt "$@" 2> /dev/null < /dev/null
        }
        u=""
        ${lib.optionalString (environment == { }) ''
          ${owner}
          if [ -n "$u" ] && [ -e "$f" ] && ! quietly "$f" > /dev/null; then
            if (u=""; quietly "$f" > /dev/null); then u=""; fi
          fi
        ''}
      '';
    in
    assert lib.assertMsg (
      value == null || key != null
    ) "finish-setup: actions.sops needs a `key` to put `value` in.";
    {
      inherit title otherwise details;
      when = whenHere hosts file;
      check =
        if key == null then
          null
        else
          ''
            ${find file}
            [ -e "$f" ] || { echo ${q "${name} does not exist here yet."}; exit 1; }
            ${look}
            case $has in
              "a value") ;;
              nothing)
                echo ${q "${dotted key} has no value in ${name} yet."}
                exit 1
                ;;
              *)
                echo ${q "${name} is not a file encrypted with sops."}
                exit 1
                ;;
            esac
            ${lib.optionalString (value != null) ''
              # Only to compare it with an answer is it decrypted.
              [ -n "''${${value}:-}" ] || exit 0
              ${setup}
              if v=$(quietly --extract ${index} "$f"); then
                ${matches value ''"$v"''} && exit 0
                echo ${q "${dotted key} has another value in ${name}."}
                exit 1
              fi
              # Just set, and sops did not fail: that will do.
              [ -z "''${FINISH_SETUP_AFTER:-}" ] || exit 0
              echo ${q "${dotted key} has a value in ${name}, which cannot be compared without asking for a passphrase, or a key: it is set again."}
              exit 1
            ''}
            exit 0
          '';
      run =
        setup
        + "echo \"  $f\${u:+ (as $u)}\"\n"
        + (
          if value != null then
            ''
              v=${answer value}
              # By stdin: an argument would show in the process list.
              printf '%s' "$v" | ${pkgs.jq}/bin/jq -Rs . | as_owner ${sops} set --value-stdin "$f" ${index}
            ''
          else
            ''
              code=0
              as_owner ${sops} edit "$f" || code=$?
              # 200: closed without a change (it says so), which may be fine.
              [ "$code" != 200 ] || code=0
              exit "$code"
            ''
        );
    };

  # A file of agenix's (or ragenix's), in a checkout on this machine, opened
  # in the editor by whichever of them is installed.
  agenix =
    {
      file,
      hosts ? [ ],
      # Keys to open it with when it is root that edits (the host's own);
      # a person's are agenix's default, those in ~/.ssh.
      identities ? [ ],
      title ? "Edit ${nameOf file} with agenix",
      otherwise ? ''
        ${elsewhere hosts file}, run, where its rules are (secrets.nix):
          agenix -e ${nameOf file}
        Then bring the change here.
      '',
      details ? "",
    }:
    let
      edit = pkgs.writeShellScript "finish-setup-agenix" ''
        set -eu
        f=$1
        # The rules name files from where they are: the file's directory, or
        # one above it.
        d=$(${coreutils}/dirname "$f")
        while :; do
          for r in agenix-rules.nix secrets.nix; do
            [ ! -e "$d/$r" ] || break 2
          done
          [ "$d" != / ] || { echo "  No secrets.nix beside $f or above it: agenix needs its rules." >&2; exit 1; }
          d=$(${coreutils}/dirname "$d")
        done
        cd "$d"
        # agenix's name for them, and ragenix's.
        export AGENIX_RULES="$d/$r" RULES="$d/$r"
        export EDITOR="${editorCommand}"
        keys=()
        if [ "$(${coreutils}/id -u)" = 0 ]; then
          for k in ${lib.concatMapStringsSep " " q identities}; do
            [ ! -r "$k" ] || keys+=(-i "$k")
          done
        fi
        tool=$(command -v agenix || command -v ragenix) || tool=${pkgs.ragenix or pkgs.rage}/bin/ragenix
        exec "$tool" -e "''${f#"''${d%/}"/}" "''${keys[@]}"
      '';
    in
    {
      inherit title otherwise details;
      when = whenHere hosts file;
      run = ''
        ${find file}
        ${owner}
        echo "  $f''${u:+ (as $u)}"
        as_owner ${edit} "$f"
      '';
    };
}
