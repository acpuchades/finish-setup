# AGENTS.md

Guidance for coding agents (and people) changing this repository. Users'
documentation is README.md; keep both current with every change.

## What this is

A Nix flake: NixOS, nix-darwin and home-manager modules where other
configurations declare **steps** (`finish-setup.steps.<name>`: a `check`
and a `run`, `instructions` or `actions`), and the `finish-setup` command that checks
them and walks a person through the needed ones. It began as
`modules/finish-setup` in the owner's nix-config, its first consumer.

## Layout

| Path | |
|---|---|
| `flake.nix` | outputs: the modules, `lib`, `templates`, `checks`, `formatter` |
| `modules/system.nix` | the NixOS and nix-darwin module (one file: `options ? launchd` tells them apart) |
| `modules/home.nix` | the home-manager module; standalone it installs its own command |
| `nix/step.nix` | the step type (`lib.mkStepType`) |
| `nix/action.nix` | the type of one of a step's `actions` |
| `nix/actions.nix` | ready-made actions (`config.lib.finish-setup.actions`, `lib.mkActions`): sops, agenix, edit, open, write |
| `nix/command.nix` | builds the command from groups of steps (`lib.mkCommand`): the `step` lines, ordering by `after`, PATH, `as_user` |
| `nix/checks.nix` | the check helpers (`config.lib.finish-setup.checks`, `lib.mkChecks`) |
| `nix/backup.nix` | `config.lib.finish-setup.backup`: a step to back up a key made on the machine (clipboard, OSC 52) |
| `nix/detect.nix` | which secrets backend provides a file, read from the configuration |
| `nix/as-user.nix` | the shell for root to become a user |
| `nix/secrets.nix` | `config.lib.finish-setup.secret`: a step for a secret file on the machine |
| `nix/sources.nix` | each step's defining file, from the option's definitions |
| `finish-setup.sh` | the command's body: checks, checklist (fzf), walk, `--list`, `--json` |
| `finish-setup-actions.sh` | a step's `actions`: the body of its run script (questions, progress, going back) |
| `tests/` | `ui.py`/`ui.nix` (the checklist in a terminal emulator), `actions.py`/`actions.nix` (steps in several parts, in the same one, with real sops), `nixos.nix` (VM test), `detect.nix` (the backend found, by configuration), `checks.nix` (helpers), `steps.nix` (the steps the tests share) |
| `templates/default` | `nix flake init -t` example |

## How the pieces meet

`nix/command.nix` writes, in front of `finish-setup.sh`, a function
`all_steps` with one line per step:

```
step <user> <name> <description> <details> <source> <after…> <actions> <check-script> <run-script>
```

`finish-setup.sh` defines `step` to collect them into `S_*` arrays (index
1..total). Adding a field to a step means: `nix/step.nix` (the option),
`nix/command.nix` (the `step` line, with a default for raw steps given to
`mkCommand`, which skip the module's defaults: `s.x or …`),
`finish-setup.sh` (`step()`'s positional arguments, and wherever it is
shown), `--json`, the tests, README.

`<actions>` is one `kind<TAB>title` a line, only to be shown. The actions
themselves are in the step's run script: `nix/command.nix` writes one
`action field=value…` call each in front of `finish-setup-actions.sh`, which
runs as the step's user, as one process. It says where it was left by
exiting 100 + the action's number; finish-setup reads nothing else from it.

## Contracts: do not break them silently

- **A check exits 0 (done) or 1 (needed)**; anything else or 60 s is
  *broken*. It has no terminal (`setsid` in `probe` and `quiet`), so nothing
  in it can prompt, for a passphrase say. The helpers in `nix/checks.nix` must only ever exit 0 or 1.
- **Modules do not know the secrets backend; the configuration that uses
  them chooses it, and finish-setup finds it there.** A module names a file
  (`secret`); `nix/detect.nix` reads the finished configuration for what
  provides it (sops-nix, agenix, or `finish-setup.secretBackend`). It only
  reads options that are there: nothing depends on a backend's modules. A
  new backend goes in `detect.nix`, with an action in `nix/actions.nix` and
  a case in `tests/detect.nix`.
- **Who says how a secret is provided**, strongest first: the machine's
  `steps.<name>.{actions,run,instructions}`, the backend found, the
  module's `instructions`, the default ones (`nix/step.nix`: `suggested`).
- **An encrypted file is edited in the checkout, never the store**, and by
  root as the checkout's owner (`owner` in `nix/actions.nix`).
- **Answers stay in the step's process**: environment variables of its
  later actions, never in a file, an argument (process list) or
  finish-setup itself; a secret one is never shown, only its length.
- **`actions.sops`'s check decrypts nothing** to see whether a key has a
  value: a key may have a passphrase. Only comparing with an answer decrypts,
  quietly; where that fails, the value is set again, and the check after it
  (`FINISH_SETUP_AFTER=1`) trusts sops's success.
- **An action's `check` and `when`** exit 0 or 1 like a step's; anything
  else is shown as broken, the action not run. Going on where a step was
  left comes from those checks alone.
- **The walk only appends** to the terminal: no redrawing, so it can be
  read back, and survives editors.
- **Nothing is recorded**, with one exception: no state files or stamps,
  the check is the only record. The exception is `backup` (nix/backup.nix):
  that a secret was backed up cannot be seen on the machine, so on the
  person's "yes" it keeps the file's SHA-256, never the secret. Other
  proposals that need memory (snoozing) are the owner's call.
- **Secrets are never shown unasked.** `backup` copies to the clipboard and
  shows the last four characters and a fingerprint; the screen only on `s`,
  cleared afterwards; the clipboard emptied after.
- **`--list` text** is read by programs today (the owner's host-ops relays
  it to an agent): keep its shape; new consumers should use `--json`.
- **`--json` fields** are an interface: add fields, never rename or drop.
- **Exit statuses**: 0 none needed, 1 needed or stopped early, 3 only
  broken checks, 2 usage.
- **Without a terminal it lists**, never prompts: activation and scripts
  run it with no tty.
- **NixOS cannot `afterSwitch = "run"`** (activation has no terminal); the
  assertion stays.
- **Option paths**: `finish-setup.steps`, `finish-setup.afterSwitch`,
  `finish-setup.package`, `config.lib.finish-setup.{checks,actions,secret,backup}`,
  `finish-setup.checkout`, `finish-setup.secretBackend`.
  Renaming one needs `lib.mkRenamedOptionModule` and a README note.

## Conventions

- `finish-setup.sh`, `finish-setup-actions.sh`: bash, `set -u`, shellcheck clean (`checks.shellcheck`).
  Colours only through the `$bold`… variables (empty without a terminal or
  with `NO_COLOR`); the progress line only on stderr.
- Nix: `nix fmt` (nixfmt). Comments say why, in full sentences.
- No new runtime dependencies beyond nixpkgs; tools go into the command's
  PATH in `nix/command.nix`, by store path.
- The modules use the importing system's `pkgs`; the flake's own `nixpkgs`
  input is only for tests and the formatter.
- Text the user reads (descriptions, messages, docs) is plain and short.

## Testing

```
nix fmt
nix build .#checks.x86_64-linux.shellcheck .#checks.x86_64-linux.helpers .#checks.x86_64-linux.detect .#checks.x86_64-linux.ui
nix build -L .#checks.x86_64-linux.nixos    # a VM; minutes without KVM
nix flake check                             # all of them
```

- `ui` drives the real command through fzf in pyte: it waits for screen
  text, never fixed sleeps, and answers fzf's cursor-position query
  (`ESC[6n`), which a real terminal does. Any change to the checklist's
  look or keys needs it updated.
  `actions.py` does the same for steps in several parts.
- `nixos` covers `--list`, `--json`, named runs, `after` waiting, a step
  without `run`, a secret's step, secrets of sops-nix's and agenix's edited
  in a user's checkout with their keys (real sops and ragenix), a backup (copied by OSC 52, never
  shown, recorded by hash, needed again on change), exit 3, and the list a
  switch prints.
- Change the template? Evaluate it: in `templates/default`, `nix eval
  .#nixosConfigurations.example.config.system.build.toplevel.drvPath
  --override-input finish-setup path:../.. --no-write-lock-file`.
- Before releasing a change, evaluate a real consumer against it with
  `--override-input finish-setup path:<this checkout>`.

## Releasing

Consumers track `main`. Keep it working: tests green, README and this file
current. A breaking change to an option or the `--json` shape is a
deliberate, documented step, never a side effect.
