# The NixOS module in a VM: --list and --json, steps run by name (in their
# `after` order, waiting on a needed one), a step done by hand, a secret's
# step, a step in several parts (as root, and a user's run by root), and the
# list a switch prints.
{ pkgs, module }:

let
  backends = import ./detect.nix { inherit pkgs module; };
  # An editor that leaves its mark, and says who runs it.
  editor = pkgs.writeShellScript "editor" ''
    printf 'found: by-%s\n' "$(id -un)" >> "$1"
  '';
in

pkgs.testers.runNixOSTest {
  name = "finish-setup";
  nodes.machine =
    { config, ... }:
    {
      imports = [
        module
        backends.sopsNix
        backends.agenix
      ];
      # Two secrets, each another backend's: the steps only name the files.
      sops.defaultSopsFile = "${backends.source}/secrets/box.yaml";
      sops.secrets.found = { };
      age.secrets.found.file = "${backends.source}/secrets/found.age";
      finish-setup.steps = import ./steps.nix // {
        # Done by hand: shows its instructions, waits for Enter.
        by-hand = {
          description = "A step done by hand.";
          instructions = "Create the file manual by hand.";
          check = ''[ -e "$FINISH_SETUP_TEST/manual" ] || { echo "no manual file"; exit 1; }'';
        };
        # A secret the machine needs: a step while its file is missing or empty.
        # A key made on the machine, to back up: copied, recorded by hash.
        backup-key = config.lib.finish-setup.backup {
          description = "the test key";
          file = "/var/lib/finish-setup-test/key";
          where = "the kit";
        };
        # Several parts: an answer, written to a file.
        parts = {
          description = "A step in several parts.";
          check = config.lib.finish-setup.checks.file "/var/lib/finish-setup-test/parts";
          actions = [
            {
              title = "A name";
              ask.name = "NAME";
            }
            (config.lib.finish-setup.actions.write {
              file = "/var/lib/finish-setup-test/parts";
              value = "NAME";
            })
          ];
        };
        found-sops = config.lib.finish-setup.secret {
          description = "a secret of sops-nix's";
          file = "/run/secrets/found";
        };
        found-age = config.lib.finish-setup.secret {
          description = "a secret of agenix's";
          file = "/run/agenix/found";
        };
        token = config.lib.finish-setup.secret {
          description = "the test token";
          file = "/var/lib/finish-setup-test/token";
        };
      };
      environment.variables.FINISH_SETUP_TEST = "/var/lib/finish-setup-test";
      systemd.tmpfiles.rules = [ "d /var/lib/finish-setup-test 0755 root root -" ];
      environment.systemPackages = [
        pkgs.age
        pkgs.jq
        pkgs.sops
        pkgs.util-linux
        # A user's steps, as the system module has them from home-manager.
        (import ../nix/command.nix
          {
            inherit pkgs;
            inherit (pkgs) lib;
          }
          {
            name = "finish-setup-alice";
            groups = [
              {
                user = "alice";
                steps.mine = {
                  description = "A user's step in several parts.";
                  check = config.lib.finish-setup.checks.file "/home/alice/mine";
                  actions = [
                    {
                      title = "A name";
                      ask.name = "NAME";
                    }
                    (config.lib.finish-setup.actions.write {
                      file = "~/mine";
                      value = "NAME";
                    })
                  ];
                };
              }
            ];
          }
        )
      ];
      users.users.alice.isNormalUser = true;
    };
  testScript = ''
    machine.wait_for_unit("multi-user.target")
    env = "FINISH_SETUP_TEST=/var/lib/finish-setup-test "

    # --list: the needed steps with why, the broken one apart; exit 1.
    status, out = machine.execute(env + "finish-setup --list < /dev/null")
    print(out)
    assert status == 1, status
    assert "needed-a" in out and "flag a missing" in out
    assert "Setup checks that failed" in out and "broken-step" in out and "exit 4" in out
    assert "done-step" not in out

    # --json: every step and its state.
    states = machine.succeed(env + "finish-setup --json < /dev/null | jq -r '.steps[] | .name + \"=\" + .state' || true")
    print(states)
    for s in ["token=needed", "done-step=ok", "needed-a=needed", "needed-b=needed", "needed-c=needed", "broken-step=broken", "by-hand=needed"]:
        assert s in states, s

    # A step waits while one it comes after is still needed.
    status, out = machine.execute("script -qec '" + env + "finish-setup needed-c' /dev/null < /dev/null")
    print(out)
    assert "waits for needed-a" in out, out
    machine.fail("test -e /var/lib/finish-setup-test/c")

    # (script copies its own input to the command: given the test driver's,
    # which never ends, it waits on it after the command exits.)
    # Named steps run without the checklist (a terminal is needed: script),
    # in order: needed-c after needed-a. The broken check stays: exit 3
    # once nothing else is needed.
    machine.execute("script -qec '" + env + "finish-setup needed-c needed-b needed-a' /dev/null < /dev/null")
    machine.succeed("test -e /var/lib/finish-setup-test/a -a -e /var/lib/finish-setup-test/b -a -e /var/lib/finish-setup-test/c")

    # A step without `run`: its instructions, then Enter; still needed.
    status, out = machine.execute("echo | script -qec '" + env + "finish-setup by-hand' /dev/null")
    print(out)
    assert "Create the file manual by hand." in out and "still needed" in out, out
    machine.succeed("touch /var/lib/finish-setup-test/manual")

    # A step in several parts: the answer reaches the later action, as root
    # and as the user root runs it for.
    out = machine.succeed(env + "finish-setup --json < /dev/null | jq -c '.steps[] | select(.name == \"parts\") | .actions' || true")
    assert '{"kind":"ask","title":"A name"}' in out, out
    _, out = machine.execute("(sleep 3; echo bob) | script -qec '" + env + "finish-setup parts' /dev/null")
    print(out)
    assert machine.succeed("cat /var/lib/finish-setup-test/parts") == "bob\n"
    status, out = machine.execute("(sleep 3; echo carol) | script -qec finish-setup-alice\\ mine /dev/null")
    print(out)
    assert machine.succeed("cat /home/alice/mine") == "carol\n"
    assert machine.succeed("stat -c '%U %a' /home/alice/mine") == "alice 600\n"

    # The secret: needed while missing or empty, done once it has content;
    # its step says how (the default instructions name the file).
    out = machine.succeed(env + "finish-setup --list < /dev/null || true")
    assert "Provide the test token (/var/lib/finish-setup-test/token)." in out, out
    assert "/var/lib/finish-setup-test/token is missing or empty." in out, out
    machine.succeed("touch /var/lib/finish-setup-test/token")
    assert "token:" in machine.succeed(env + "finish-setup --list < /dev/null || true")
    machine.succeed("echo s3cret > /var/lib/finish-setup-test/token")
    assert "token:" not in machine.succeed(env + "finish-setup --list < /dev/null || true")

    # A key to back up: needed while there is one not backed up; the run
    # copies it (OSC 52 here) and shows only its end; "y" records its hash.
    assert "backup-key" not in machine.succeed(env + "finish-setup --list < /dev/null || true")
    machine.succeed("echo AGE-SECRET-KEY-1TESTWXYZ > /var/lib/finish-setup-test/key")
    out = machine.succeed(env + "finish-setup --list < /dev/null || true")
    assert "has not been backed up yet" in out, out
    _, out = machine.execute("printf 'y\\n' | script -qec '" + env + "finish-setup backup-key' /dev/null")
    print(out)
    assert "ends …WXYZ" in out and "\x1b]52;c;" in out, out
    assert "AGE-SECRET-KEY-1TESTWXYZ" not in out, "the key was shown"
    assert "backup-key" not in machine.succeed(env + "finish-setup --list < /dev/null || true")
    machine.succeed("ls /var/lib/finish-setup/backed-up/ | grep -q .")
    machine.fail("grep -rq TESTWXYZ /var/lib/finish-setup/backed-up/")
    machine.succeed("echo AGE-SECRET-KEY-1OTHER > /var/lib/finish-setup-test/key")
    assert "changed since it was last backed up" in machine.succeed(env + "finish-setup --list < /dev/null || true")
    machine.succeed("rm /var/lib/finish-setup-test/key")

    # Secrets whose backend the configuration knows: from a store path to the
    # checkout (here alice's, found from sudo), with its owner's keys.
    status, out = machine.execute("(sleep 5; echo l) | script -qec 'env SUDO_USER=alice finish-setup found-sops' /dev/null")
    print(out)
    assert "No checkout of this configuration was found here" in out, out
    machine.succeed("""su - alice -c '
      set -e
      mkdir -p nix-config/secrets .config/sops/age .ssh
      age-keygen -o .config/sops/age/keys.txt
      ssh-keygen -q -t ed25519 -N "" -f .ssh/id_ed25519
      cd nix-config/secrets
      echo "creation_rules: [{ age: $(age-keygen -y ~/.config/sops/age/keys.txt) }]" > .sops.yaml
      echo "other: kept" > box.yaml
      sops encrypt -i box.yaml
      echo "{ \\"found.age\\".publicKeys = [ \\"$(cut -d" " -f1,2 ~/.ssh/id_ed25519.pub)\\" ]; }" > secrets.nix
    '""")
    status, out = machine.execute("(sleep 30; echo; sleep 5; echo l) | script -qec 'env SUDO_USER=alice EDITOR=${editor} finish-setup found-sops' /dev/null")
    print(out)
    assert "/home/alice/nix-config/secrets/box.yaml (as alice)" in out, out
    assert "stopped at 2/2: Rebuild this machine" in out, out
    out = machine.succeed("su - alice -c 'sops decrypt nix-config/secrets/box.yaml'")
    assert out == "other: kept\nfound: by-alice\n", out
    # The same with a passphrase on alice's key: still as alice, and sops asks.
    machine.succeed("""su - alice -c '
      set -e
      cd nix-config/secrets
      echo "other: kept" > box.yaml
      sops encrypt -i box.yaml
      mv ~/.config/sops/age/keys.txt ~/plain-key.txt
    '""")
    machine.succeed("(sleep 5; echo sesame; sleep 5; echo sesame; sleep 5) | script -qec 'su alice -c \"age -p -o /home/alice/.config/sops/age/keys.txt /home/alice/plain-key.txt\"' /dev/null")
    status, out = machine.execute("(sleep 30; echo sesame; sleep 20; echo; sleep 5; echo l) | script -qec 'env SUDO_USER=alice EDITOR=${editor} finish-setup found-sops' /dev/null")
    print(out)
    assert "/home/alice/nix-config/secrets/box.yaml (as alice)" in out, out
    assert "Enter passphrase" in out and "sesame" not in out.split("Enter passphrase")[1], out
    out = machine.succeed("su - alice -c 'SOPS_AGE_KEY_FILE=~/plain-key.txt sops decrypt --extract \"[\\\"found\\\"]\" nix-config/secrets/box.yaml < /dev/null'")
    assert out.strip() == "by-alice", out
    status, out = machine.execute("(sleep 60; echo; sleep 5; echo l) | script -qec 'env SUDO_USER=alice EDITOR=${editor} finish-setup found-age' /dev/null")
    print(out)
    assert "stopped at 2/2: Rebuild this machine" in out, out
    out = machine.succeed("su - alice -c 'age -d -i .ssh/id_ed25519 nix-config/secrets/found.age'")
    assert out == "found: by-alice\n", out
    assert machine.succeed("stat -c %U /home/alice/nix-config/secrets/*") == "alice\n" * 3
    # The rebuild, as far as the steps can tell.
    machine.succeed("mkdir -p /run/secrets /run/agenix && echo x | tee /run/secrets/found /run/agenix/found")

    # Only the broken check left: exit 3.
    status, out = machine.execute(env + "finish-setup --list < /dev/null")
    assert status == 3, (status, out)

    # A switch lists what is pending: the activation a switch runs (test
    # VMs have no switch-to-configuration), as `test` does.
    machine.succeed("rm /var/lib/finish-setup-test/a")
    out = machine.succeed("FINISH_SETUP_TEST=/var/lib/finish-setup-test NIXOS_ACTION=test /run/current-system/activate 2>&1")
    print(out)
    assert "needed-a" in out
  '';
}
