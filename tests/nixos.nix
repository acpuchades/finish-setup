# The NixOS module in a VM: --list and --json, steps run by name (in their
# `after` order, waiting on a needed one), a step done by hand, and the list
# a switch prints.
{ pkgs, module }:

pkgs.testers.runNixOSTest {
  name = "finish-setup";
  nodes.machine = {
    imports = [ module ];
    finish-setup.steps = import ./steps.nix // {
      # Done by hand: shows its instructions, waits for Enter.
      by-hand = {
        description = "A step done by hand.";
        instructions = "Create the file manual by hand.";
        check = ''[ -e "$FINISH_SETUP_TEST/manual" ] || { echo "no manual file"; exit 1; }'';
      };
    };
    environment.variables.FINISH_SETUP_TEST = "/var/lib/finish-setup-test";
    systemd.tmpfiles.rules = [ "d /var/lib/finish-setup-test 0755 root root -" ];
    environment.systemPackages = [
      pkgs.jq
      pkgs.util-linux
    ];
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
    for s in ["done-step=ok", "needed-a=needed", "needed-b=needed", "needed-c=needed", "broken-step=broken", "by-hand=needed"]:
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
