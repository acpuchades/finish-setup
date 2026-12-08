# A step for backing up a secret made on the machine (a key generated at
# install: an age or SSH key, a WireGuard key, a disk's key file):
# `config.lib.finish-setup.backup` in the modules.
#
#   finish-setup.steps.backup-host-key = config.lib.finish-setup.backup {
#     description = "this host's sops key";
#     file = "/var/lib/sops-nix/key.txt";
#     where = "the password manager's \"hosts\" entry";
#   };
#
# A login people sign in with (an app's admin) is the same, with `userFile`:
# its user name is shown, not secret, and the password copied; a change to
# either makes the step needed again.
#
# The run copies the file to the clipboard, never to the screen unless asked:
# only its last characters and a fingerprint are shown, to check the paste.
# Once the person says it is stored, the clipboard is emptied and the file's
# SHA-256 (never the secret) is recorded, the one record finish-setup keeps:
# whether a secret was backed up cannot be seen on the machine. The step is
# needed again when the file changes. A missing file needs no backup.
#
# The clipboard, in order: macOS's (pbcopy, the console user's when run as
# root), a desktop session's (wl-copy, xclip), and OSC 52 on the terminal,
# which reaches the clipboard of the computer the person sits at, over SSH
# too (Ghostty, iTerm2, kitty, WezTerm, foot; tmux with `set-clipboard on`).
{
  lib,
  pkgs,
  # Where the fingerprints of what was backed up are kept.
  stateDir,
}:
{
  description,
  file,
  where ? null,
  # A login's user name: shown, and part of what is recorded.
  userFile ? null,
  details ? "",
  after ? [ ],
}:

let
  q = lib.escapeShellArg;
  # One record per file path, whatever the step is called.
  record = "${stateDir}/${builtins.hashString "sha256" file}";
  coreutils = "${pkgs.coreutils}/bin";
  # The fingerprint: of the user name and the secret, for a login.
  fingerprint = ''
    sum=$({ ${
      lib.optionalString (userFile != null) "${coreutils}/cat ${q userFile} 2>/dev/null; "
    }${coreutils}/cat ${q file}; } \
      | ${coreutils}/sha256sum | ${coreutils}/cut -d' ' -f1)
  '';
in
{
  description = "Back up ${description} (${file}).";
  inherit after;
  details = ''
    ${lib.optionalString (details != "") "${details}\n"}Copied to the clipboard, not shown: paste it ${
      if where != null then "into ${where}" else "where you keep such secrets"
    }. Only its last characters and a fingerprint are shown, to check the
    paste. Needed again whenever the file changes.
  '';
  check = ''
    [ -e ${q file} ] || exit 0
    [ -r ${q file} ] || { echo ${q "${file} cannot be read here."}; exit 1; }
    ${fingerprint}
    if [ "$(${coreutils}/cat ${q record} 2>/dev/null)" != "$sum" ]; then
      if [ -e ${q record} ]; then
        echo ${q "${file} changed since it was last backed up."}
      else
        echo ${q "${file} has not been backed up yet."}
      fi
      exit 1
    fi
  '';
  run = ''
    f=${q file}
    ${fingerprint}
    tail=$(${coreutils}/tr -d '\n' < "$f" | ${coreutils}/tail -c 4)

    # stdin to the clipboard; fails when there is none to reach.
    copy() {
      if [ "$(${coreutils}/uname)" = Darwin ]; then
        local u
        u=$(/usr/bin/stat -f %Su /dev/console)
        if [ "$(${coreutils}/id -u)" = 0 ] && [ "$u" != root ]; then
          /bin/launchctl asuser "$(${coreutils}/id -u "$u")" /usr/bin/sudo -u "$u" /usr/bin/pbcopy
        else
          /usr/bin/pbcopy
        fi
      elif [ -n "''${WAYLAND_DISPLAY:-}" ] && command -v wl-copy > /dev/null; then
        wl-copy
      elif [ -n "''${DISPLAY:-}" ] && command -v xclip > /dev/null; then
        xclip -selection clipboard
      elif [ -w /dev/tty ]; then
        printf '\033]52;c;%s\a' "$(${coreutils}/base64 | ${coreutils}/tr -d '\n')" > /dev/tty
      else
        return 1
      fi
    }

    ${lib.optionalString (userFile != null) ''
      echo "User name: $(${coreutils}/head -n1 ${q userFile})"
    ''}
    if copy < "$f"; then
      echo "Copied to the clipboard: it ends …$tail (SHA-256 ''${sum:0:12})."
    else
      echo "No clipboard to copy it to here: answer s to show it."
    fi
    echo ${q "Paste it ${if where != null then "into ${where}" else "where you keep such secrets"}."}
    while :; do
      read -r -p "Stored safely? [y/N/s: show it instead] " a || a=n
      case $a in
        s*)
          echo
          ${coreutils}/cat "$f"
          echo
          read -r -p "Press Enter to clear the screen. " _ || true
          printf '\033[2J\033[3J\033[H'
          ;;
        *) break ;;
      esac
    done
    # Empty the clipboard again, whatever the answer.
    printf "" | copy || true
    case $a in
      y*)
        ${coreutils}/mkdir -p ${q stateDir}
        echo "$sum" > ${q record}
        echo "Recorded: backed up (its fingerprint, not the secret)."
        ;;
      *) echo "Not recorded: still needed." ;;
    esac
  '';
}
