"""Steps in several parts, driven in the terminal emulator of ./ui.py.

usage: actions.py COMMAND HOME

The command's steps are tests/actions.nix's.
"""

import json
import os
import subprocess
import sys

import ui
from ui import Term, expect

PASSPHRASE = "open sesame"
SECRET = 'tok-right "quoted"'


def term(argv, env):
    ui.current = Term(argv, env)
    return ui.current


def main():
    command, home = sys.argv[1], sys.argv[2]
    env = dict(os.environ, TERM="xterm-256color")
    env.pop("EDITOR", None)
    env.pop("VISUAL", None)
    exists = lambda name: os.path.exists(os.path.join(home, name))

    def secrets(name="box"):
        out = subprocess.check_output(
            ["sops", "decrypt", "--output-type", "json", f"{home}/secrets/{name}.yaml"],
            env=dict(env, SOPS_AGE_KEY_FILE=f"{home}/age.txt"),
        )
        return json.loads(out)

    # 0. A key with a passphrase: only the change itself asks for it, hidden.
    #    First, so that the step is done for the rest.
    t = term(["age", "-p", "-o", f"{home}/locked.age", f"{home}/age.txt"], env)
    t.wait_for("Enter passphrase")
    t.press(PASSPHRASE, "enter")
    t.wait_for("Confirm passphrase")
    t.press(PASSPHRASE, "enter")
    expect(t.wait_exit() == 0, "the key is locked")
    for again, value in enumerate(["first", "second"]):
        t = term([command, "locked"], env)
        t.wait_for("\n  >", timeout=20)
        screen = t.text()
        expect("✓ Set other in" in screen and "done already" in screen, "a value is seen without decrypting")
        expect("passphrase" not in screen.replace("behind a passphrase", ""), "a check asks for no passphrase")
        t.press(value, "enter")
        t.wait_for("Enter passphrase", timeout=20)
        if again:
            expect("cannot be compared" in t.text(), "a value that cannot be compared is set again")
        t.press(PASSPHRASE, "enter")
        t.wait_for("Summary")
        expect(t.wait_exit() == 1, "other steps are still needed")
        expect(PASSPHRASE not in t.text(), "the passphrase is not shown")
        expect(exists("unlocked"), "the step went through")
        expect(secrets("locked") == {"other": "kept", "deep": {"new": value}}, "the value is set")

    # --json has each step's actions.
    out = subprocess.run([command, "--json"], env=env, stdin=subprocess.DEVNULL, capture_output=True, text=True).stdout
    steps = {s["name"]: s for s in json.loads(out)["steps"]}
    expect([a["kind"] for a in steps["api"]["actions"]] == ["instructions", "ask", "ask", "run", "run", "run"], "kinds in --json")
    expect(steps["api"]["actions"][2]["title"] == "Paste the token", "titles in --json")
    expect(steps["fails"]["actions"] == [], "no actions: an empty list")

    # 1. The pane says what a step takes; Esc does nothing.
    t = term([command], env)
    t.wait_for("What it takes")
    expect("1. Create a token on the site (by hand)" in t.text(), "the pane lists the actions")
    t.press("esc")
    t.wait_exit()

    # 2. A step left halfway: it says where, and the summary too.
    t = term([command, "api"], env)
    t.wait_for("Press Enter once it is done")
    screen = t.text()
    expect("○ 6. Deploy" in screen, "the plan is shown first")
    expect("1/6  Create a token" in screen, "the action's place among them")
    t.press("l", "enter")
    t.wait_for("Summary")
    expect(t.wait_exit() == 1, "exit 1: still needed")
    expect("api (stopped at 1/6: Create a token on the site)" in t.text(), "the summary says where it stopped")

    # 3. Ctrl-C at a hidden prompt leaves the step, and the terminal as it was.
    t = term(["bash", "-c", f"{command} api; stty -a | grep -o ' echo '; echo ended"], env)
    t.wait_for("Press Enter once it is done")
    t.press("enter")
    t.wait_for("typing filters")
    t.press("enter")
    t.wait_for("(hidden) >")
    t.press("\x03")
    t.wait_for("ended")
    t.wait_exit()
    expect("stopped at 3/6" in t.text(), "Ctrl-C leaves the step there")
    expect("\n echo" in t.text(), "the terminal echoes again")

    # 4. The whole of it: choices, a hidden answer refused, then wrong; back
    #    to it from the failure; the value in the sops file.
    t = term([command, "api"], env)
    t.wait_for("Press Enter once it is done")
    t.press("enter")
    t.wait_for("typing filters")
    t.press("enter")
    t.wait_for("(hidden) >")
    expect("✓ Region  fr" in t.text(), "the default choice, from choicesFrom")
    t.press("nope", "enter")
    t.wait_for("A token starts with tok-.")
    t.press("tok-wrong", "enter")
    t.wait_for("It failed (exit 7)")
    t.wait_for("try again")
    screen = t.text()
    expect("9 characters, not shown" in screen and "tok-wrong" not in screen, "the answer is not shown")
    expect("not needed here" in screen, "an action for other machines is passed over")
    expect("▶ 6. Deploy" in screen, "a failure shows where things stand")
    expect(secrets()["api"]["token"] == "tok-wrong", "the value went into the sops file")
    # Back to the question, by its number; left there.
    expect("1-5 back to that one" in screen, "offers the actions before it")
    t.press("3", "enter")
    t.wait_for("3/6  Paste the token", count=2)
    t.press("\x03")
    t.wait_for("Summary")
    t.wait_exit()
    t = term([command, "edit"], env)
    t.wait_for("Do that first?")
    expect("edit comes after api, still needed" in t.text(), "offers the step it comes after")
    fake = os.path.join(home, "editor")
    with open(fake, "w") as f:
        f.write("#!/bin/sh\n[ -e $HOME/edited ] || { touch $HOME/edited; exit 0; }\necho 'extra: added' >> \"$1\"\n")
    os.chmod(fake, 0o755)
    t.press("n", "enter")
    t.wait_for("Summary")
    expect("waits for api" in t.text(), "declined: it waits")
    t.wait_exit()

    # 5. A chain of steps: api and then edit, which opens an editor.
    t = term([command, "edit", "fails"], dict(env, EDITOR=fake))
    t.wait_for("Do that first?")
    t.press("enter")
    t.wait_for("Press Enter once it is done")
    expect("▶ api · ○ edit · ○ fails" in t.text(), "where the walk is, among the steps")
    t.press("enter")
    t.wait_for("typing filters")
    t.press("enter")
    t.wait_for("(hidden) >")
    t.press(SECRET, "enter")
    # The editor closes without a change the first time.
    t.wait_for("It is not done yet")
    t.wait_for("try again")
    screen = t.text()
    expect("File has not changed" in screen and "extra has no value" in screen, "an edit that did not do it says so")
    expect(SECRET not in screen, "the token is never shown")
    expect(secrets() == {"other": "kept", "api": {"token": SECRET}}, "the exact value, the rest kept")
    with open(os.path.join(home, "deployed")) as f:
        expect(f.read() == "fr\n", "the answers reach a later action")
    t.press("r", "enter")
    t.wait_for("Not on this machine")
    expect("On laptop, run:" in t.text(), "another machine's file: what to do there")
    t.wait_for("Press Enter once it is done")
    t.press("enter")
    t.wait_for("> abc")
    t.press("d", "enter")
    # A plain run that fails: offered again.
    t.wait_for("Try it again?")
    t.press("y", "enter")
    t.wait_for("Summary")
    expect(t.wait_exit() == 0, "exit 0: nothing left")
    expect("api, edit, fails" in t.text(), "the summary has all three")
    expect(secrets()["extra"] == "added", "the edit is in the sops file")
    with open(os.path.join(home, "noted")) as f:
        expect(f.read() == "abcd\n", "the default, edited")
    expect(os.stat(os.path.join(home, "noted")).st_mode & 0o777 == 0o600, "written for its owner alone")
    expect(not exists("wrong"), "the action that does not apply did not run")

    # 6. Again: what is done already is passed over, but not over another
    #    answer; and back at the question, the new one replaces it.
    os.remove(os.path.join(home, "deployed"))
    t = term([command, "api"], env)
    t.wait_for("Press Enter once it is done")
    t.press("enter")
    t.wait_for("typing filters")
    t.press("enter")
    t.wait_for("(hidden) >")
    t.press("tok-bad", "enter")
    t.wait_for("try again")
    expect("api.token has another value" in t.text(), "a new answer replaces the stored one")
    t.press("3", "enter")
    t.wait_for("3/6  Paste the token", count=2)
    t.wait_for("(hidden) >", count=2)
    t.press(SECRET, "enter")
    t.wait_for("Summary")
    expect(t.wait_exit() == 0 and exists("deployed"), "back to the question, answered again")
    expect(secrets()["api"]["token"] == SECRET, "the new answer is the one stored")

    os.remove(os.path.join(home, "deployed"))
    t = term([command, "api"], env)
    t.wait_for("Press Enter once it is done")
    t.press("enter")
    t.wait_for("typing filters")
    t.press("enter")
    t.wait_for("(hidden) >")
    t.press(SECRET, "enter")
    t.wait_for("Summary")
    expect("done already" in t.text() and t.wait_exit() == 0, "the same answer: nothing to store")

    print("actions: ok")


main()
