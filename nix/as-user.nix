# The shell for root to run "$@" as the user "$u", in a login-ish
# environment; on darwin in their GUI session too, so `open` and System
# Settings work.
{ pkgs, isDarwin }:
if isDarwin then
  ''/bin/launchctl asuser "$(id -u "$u")" /usr/bin/sudo -u "$u" -H -- "$@"''
else
  ''${pkgs.util-linux}/bin/runuser -u "$u" -- env HOME="$(getent passwd "$u" | cut -d: -f6)" USER="$u" "$@"''
