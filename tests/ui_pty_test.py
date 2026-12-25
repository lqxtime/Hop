#!/usr/bin/env python3
# -*- coding: utf-8 -*-
"""End-to-end PTY tests for the main menu, Tools flows, picker palette, logs
search, and monitor history views."""

import fcntl
import os
import pty
import re
import select
import struct
import subprocess
import sys
import tempfile
import termios
import time
from pathlib import Path

REPO_DIR = Path(__file__).resolve().parent.parent
HOP = str(REPO_DIR / "hop")


def fail(message):
    """Print a failure and exit nonzero."""
    sys.stderr.write("FAIL  " + message + "\n")
    raise SystemExit(1)


def check(condition, message):
    """Print an ok line or fail with the given message."""
    if not condition:
        fail(message)
    print("  ok  " + message)


def run_hop_pty(env, argv, stages=None, cols=90, rows=28, timeout=12):
    """Run hop in a PTY and send keys after output triggers appear."""
    if stages is None:
        stages = []
    pid, master = pty.fork()
    if pid == 0:
        os.execve(HOP, [HOP] + list(argv), env)
    fcntl.ioctl(master, termios.TIOCSWINSZ, struct.pack("HHHH", rows, cols, 0, 0))
    output = b""
    stage = 0
    position = 0
    deadline = time.time() + timeout
    status = None
    while time.time() < deadline:
        ready, _, _ = select.select([master], [], [], 0.05)
        if ready:
            try:
                data = os.read(master, 65536)
            except OSError:
                data = b""
            if data:
                output += data
        while stage < len(stages):
            trigger, keys = stages[stage]
            index = output.find(trigger, position)
            if index < 0:
                break
            position = index + len(trigger)
            time.sleep(0.15)
            os.write(master, keys)
            stage += 1
        wpid, raw_status = os.waitpid(pid, os.WNOHANG)
        if wpid == pid:
            status = raw_status
            break
    if status is None:
        os.kill(pid, 9)
        _, status = os.waitpid(pid, 0)
        try:
            os.close(master)
        except OSError:
            pass
        fail("hop timed out: " + " ".join(argv) + " :: " + repr(output[-500:]))
    try:
        os.close(master)
    except OSError:
        pass
    if os.WIFEXITED(status):
        return os.WEXITSTATUS(status), output
    return -os.WTERMSIG(status), output


def write_script(path, body):
    """Write an executable structured key-auth script fixture."""
    header = (
        "#!/bin/sh\n"
        "# hop-profile: 1\n"
        "# hop-user: demo\n"
        "# hop-host: 192.0.2.10\n"
        "# hop-port: 22\n"
        "# hop-auth: key\n"
        "# hop-identity: /tmp/hop-ui-id\n"
    )
    path.write_text(header + body)
    path.chmod(0o700)


def make_env(sandbox):
    """Build an isolated environment for UI tests."""
    scripts_dir = sandbox / "ssh" / "scripts"
    scripts_dir.mkdir(parents=True, exist_ok=True)
    env = os.environ.copy()
    env.update(
        {
            "HOP_SSH_DIR": str(sandbox / "ssh"),
            "HOP_SCRIPTS_DIR": str(scripts_dir),
            "HOP_CONFIG_FILE": str(sandbox / "config"),
            "HOP_STATE_DIR": str(sandbox),
            "HOP_REMOTE_TIMEOUT": "1",
            "TERM": "xterm-256color",
        }
    )
    env.pop("HOP_RECORD_SESSIONS", None)
    return env, scripts_dir


def test_menus(env, sandbox):
    """Verify the flat numbered main menu, Tools screen, and Quick screen."""
    scripts_dir = sandbox / "ssh" / "scripts"
    write_script(scripts_dir / "ssh-alpha", "echo ALPHA\n")
    write_script(scripts_dir / "ssh-beta", "echo BETA\n")

    code, output = run_hop_pty(
        env,
        [],
        stages=[
            (b"Settings", b"7"),
            (b"Key deploy", b"\x1b"),
            (b"Settings", b"\x1b"),
        ],
    )
    text = output.decode("utf-8", errors="replace")
    plain = re.sub(r"\x1b\[[0-9;]*[A-Za-z]", "", text)
    check(code == 0, "main menu and Tools exit cleanly")
    for label in ("1. Link", "2. Quick", "3. Add", "4. Monitor", "5. Logs", "6. Edit", "7. Tools", "8. Settings"):
        check(label in plain, "main menu shows " + label)
    check("Workspace" not in plain and "Servers" not in plain, "main menu keeps flat numbered rows")
    check("Run" in text and "Batch" in text and "Tunnels" in text and "AI explain" in text, "Tools screen lists operations")

    code, output = run_hop_pty(
        env,
        [],
        stages=[
            (b"Settings", b"2"),
            (b"Target (", b"\r"),
            (b"Settings", b"\x1b"),
        ],
    )
    text = output.decode("utf-8", errors="replace")
    check(code == 0, "Quick flow cancels back to the main menu")
    check("Quick connect" in text and "one-off session" in text, "Quick flow renders its screen")


def test_tools_flows(env, sandbox):
    """Exercise Run, Batch, and Tunnel flows from the Tools menu."""
    scripts_dir = sandbox / "ssh" / "scripts"
    write_script(scripts_dir / "ssh-alpha", "echo ALPHA\n")
    with (scripts_dir / "ssh-alpha").open("a", encoding="utf-8") as handle:
        handle.write("# hop-forward-local: 8080:127.0.0.1:80\n")
    write_script(scripts_dir / "ssh-beta", "echo BETA\n")

    code, output = run_hop_pty(
        env,
        [],
        stages=[
            (b"Settings", b"7"),
            (b"Operations", b"1"),
            (b"alpha", b"\r"),
            (b"Command to run on alpha:", b"echo hi\r"),
            (b"Press Enter to return", b"\r"),
            (b"Operations", b"\x1b"),
            (b"Settings", b"\x1b"),
        ],
        timeout=15,
    )
    text = output.decode("utf-8", errors="replace")
    check(code == 0, "Tools Run flow returns to the menu and exits")
    check("ALPHA" in text, "Tools Run executes the remote command")

    code, output = run_hop_pty(
        env,
        [],
        stages=[
            (b"Settings", b"7"),
            (b"Operations", b"2"),
            (b"Batch command", b"a\r"),
            (b"Command:", b"echo hi\r"),
            (b"Timeout seconds", b"\r"),
            (b"Proceed?", b"y\r"),
            (b"Press Enter to return", b"\r"),
            (b"Operations", b"\x1b"),
            (b"Settings", b"\x1b"),
        ],
        timeout=20,
    )
    text = output.decode("utf-8", errors="replace")
    check(code == 0, "Tools Batch flow returns to the menu and exits")
    check("ALPHA" in text and "BETA" in text, "Tools Batch runs on both hosts")

    code, output = run_hop_pty(
        env,
        [],
        stages=[
            (b"Settings", b"7"),
            (b"Operations", b"6"),
            (b"Tunnel controls", b"\x1b"),
            (b"Press Enter to return", b"\r"),
            (b"Operations", b"\x1b"),
            (b"Settings", b"\x1b"),
        ],
        timeout=15,
    )
    text = output.decode("utf-8", errors="replace")
    check(code == 0, "Tools Tunnel manager exits back to the menu")
    check("8080" in text and "stopped" in text, "Tunnel manager lists saved forwards")


def test_picker_palette(env, sandbox):
    """Open the Ctrl+K palette and run Clone through it."""
    scripts_dir = sandbox / "ssh" / "scripts"
    write_script(scripts_dir / "ssh-alpha", "echo ALPHA\n")
    write_script(scripts_dir / "ssh-beta", "echo BETA\n")

    code, output = run_hop_pty(
        env,
        ["list"],
        stages=[
            (b"alpha", b"\x0b"),
            (b"Choose an action", b"\x1b[B" * 8 + b"\r"),
            (b"New profile name:", b"clonea\r"),
            (b"Press Enter to return", b"\r"),
            (b"Connect", b"\x1b"),
        ],
    )
    text = output.decode("utf-8", errors="replace")
    check(code == 0, "picker exits cleanly after palette clone")
    check("Actions" in text and "Run command" in text and "Clone profile" in text, "Ctrl+K palette lists actions")
    check((scripts_dir / "ssh-clonea").is_file(), "palette Clone action creates the new profile")
    check("Cloned alpha" in text, "palette Clone action reports success")


def test_logs_search_and_explain(env, sandbox):
    """Search log content, open the viewer, and cancel an AI explanation."""
    scripts_dir = sandbox / "ssh" / "scripts"
    write_script(scripts_dir / "ssh-alpha", "echo ALPHA-SESSION-LINE\nexit 0\n")
    write_script(scripts_dir / "ssh-beta", "echo BETA-ONLY-MARKER\nexit 7\n")

    code, _ = run_hop_pty(env, ["list", "--filter", "alpha"], stages=[(b"alpha", b"\r")])
    check(code == 0, "alpha connection recorded")
    code, _ = run_hop_pty(env, ["list", "--filter", "beta"], stages=[(b"beta", b"\r")])
    check(code == 7, "beta connection recorded with its exit code")

    code, output = run_hop_pty(
        env,
        ["logs"],
        stages=[
            (b"SSH Logs", b"/ALPHA-SESSION-LINE\r"),
            (b"1 of 2 logs", b"\r"),
            (b"Session Log", b"a"),
            (b"Send this context", b"n\r"),
            (b"Press Enter to return", b"\r"),
            (b"Session Log", b"\x1b"),
            (b"SSH Logs", b"\x1b"),
        ],
        timeout=15,
    )
    text = output.decode("utf-8", errors="replace")
    check(code == 0, "logs browser exits cleanly after search and explanation")
    check("1 of 2 logs" in text, "logs search filters the list")
    check("Terminal content:" in text, "filtered log opens in the viewer")
    check("Context to send to the AI provider" in text, "viewer A opens the AI explain context")
    check("Cancelled" in text, "AI explain cancellation is shown")


def test_monitor_history(env, sandbox):
    """Seed one monitor record and open the History view."""
    scripts_dir = sandbox / "ssh" / "scripts"
    write_script(scripts_dir / "ssh-alpha", "echo ok\n")
    history_dir = sandbox / "monitor-history"
    history_dir.mkdir(parents=True, exist_ok=True)
    now = int(time.time())
    (history_dir / "alpha.log").write_text(
        f"{now}|ok|88|42|55|61|17|-\n",
        encoding="utf-8",
    )

    code, output = run_hop_pty(
        env,
        ["monitor"],
        stages=[
            (b"Status", b"h"),
            (b"latest 50 samples", b"\x1b"),
            (b"Status", b"\x1b"),
        ],
        timeout=15,
    )
    text = output.decode("utf-8", errors="replace")
    check(code == 0, "monitor exits cleanly after History view")
    check("History" in text, "monitor H opens the History view")
    check("42%" in text and "88" in text, "monitor History renders saved samples")


def main():
    """Run all UI PTY tests in fresh sandboxes."""
    checks = [
        ("menus", test_menus),
        ("tools flows", test_tools_flows),
        ("picker palette", test_picker_palette),
        ("logs search and explain", test_logs_search_and_explain),
        ("monitor history", test_monitor_history),
    ]
    for name, fn in checks:
        sandbox = Path(tempfile.mkdtemp(prefix="hop ui test "))
        try:
            env, _ = make_env(sandbox)
            print("  --  " + name)
            fn(env, sandbox)
        finally:
            subprocess.run(["rm", "-rf", str(sandbox)], check=False)
    print("UI PTY tests passed")
    return 0


if __name__ == "__main__":
    sys.exit(main())
