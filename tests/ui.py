"""Drives finish-setup's checklist in a terminal emulator (pyte over a
pseudo-terminal) and checks what it shows and does.

usage: ui.py COMMAND STATE_DIR

The command's steps (tests/steps.nix): done-step (done), needed-a, needed-b
and needed-c (needed until their flag files exist; c after a), broken-step
(a check that fails).
"""

import os
import pty
import select
import struct
import sys
import time
import fcntl
import termios

import pyte

KEYS = {"up": "\x1b[A", "down": "\x1b[B", "space": " ", "enter": "\r", "esc": "\x1b"}
COLS, ROWS = 120, 40


class Term:
    def __init__(self, argv, env):
        self.screen = pyte.Screen(COLS, ROWS)
        self.stream = pyte.ByteStream(self.screen)
        self.pid, self.fd = pty.fork()
        if self.pid == 0:
            os.execvpe(argv[0], argv, env)
        fcntl.ioctl(self.fd, termios.TIOCSWINSZ, struct.pack("HHHH", ROWS, COLS, 0, 0))
        self.status = None

    def pump(self, seconds):
        end = time.time() + seconds
        while time.time() < end and self.status is None:
            r, _, _ = select.select([self.fd], [], [], 0.05)
            if not r:
                continue
            try:
                data = os.read(self.fd, 65536)
            except OSError:
                data = b""
            if not data:
                _, st = os.waitpid(self.pid, 0)
                self.status = os.waitstatus_to_exitcode(st)
                return
            self.stream.feed(data)
            # fzf asks where the cursor is before drawing: answer as a terminal would.
            if b"\x1b[6n" in data:
                c = self.screen.cursor
                os.write(self.fd, f"\x1b[{c.y + 1};{c.x + 1}R".encode())

    def text(self):
        return "\n".join(line.rstrip() for line in self.screen.display)

    def wait_for(self, needle, timeout=30, count=1):
        end = time.time() + timeout
        while time.time() < end:
            if self.text().count(needle) >= count:
                return
            if self.status is not None:
                break
            self.pump(0.1)
        fail(f"never saw {needle!r}")

    def press(self, *keys):
        for k in keys:
            os.write(self.fd, KEYS.get(k, k).encode())
            self.pump(0.3)

    def wait_exit(self, timeout=30):
        end = time.time() + timeout
        while self.status is None and time.time() < end:
            self.pump(0.1)
        if self.status is None:
            fail("did not exit")
        return self.status

    def row(self, name):
        for line in self.screen.display:
            # A checklist row: the name, then its state column.
            if f" {name} " in line and ("needed" in line or "done" in line):
                return line
        fail(f"no checklist row for {name}")


current = None


def fail(msg):
    print(f"FAIL: {msg}", file=sys.stderr)
    if current is not None:
        print("--- screen ---", file=sys.stderr)
        print(current.text(), file=sys.stderr)
    sys.exit(1)


def expect(cond, msg):
    if not cond:
        fail(msg)


def main():
    global current
    command, state = sys.argv[1], sys.argv[2]
    env = dict(os.environ, TERM="xterm-256color", FINISH_SETUP_TEST=state)

    # 1. The checklist: the needed steps marked, the done one hidden, the broken
    #    one listed above and not offered.
    t = current = Term([command], env)
    t.wait_for("Space marks")
    screen = t.text()
    expect("broken-step" in screen.split("Space marks")[0], "the broken step is listed above the checklist")
    expect("1 done, hidden" in screen, "the header counts the hidden done step")
    expect("done-step " not in screen, "the done step is hidden")
    expect("✓ needed-a" in t.row("needed-a"), "needed-a starts marked")
    expect("✓ needed-b" in t.row("needed-b"), "needed-b starts marked")
    expect("✓ needed-c" in t.row("needed-c"), "needed-c starts marked")
    expect("Why it is needed" in screen and "flag a missing" in screen, "the pane explains the highlighted step")

    # 2. Down, Space: needed-b unmarked; the pane follows the cursor.
    t.press("down")
    t.wait_for("flag b missing")
    t.press("space")
    expect("✓" not in t.row("needed-b"), "Space unmarks needed-b")
    t.press("up", "enter")

    # 3. needed-a, then needed-c (after it) ran, needed-b did not.
    t.wait_for("Summary")
    status = t.wait_exit()
    screen = t.text()
    expect(os.path.exists(os.path.join(state, "a")), "needed-a ran")
    expect(not os.path.exists(os.path.join(state, "b")), "needed-b did not run")
    expect(os.path.exists(os.path.join(state, "c")), "needed-c ran once needed-a was done")
    expect(any(l.strip().startswith("done") and "needed-a, needed-c" in l for l in screen.splitlines()), "summary: needed-a done")
    expect(any(l.strip().startswith("not picked") and "needed-b" in l for l in screen.splitlines()), "summary: needed-b not picked")
    expect(any(l.strip().startswith("check failed") and "broken-step" in l for l in screen.splitlines()), "summary: broken-step")
    expect(status == 1, f"exit 1 while a step is needed (got {status})")

    # 4. --all: the done steps too, unmarked; Esc does nothing.
    t = current = Term([command, "--all"], env)
    t.wait_for("Space marks")
    expect("✓" not in t.row("done-step"), "done-step listed, unmarked")
    expect("✓" not in t.row("needed-a"), "needed-a, done now, listed unmarked")
    expect("✓ needed-b" in t.row("needed-b"), "needed-b still marked")
    t.press("esc")
    status = t.wait_exit()
    expect("Nothing done" in t.text(), "Esc does nothing")
    expect(not os.path.exists(os.path.join(state, "b")), "needed-b still not run")
    expect(status == 1, f"exit 1 after Esc (got {status})")

    print("ui: ok")


if __name__ == "__main__":
    main()
