# Setup steps: what a rebuild cannot do alone. After `nixos-rebuild switch`
# the pending ones are listed; `sudo finish-setup` walks you through them.
{ config, pkgs, ... }:

let
  inherit (config.lib.finish-setup) actions checks;
in
{
  # A step with a command: the check says whether it is needed (and why),
  # the run does it on your terminal.
  finish-setup.steps.tailscale-login = {
    description = "Log this machine in to the tailnet (a browser login).";
    details = ''
      tailscaled runs but is not logged in. Prints a link: open it in a
      browser signed in to the tailnet's account.
    '';
    check = checks.command "${pkgs.tailscale}/bin/tailscale status" "This machine is not logged in to the tailnet.";
    run = "${pkgs.tailscale}/bin/tailscale up";
  };

  # A step done by hand: no `run`, its instructions shown, then Enter.
  finish-setup.steps.backup-key = {
    description = "Copy the backup key from the vault.";
    instructions = ''
      From the password manager's "backup" entry, write the key to
      /var/lib/backup/key (root only: chmod 400).
    '';
    check = checks.file "/var/lib/backup/key";
  };

  # A step in several parts: a question, whose answer the next action uses.
  # Each is shown with its place in the whole.
  finish-setup.steps.api-token = {
    description = "Give this machine its API token.";
    check = checks.file "/var/lib/example/token";
    actions = [
      (actions.open { url = "https://example.com/settings/tokens"; })
      {
        title = "Paste the token";
        ask = {
          name = "TOKEN";
          secret = true;
        };
      }
      (actions.write {
        file = "/var/lib/example/token";
        value = "TOKEN";
      })
    ];
  };

  # A step that comes after another: listed after it, and waits while it
  # is still needed. checks.onlyIf: on a machine without the backup
  # server in reach, nothing to do here.
  finish-setup.steps.backup-init = {
    description = "Create this machine's repository on the backup server.";
    after = [ "backup-key" ];
    check = checks.onlyIf (checks.reachable "backup.example.com" 443) (
      checks.command "test -e /var/lib/backup/initialised" "The repository does not exist yet."
    );
    run = ''
      echo "(your backup tool's init here)"
      touch /var/lib/backup/initialised
    '';
  };

  services.tailscale.enable = true;
}
