# finish-setup

Some setup a Nix rebuild cannot do alone: a login, a key installed on
another machine, an approval in System Settings, a firmware menu, a TPM
enrolment, a reboot you time. These usually end up in a README checklist,
and nobody remembers which are done on which machine, or which a new module
added.

finish-setup makes each one a declared **step**: a **check** that says
whether it is still needed (and why), and how to do it. After a switch, and
whenever you run `finish-setup`, every check is asked again, and the steps
still needed come up as a checklist:

```
  Setup steps on homeserver: 3 needed · 6 done, hidden (--all shows them)
  Space marks · ↑/↓ moves · Enter does the marked ones · Esc or q: none
──────────────────────────────────────────────────────────────────────────
▶✓ firmware                needed        modules/server-maintenance
▌✓ postgresql-collations   needed        modules/server-maintenance
▌✓ tpm-root                needed        machines/homeserver/disk-encryption.nix
╭─────────────────────────────────────────────────────────────────────────╮
│ Flash the firmware updates fwupd knows of (at the box: it may reboot).  │
│                                                                         │
│ Why it is needed:                                                       │
│ Firmware updates waiting:                                               │
│ Samsung SSD 990 PRO 2TB: 4B2QJXD7 -> 7B2QJXD7                           │
│                                                                         │
│ Defined in modules/server-maintenance                                   │
╰─────────────────────────────────────────────────────────────────────────╯
```

Nothing is recorded: the check is the only record. A step is never asked
for again once done, and comes back if it comes undone (a lapsed login, a
reset firmware, a new version of what it installs).

It works with NixOS, nix-darwin and home-manager, standalone or under a
system.

- [Getting started](#getting-started)
- [Writing steps](#writing-steps)
- [Steps in several parts](#steps-in-several-parts)
- [Recipes](#recipes)
- [Secrets](#secrets)
- [Backing up keys made on the machine](#backing-up-keys-made-on-the-machine)
- [After a switch](#after-a-switch)
- [The command](#the-command)
- [Reference](#reference)

## Getting started

A new flake with an example:

```
nix flake init -t github:acpuchades/finish-setup
```

Or add it to yours:

```nix
{
  inputs.finish-setup.url = "github:acpuchades/finish-setup";
  inputs.finish-setup.inputs.nixpkgs.follows = "nixpkgs";

  outputs = { nixpkgs, finish-setup, ... }: {
    nixosConfigurations.box = nixpkgs.lib.nixosSystem {
      modules = [
        finish-setup.nixosModules.default
        ./configuration.nix
      ];
    };
  };
}
```

| You use | Import |
|---|---|
| NixOS | `finish-setup.nixosModules.default` |
| nix-darwin | `finish-setup.darwinModules.default` |
| home-manager (a user's own steps) | `finish-setup.homeModules.default` |

Importing it is harmless: with no steps declared it does nothing but install
the command. A module of yours that declares steps can import it itself;
importing it twice is fine.

## Writing steps

A step lives beside what needs it, in any module:

```nix
{ config, pkgs, ... }:
let
  inherit (config.lib.finish-setup) checks;
in
{
  finish-setup.steps.tailscale-login = {
    description = "Log this machine in to the tailnet (a browser login).";
    check = checks.command "${pkgs.tailscale}/bin/tailscale status" "Not logged in to the tailnet.";
    run = "${pkgs.tailscale}/bin/tailscale up";
  };
}
```

Three things make a step:

1. **`description`**: one line, what it does and what it asks of you. It is
   the step's title everywhere.
2. **`check`**: shell that exits **0** when the step is not needed and **1**
   when it is, printing why. That output is what the checklist shows as
   "Why it is needed", so make it say something useful.
   It has no terminal: a command in it that would ask for something, a
   passphrase say, fails instead.
3. **How to do it**: either **`run`**, shell run on your terminal (it may
   prompt, open an app, wait for you), or, for something done by hand,
   **`instructions`**: shown, then it waits for Enter. For more than one
   thing, **`actions`**: [questions, commands and things done by hand, in
   turn](#steps-in-several-parts).

Either way the check is asked again afterwards: that, not the run's exit
status, decides whether the step is done.

Optional:

- **`details`**: more about it, for whoever decides whether to run it now:
  why it is needed, what it changes, what to have at hand. Shown in the
  checklist's pane and before it runs.
- **`after`**: steps this one comes after. It is listed after them, and
  while one of them is still needed it waits instead of running. Pick it
  without them, and `finish-setup` offers to do them first. Steps are
  otherwise in name order.

### Check helpers

`config.lib.finish-setup.checks` (in the NixOS, nix-darwin and home-manager
modules) builds checks that always exit 0 or 1 and say why:

| Helper | Done when |
|---|---|
| `checks.file "/path"` | the file exists and is not empty |
| `checks.command "cmd" "why"` | the command succeeds (else needed, saying `why`) |
| `checks.unit "name.service"` | the systemd unit is active |
| `checks.reachable "host" port` | something answers on host:port within 5 s |
| `checks.all [ c1 c2 … ]` | every check passes; the first that does not says why |
| `checks.onlyIf cond check` | `cond` fails (the step does not apply here), or `check` passes |

### The rules a check keeps

- **0 or 1, nothing else.** Any other exit status, or taking over 60
  seconds, marks the check as *broken*: the step is listed apart and never
  offered, so a bug in a check is not mistaken for work to do. A check whose
  last command may exit otherwise (`jq -e`, `curl`, `grep` on a missing
  file, a program not installed) ends in `|| exit 1`. The helpers do this
  for you.
- **Can't tell? Done.** A state the check cannot tell from here (the server
  is out of reach, the machine is not at home) counts as done, so a switch
  away from home asks nothing it cannot finish. `checks.onlyIf` is for that.
- **Quick and quiet.** It runs on every switch: no prompts, no changes, no
  long downloads. Its output is shown only while the step is needed.

## Steps in several parts

Some steps are a small procedure: create a token on a site, put it in the
secrets file, rebuild. Give such a step `actions`, and finish-setup leads
through them:

```nix
{ config, ... }:
let
  inherit (config.lib.finish-setup) actions checks;
in
{
  finish-setup.steps.api-token = {
    description = "Give this machine its API token.";
    check = checks.file "/run/secrets/api-token";
    actions = [
      (actions.open { url = "https://example.com/settings/tokens"; })
      {
        title = "Paste the token";
        ask = {
          name = "TOKEN";
          secret = true;
          validate = ''case $TOKEN in tok-*) ;; *) echo "A token starts with tok-."; exit 1 ;; esac'';
        };
      }
      (actions.sops {
        file = "/etc/nixos/secrets/box.yaml";
        key = [ "api" "token" ];
        value = "TOKEN";
      })
      {
        title = "Rebuild";
        run = "nixos-rebuild switch";
      }
    ];
  };
}
```

The whole is shown first, then each action with its place in it and what
came of it:

```
  ○ 1. Open https://example.com/settings/tokens
  ○ 2. Paste the token
  ○ 3. Set api.token in /etc/nixos/secrets/box.yaml
  ○ 4. Rebuild
…
▶ 2/4  Paste the token
  (hidden) >
  ✓ Paste the token  40 characters, not shown

▶ 3/4  Set api.token in /etc/nixos/secrets/box.yaml
      api.token has no value in /etc/nixos/secrets/box.yaml yet.
  ✓ Set api.token in /etc/nixos/secrets/box.yaml

▶ 4/4  Rebuild
error: …

  ✗ It failed (exit 1).
  ✓ 1. Open https://example.com/settings/tokens
  ✓ 2. Paste the token  40 characters, not shown
  ✓ 3. Set api.token in /etc/nixos/secrets/box.yaml
  ▶ 4. Rebuild
  r try again · 1-3 back to that one · s skip it · l leave the step for later:
```

Nothing is cleared from the screen, so what happened can be read back
afterwards. A step left halfway is named in the summary with where it
stopped.

Each action has a `title` and one of:

- **`run`**: shell on your terminal, as a step's.
- **`instructions`**: something done by hand; Enter goes on.
- **`ask`**: a question. The answer is the environment variable `name` for
  the step's later actions, whatever runs them, and is kept nowhere: not in
  a file, not in finish-setup. `secret` hides it; `choices` (a list) and
  `choicesFrom` (shell printing one a line: the disks here) make it a menu;
  `default` is the answer to start from; `validate` refuses a wrong one,
  saying why; `optional` lets it be empty.

And, optionally:

- **`check`**: 0 when this action is done already, 1 when not, like a
  step's. A done one is passed over, and after the action it is asked
  again. That is how a step left halfway goes on where it was, with nothing
  recorded: an action without a check is done again.
- **`when`**: 0 when the action applies on this machine, 1 when not. Then
  **`otherwise`** says what to do elsewhere and waits for Enter; without
  one the action is passed over. `actions.onHost [ "laptop" ]` is a `when`.
- **`details`**: shown when its turn comes.

The step's own `check` still has the last word on the whole.

### Ready-made actions

In `config.lib.finish-setup.actions`. They return ordinary actions: change
one with `// { details = "…"; }`. A path may start with `~/`, the home of
the step's user.

| Action | |
|---|---|
| `actions.sops { file; … }` | open a sops file in your editor, or set one value in it |
| `actions.agenix { file; … }` | open an agenix (or ragenix) file in your editor; also takes `hosts` |
| `actions.edit { file; }` | open a file in your editor (`$VISUAL`, `$EDITOR`, else nano); give it a `check` if you can |
| `actions.open { url; }` | show a link, and open it where there is a desktop (not as root) |
| `actions.write { file; value; mode ? "0600"; }` | write the answer named `value` to a file |

**`actions.sops`** and **`actions.agenix`** change a file in the checkout of
your configuration. Give `file` as a Nix path (`./secrets/box.yaml`), found
in the [checkout](#secrets), or as a string, its path on the machine. For a
secret a module needs, you rarely write these: see [Secrets](#secrets).
For `actions.sops`:

- `key`, the path to one value (`[ "api" "token" ]`): the action is done
  once it has a value, which is seen without decrypting the file, so without
  a key or its passphrase. Without `value`, your editor opens and the key is
  checked after.
- `value`, the name of an answer: sets `key` to it without an editor, unless
  it has that value already. With a key behind a passphrase that cannot be
  told without asking: it is set again, and sops asks for the passphrase. The
  file must exist; a new one is made by opening it.
- `hosts`: the machines to do it on. On any other, or where the file is not
  there to be changed, it says where to run what, and waits for Enter.
- `ageKeyFile`, `ageSshKeyFile`: keys to use beside your own, where they
  can be read.
- `environment`: for sops, as is, such as `{ SOPS_AGE_KEY_FILE = "…"; }`.
  With it, root edits as root, not as the checkout's owner.

## Recipes

**A login** (a command that logs in):

```nix
finish-setup.steps.gh-login = {
  description = "Log the GitHub CLI in (a browser login).";
  check = checks.command "gh auth status" "gh is not logged in.";
  run = "gh auth login --web";
};
```

**Something done by hand elsewhere** (a key on a router, a DNS record):

```nix
finish-setup.steps.wireguard-peer = {
  description = "Add this machine as a WireGuard peer on the router.";
  # Shown as written (not run): run `wg pubkey` yourself, or make it a `run`
  # that prints the key and waits.
  instructions = ''
    On the router, add a peer with this machine's public key
    (`sudo wg pubkey < /var/lib/wireguard/key`) and allowed IPs 10.0.1.32/32.
  '';
  check = checks.command "wg show wg0 latest-handshakes | awk '$2 > 0 { ok = 1 } END { exit !ok }'"
    "No handshake with the router yet.";
};
```

**An approval in a settings app** (macOS, home-manager):

```nix
finish-setup.steps.full-disk-access = {
  description = "Give restic Full Disk Access, for the backup.";
  details = "System Settings → Privacy & Security → Full Disk Access; add the restic shown.";
  check = checks.file "${config.xdg.stateHome}/backup/full-disk-access";
  run = ''
    open "x-apple.systempreferences:com.apple.preference.security?Privacy_AllFiles"
    read -r -p "Granted? [y/N] " a
    case $a in y*) mkdir -p ${config.xdg.stateHome}/backup && touch ${config.xdg.stateHome}/backup/full-disk-access ;; esac
  '';
};
```

**One after another** (Secure Boot first, then bind the disk to the TPM):

```nix
finish-setup.steps.tpm-root = {
  description = "Bind the root's unlock to the TPM again (asks for its passphrase).";
  after = [ "secure-boot" ];
  check = "…";
  run = "systemd-cryptenroll --wipe-slot=tpm2 --tpm2-device=auto --tpm2-pcrs=7 /dev/nvme0n1p2";
};
```

**Only some machines, or only when reachable**:

```nix
check = checks.onlyIf (checks.reachable "backup.lan" 443)
  (checks.command "restic snapshots" "The backup repository does not exist yet.");
```

**A reboot you time** (checks that change nothing, then ask):

```nix
finish-setup.steps.reboot = {
  description = "Reboot into the newer kernel.";
  check = ''
    [ "$(readlink /run/booted-system/kernel)" = "$(readlink /run/current-system/kernel)" ] \
      || { echo "The running kernel is not the current system's."; exit 1; }
  '';
  run = ''
    read -r -p "Reboot now? [y/N] " a
    case $a in y*) systemctl reboot ;; esac
  '';
};
```

**A module that builds steps**, for example one per instance:

```nix
finish-setup.steps = lib.mapAttrs' (name: i:
  lib.nameValuePair "${name}-login" {
    description = "Log ${name} in.";
    check = checks.file "/var/lib/${name}/credentials";
    run = "${i.package}/bin/${name} login";
  }) config.services.myThing.instances;
```

## Secrets

A configuration often needs a secret it cannot build in: a password file, an
API token, a key. The module that needs one should not know how it arrives.
It declares a step for the file, beside the option that points to it:

```nix
{ config, lib, ... }:
let
  cfg = config.services.myBackup;
in
{
  finish-setup.steps.my-backup-password = config.lib.finish-setup.secret {
    description = "the backup repository's password";
    file = cfg.passwordFile;          # e.g. /run/secrets/backup/password
  };
  # The service waits for it rather than failing.
  systemd.services.my-backup.unitConfig.ConditionFileNotEmpty = cfg.passwordFile;
}
```

The configuration that puts the modules together on a machine chooses the
secrets backend, as it would anyway:

```nix
sops.defaultSopsFile = ./machines/box/secrets.yaml;
sops.secrets."backup/password" = { };
services.myBackup.passwordFile = config.sops.secrets."backup/password".path;
```

finish-setup looks there, in the finished configuration, for what provides
the file, and the step leads through it: open the right encrypted file with
the right tool, then rebuild. Nothing about finish-setup needs saying.

| Backend | Found by | The step |
|---|---|---|
| sops-nix | a `sops.secrets` entry with that `path`; else, for a file in sops-nix's directory, `sops.defaultSopsFile` | opens the file with sops; done once the key has a value |
| agenix, ragenix | an `age.secrets` entry with that `path` | opens the `.age` file with whichever is installed (else ragenix) |
| another | `finish-setup.secretBackend`, which you set | the actions it returns |

With several backends, each secret goes to the one that has its file. A
user's steps look in their home-manager configuration, then in the system's.

- **The checkout.** The configuration knows its encrypted files as copies
  in the Nix store; the step changes the original, in your checkout. Say
  where that is with `finish-setup.checkout = "/home/me/nix-config"`.
  Unset, it is `programs.nh.flake`, or looked for in the usual places:
  `$NH_FLAKE`, `/etc/nixos`, `/etc/nix-darwin`, and in your home (yours under
  sudo too) `nix-config`, `nixos-config`, `nixos`, `nix`, `dotfiles`,
  `.dotfiles` and the like. On a machine without one, the step says what to
  run where it is.
- **The keys.** Root edits as the checkout's owner, so with your keys, and
  the file stays yours. Where yours do not open a sops file, or root owns
  the checkout, the machine's own (`sops.age`, `age.identityPaths`) are
  tried. A key of yours with a passphrase works: sops asks for it when it
  opens the file, never while finish-setup checks.

**Another backend** is told once, where it is chosen: a function from the
file to the [actions](#steps-in-several-parts) that provide it, or `[ ]` to
leave that file to what finish-setup finds.

```nix
finish-setup.secretBackend = file:
  lib.optional (lib.hasPrefix "/run/vault/" file) {
    title = "Store ${baseNameOf file} in the vault";
    run = "vault kv put secret/${baseNameOf file} value=-";
  };
```

**One secret, another way**: the machine's configuration has the last word,
with `finish-setup.steps.<name>.instructions`, `.run` or `.actions`. Without
any of these and without a backend, the step names the file (or shows the
module's own `instructions`) and waits for Enter.

`config.lib.finish-setup.secret` takes `description` and `file`, and
optionally `details`, `instructions` (for when no backend is found),
`actions` and `after`.

**Secrets managers that check at build time** (sops-nix fails the
activation on a key its vault lacks) are the machine's concern too: it
declares only the secrets its vault has, and the step still says what is
missing, since the file is not there.

A step that needs the secret can wait for it: `after = [
"my-backup-password" ]`.

## Backing up keys made on the machine

A backup step is for what cannot be made again: a key every encrypted copy
of your data or secrets depends on, such as a secrets manager's master key.
A key that can simply be replaced (a host's own key, a WireGuard key a peer
can be told again, a disk's key file next to its passphrase) needs none.

It is backed up once, and again whenever it changes:

```nix
finish-setup.steps.backup-host-key = config.lib.finish-setup.backup {
  description = "this host's sops key";
  file = "/var/lib/sops-nix/key.txt";
  where = "the password manager's \"hosts\" entry";   # optional
};
```

The step copies the file **to the clipboard, not to the screen**: only its
last four characters and a short fingerprint are shown, to check the paste.
`s` shows it instead, if no clipboard can be reached, and clears the screen
afterwards. Once you answer that it is stored, the clipboard is emptied
again.

The clipboard, in order: macOS's (`pbcopy`, the logged-in user's even when
run as root); a desktop session's (`wl-copy`, `xclip`); and otherwise the
terminal's, by OSC 52, which reaches the clipboard of the computer you sit
at, over SSH too. Ghostty, iTerm2, kitty, WezTerm and foot take it; tmux
with `set-clipboard on`.

Whether a key was backed up cannot be seen on the machine, so this is the
one step that keeps a record: on your "yes", the file's SHA-256 (never the
secret) in `/var/lib/finish-setup/backed-up/` (a user's:
`~/.local/state/finish-setup/backed-up/`). A new key has another hash, so
the step is needed again. A missing file needs no backup.

## After a switch

`finish-setup.afterSwitch`:

- **nix-darwin**, `"run"` (the default): darwin-rebuild activates on your
  terminal, so the checklist comes up at the end of every switch that left
  something needed, and nothing is said otherwise.
- **NixOS**, `"list"` (the default): nixos-rebuild activates in a detached
  unit, with no terminal and before the services restart, so it can only
  list what is needed; `sudo finish-setup` then does it.
- `"none"`: neither.

home-manager on its own lists what is needed after `home-manager switch`
(`finish-setup.afterSwitch` there: `"list"` or `"none"`).

## The command

```
finish-setup               the checklist: the needed steps, all marked
finish-setup --all         with the done ones too, unmarked (marked: run again)
finish-setup <name>…       run those steps now, without the checklist
finish-setup --list        list the needed and the broken, with why
finish-setup --list --all  every step: [x] done, [ ] needed, [!] broken
finish-setup --json        every step as JSON, for programs
```

In the checklist: Space marks or unmarks the highlighted step, ↑/↓ move,
Enter runs the marked ones in turn, Esc or `q` runs none. The pane below
says what the highlighted step does, why it is needed, and where it is
defined. Steps whose check is broken are listed above it and never offered.

While steps run: each shows what it does and why first. Ctrl-C stops the
running step and asks whether to go on with the rest. A step whose `after`
are still needed waits. A step an earlier one settled is skipped.

As root it covers the system's steps and every home-manager user's (each run
as that user); as a user, your own. Without a terminal (a script, a
service) it lists instead of asking. `NO_COLOR` turns colours off.

**Exit status**: 0 nothing needed; 1 a step is still needed (or the walk
stopped early); 3 nothing needed, but a check is broken; 2 a usage error.

**`--json`**:

```json
{ "host": "box",
  "steps": [ { "name": "tailscale-login", "user": "root", "state": "needed",
               "description": "…", "details": "…", "source": "modules/vpn.nix",
               "output": "Not logged in to the tailnet.", "after": [] } ] }
```

`state` is `ok`, `needed` or `broken`; `output` is what the check printed.

## Reference

### `finish-setup.steps.<name>`

| Option | Type | Default | |
|---|---|---|---|
| `description` | string | — | One line: what it does and asks of you. |
| `details` | lines | `""` | More: why, what changes, what to have at hand. |
| `check` | lines | — | Shell; exit 0 not needed, 1 needed (printing why). |
| `run` | null or lines | `null` | Shell, on your terminal, under `set -eu`. |
| `instructions` | lines | `""` | Without `run`: what to do by hand; then Enter. |
| `actions` | list of actions | `[ ]` | Instead of `run`: [several parts](#steps-in-several-parts). |
| `after` | list of names | `[ ]` | Steps it comes after, and waits for. |

### Other options

| Option | Where | |
|---|---|---|
| `finish-setup.afterSwitch` | system | `"run"` (darwin), `"list"` (NixOS), `"none"` |
| `finish-setup.afterSwitch` | home-manager | `"list"` or `"none"`, standalone only |
| `finish-setup.checkout` | all | where this configuration's checkout is on the machine; null: looked for |
| `finish-setup.secretBackend` | all | a function from a secret's file to the actions that provide it, for a backend other than sops-nix and agenix |
| `finish-setup.package` | system | the command, read-only |
| `config.lib.finish-setup.checks` | all | the check helpers |
| `config.lib.finish-setup.actions` | all | the ready-made actions |
| `config.lib.finish-setup.secret { description; file; … }` | all | a step for a secret file |
| `config.lib.finish-setup.backup { description; file; where?; … }` | all | a step to back up a key that cannot be made again |

### Flake outputs

| Output | |
|---|---|
| `nixosModules.default`, `darwinModules.default` | the system module (the same one) |
| `homeModules.default` (also `homeManagerModules.default`) | the home-manager module |
| `lib.mkChecks { inherit lib pkgs; }` | the check helpers, outside the modules |
| `lib.mkActions { inherit lib pkgs; }` | the ready-made actions, outside the modules |
| `lib.mkSecret { inherit lib; } { description; file; }` | a secret's step, outside the modules |
| `lib.mkCommand { inherit lib pkgs; } { groups = [ { user; steps; } ]; }` | the command from steps, without a module |
| `lib.mkStepType { inherit lib; }` | the step type, for options of your own |
| `templates.default` | a NixOS flake with example steps |
| `checks.<system>.{ui,helpers,detect,shellcheck,nixos}` | the tests (`nix flake check`) |

## Similar tools

Activation scripts (NixOS `system.activationScripts`, home-manager
`home.activation`) run on every switch without a terminal. Module
`warnings` say something at build time but cannot look at the running
machine. `systemd-firstboot` asks a fixed set of first-boot questions.
finish-setup sits after them all: checks of the live machine, asked every
switch, and a guided way through what they find.

## Licence

MIT.
