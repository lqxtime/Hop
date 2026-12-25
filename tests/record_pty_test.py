#!/usr/bin/env python3
# -*- coding: utf-8 -*-
"""End-to-end PTY test for hop session recording.

Runs hop list and hop logs in a throwaway sandbox with a fake connection
script, checking connection logs, terminal transcripts, safe rendering, the
record_sessions toggle, and recording deletion.
"""

import fcntl
import os
import pty
import select
import shutil
import stat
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


def wait_status(pid, timeout):
    """Wait for a child with a deadline; return its exit code or None."""
    deadline = time.time() + timeout
    while time.time() < deadline:
        wpid, status = os.waitpid(pid, os.WNOHANG)
        if wpid == pid:
            if os.WIFEXITED(status):
                return os.WEXITSTATUS(status)
            if os.WIFSIGNALED(status):
                return -os.WTERMSIG(status)
            return 1
        time.sleep(0.05)
    return None


def run_hop_pty(env, argv, stages=None, cols=80, rows=24, timeout=12):
    """Run hop in a PTY and send keys as output triggers appear.

    stages is a list of (trigger_bytes, keys_bytes); each stage fires once
    after its trigger appears after the previous trigger's position.
    """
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

def run_hop(env, args, stdin_text=None):
    """Run hop without a PTY and return (code, combined output)."""
    result = subprocess.run(
        [HOP] + args,
        env=env,
        input=None if stdin_text is None else stdin_text.encode("utf-8"),
        stdout=subprocess.PIPE,
        stderr=subprocess.STDOUT,
    )
    return result.returncode, result.stdout.decode("utf-8", errors="replace")


def mode_of(path):
    """Return the low permission bits of a path as an octal integer."""
    return stat.S_IMODE(os.stat(str(path)).st_mode)


def main():
    """Run the recording test suite in a temporary sandbox."""
    sandbox = Path(tempfile.mkdtemp(prefix="hop logs test "))
    try:
        scripts_dir = sandbox / "ssh" / "scripts"
        scripts_dir.mkdir(parents=True)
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
        fake_expect = sandbox / "fake-expect"
        fake_expect.write_text("#!/bin/sh\nexit 22\n")
        fake_expect.chmod(0o700)
        env["HOP_EXPECT_BIN"] = str(fake_expect)

        script = scripts_dir / "ssh-demo"
        script.write_text(
            "#!/bin/sh\n"
            ": <<'HOP_TARGET'\n"
            "spawn /usr/bin/ssh -p 2222 demo@192.0.2.10\n"
            "HOP_TARGET\n"
            "printf 'HELLO-FROM-SESSION\\n'\n"
            "printf '\\033[32mGREEN-OK\\033[0m\\n'\n"
            "printf 'PROGRESS 1\\rPROGRESS 2\\n'\n"
            "printf 'BACK ab\\bX\\n'\n"
            "exit 7\n"
        )
        script.chmod(0o700)

        code, output = run_hop(env, ["logs", "list"])
        check(code == 0, "logs list works before any session")
        check("No session logs yet" in output, "empty logs list explains state")

        code, output = run_hop_pty(env, ["list"], stages=[(b"demo", b"\r")])
        check(code == 7, "recorded connection preserves child exit code")
        check(b"\x1b[1;22r" not in output, "connection leaves the terminal scroll region untouched")

        records_dir = sandbox / "records"
        record_dirs = sorted(path for path in records_dir.glob("*") if path.is_dir())
        check(len(record_dirs) == 1, "one recording directory created")
        record_dir = record_dirs[0]
        check(mode_of(record_dir) == 0o700, "recording directory is mode 700")
        log_file = record_dir / "connection.log"
        terminal_file = record_dir / "terminal.log"
        check(log_file.is_file() and terminal_file.is_file(), "connection log and terminal log exist")
        check(mode_of(log_file) == 0o600 and mode_of(terminal_file) == 0o600, "recording files are mode 600")

        log_text = log_file.read_text()
        for expected in (
            "name=demo",
            "target=demo@192.0.2.10:2222",
            "started_at=",
            "ended_at=",
            "duration_seconds=",
            "exit_code=7",
        ):
            check(expected in log_text, "connection log contains " + expected)
        raw_terminal = terminal_file.read_bytes()
        check(b"HELLO-FROM-SESSION" in raw_terminal, "terminal transcript captured session output")
        check(b"\x1b[32mGREEN-OK\x1b[0m" in raw_terminal, "terminal transcript preserves raw escape sequences")

        code, output = run_hop(env, ["logs", "list"])
        check(code == 0, "logs list succeeds after recording")
        check("demo" in output and "demo@192.0.2.10:2222" in output, "logs list shows server and target")
        check("exit 7" in output, "logs list shows exit code")

        code, output = run_hop(env, ["logs", "show", "1"])
        check(code == 0, "logs show succeeds")
        for expected in (
            "Server   demo",
            "Target   demo@192.0.2.10:2222",
            "Exit     7",
            "Terminal content:",
            "HELLO-FROM-SESSION",
            "GREEN-OK",
            "PROGRESS 2",
            "BACK aX",
        ):
            check(expected in output, "logs show contains " + expected)
        check("\x1b" not in output, "logs show strips terminal escape sequences")
        check("PROGRESS 1" not in output, "logs show applies carriage-return overprinting")

        code, output = run_hop_pty(
            env, ["logs"],
            stages=[
                (b"Session Logs", b"\r"),
                (b"Session Log", b"\x1b"),
                (b"Session Logs", b"\x1b"),
            ],
        )
        check(code == 0, "logs browser exits cleanly with Esc")
        check("Session Logs" in output.decode("utf-8", errors="replace"), "logs browser renders title")
        check("Session Log" in output.decode("utf-8", errors="replace"), "logs browser opens viewer with Enter")
        check("Terminal content" in output.decode("utf-8", errors="replace"), "logs viewer renders transcript")
        listed = output.count(b"Session Logs")
        titles_home = True
        search_from = 0
        while True:
            pos = output.find(b"Session Logs", search_from)
            if pos < 0:
                break
            if b"\x1b[H" not in output[max(0, pos - 200):pos]:
                titles_home = False
            search_from = pos + 1
        check(listed >= 2 and titles_home, "logs list redraws from the top of the screen")

        browse_env = env.copy()
        browse_env["HOP_RECORD_SESSIONS"] = "off"
        code, _ = run_hop_pty(browse_env, ["list"], stages=[(b"demo", b"\r")])
        check(code == 7, "record_sessions off still connects and preserves exit code")
        record_dirs_after = sorted(path for path in records_dir.glob("*") if path.is_dir())
        check(len(record_dirs_after) == 1, "record_sessions off skips creating a recording")

        code, pty_output = run_hop_pty(
            browse_env, ["list", "--filter", "nomatch"],
            stages=[(b"No servers match", b"\x1b")],
        )
        text = pty_output.decode("utf-8", errors="replace")
        check(code == 0 and 'No servers match "nomatch"' in text,
              "list --filter preloads empty picker search")
        check("Search" in text and "nomatch" in text, "list --filter shows preloaded query")
        code, pty_output = run_hop_pty(
            browse_env, ["list", "--filter", "demo"],
            stages=[(b"1/1 matches", b"\r")],
        )
        check(code == 7 and b"HELLO-FROM-SESSION" in pty_output,
              "list --filter connects to the matched script")

        code, output = run_hop(env, ["logs", "remove", "1"], stdin_text="y\n")
        check(code == 0 and "Deleted log" in output, "logs remove deletes after confirmation")
        check(not record_dir.exists(), "logs remove deletes the session directory")

        # -------------------------------------------------------------------
        # Logs filtering, export, prune, and retention auto-cleanup
        # -------------------------------------------------------------------
        now = int(time.time())

        def write_fake_record(dirname, name, target, epoch, exit_code, marker):
            """Create a synthetic recording directory with given metadata."""
            path = records_dir / dirname
            path.mkdir()
            local_started = time.strftime("%Y-%m-%d %H:%M:%S", time.localtime(epoch))
            local_ended = time.strftime("%Y-%m-%d %H:%M:%S", time.localtime(epoch + 5))
            utc_started = time.strftime("%Y-%m-%dT%H:%M:%SZ", time.gmtime(epoch))
            utc_ended = time.strftime("%Y-%m-%dT%H:%M:%SZ", time.gmtime(epoch + 5))
            (path / "connection.log").write_text(
                "# hop connection log\n"
                "id=%s\n" % dirname
                + "name=%s\n" % name
                + "target=%s\n" % target
                + "started_at=%s\n" % utc_started
                + "started_local=%s\n" % local_started
                + "started_epoch=%d\n" % epoch
                + "ended_at=%s\n" % utc_ended
                + "ended_local=%s\n" % local_ended
                + "duration_seconds=5\n"
                + "exit_code=%d\n" % exit_code
            )
            (path / "terminal.log").write_text(marker + "\n")
            return path

        alpha_dir = write_fake_record(
            "20000101-000000-alpha.AAAAAA",
            "alpha",
            "alpha@192.0.2.20:22",
            now - 5 * 86400,
            0,
            "ALPHA-OUTPUT",
        )
        beta_dir = write_fake_record(
            "20000102-000000-beta.BBBBBB",
            "beta",
            "beta@192.0.2.30:22",
            now - 2 * 86400,
            1,
            "BETA-OUTPUT",
        )

        code, output = run_hop(env, ["logs", "list"])
        check(code == 0, "logs list works with multiple records")
        check(output.count("alpha") >= 1 and "beta" in output, "logs list shows synthetic records")

        code, output = run_hop(env, ["logs", "list", "--failed"])
        check(code == 0, "logs list --failed succeeds")
        check("beta@192.0.2.30" in output, "logs list --failed matches failed session")
        check("alpha@192.0.2.20" not in output, "logs list --failed hides successful sessions")

        code, output = run_hop(env, ["logs", "list", "--server", "beta"])
        check(code == 0 and "beta@192.0.2.30" in output, "logs list --server matches name")
        check("alpha@192.0.2.20" not in output, "logs list --server hides other servers")

        code, output = run_hop(env, ["logs", "list", "--exit", "0"])
        check(code == 0, "logs list --exit succeeds")
        check("alpha@192.0.2.20" in output, "logs list --exit matches exit code")
        check("beta@192.0.2.30" not in output, "logs list --exit hides other exit codes")

        code, output = run_hop(env, ["logs", "list", "--limit", "1"])
        check(code == 0 and "beta@192.0.2.30" in output, "logs list --limit keeps newest row")
        check("alpha@192.0.2.20" not in output, "logs list --limit drops older rows")

        since_date = time.strftime("%Y-%m-%d", time.localtime(now - 3 * 86400))
        until_date = since_date
        code, output = run_hop(env, ["logs", "list", "--since", since_date])
        check(code == 0 and "beta@192.0.2.30" in output, "logs list --since includes newer logs")
        check("alpha@192.0.2.20" not in output, "logs list --since excludes older logs")
        code, output = run_hop(env, ["logs", "list", "--until", until_date])
        check(code == 0 and "alpha@192.0.2.20" in output, "logs list --until includes older logs")
        check("beta@192.0.2.30" not in output, "logs list --until excludes newer logs")

        code, output = run_hop(env, ["logs", "list", "--server", "missing"])
        check(code == 0 and "No logs match the filter" in output, "logs list explains empty filter result")

        for bad_args, expected in (
            (["list", "--since", "2026-13-99"], "Invalid date"),
            (["list", "--exit", "abc"], "--exit requires"),
            (["list", "--limit", "0"], "--limit requires"),
            (["list", "--since", "2026-02-02", "--until", "2026-02-01"], "--since must not be later"),
            (["list", "--bogus"], "Unknown option"),
            (["export", "--bogus"], "Unknown option"),
        ):
            code, output = run_hop(env, ["logs"] + bad_args)
            check(code == 1 and expected in output, "logs validates " + " ".join(bad_args))

        code, output = run_hop(env, ["logs", "export", "--failed"])
        check(code == 0, "logs export stdout succeeds")
        check("BETA-OUTPUT" in output and "beta@192.0.2.30" in output,
              "logs export --failed contains failed session")
        check("ALPHA-OUTPUT" not in output, "logs export --failed excludes successful sessions")

        export_path = sandbox / "logs-export.txt"
        code, output = run_hop(env, ["logs", "export", "--server", "beta", "--output", str(export_path)])
        check(code == 0 and "Exported 1 log" in output, "logs export writes file")
        check(export_path.is_file() and "BETA-OUTPUT" in export_path.read_text(),
              "logs export file contains selected log")
        check(mode_of(export_path) == 0o600, "logs export file mode is 600")
        code, output = run_hop(env, ["logs", "export", "--server", "beta", "--output", str(export_path)])
        check(code == 1 and "--force" in output, "logs export refuses existing file")
        code, output = run_hop(env, ["logs", "export", "--limit", "2", "--output", str(export_path), "--force"])
        check(code == 0, "logs export --force overwrites file")
        exported_text = export_path.read_text()
        check("ALPHA-OUTPUT" in exported_text and "BETA-OUTPUT" in exported_text,
              "logs export --limit includes newest matching logs")
        check("=" * 20 in exported_text, "logs export separates multiple logs")

        code, output = run_hop(env, ["logs", "prune", "--older-than", "3", "--dry-run"])
        check(code == 0 and "Would delete 1 log(s) older than 3 day(s)" in output,
              "logs prune --dry-run reports candidates")
        check(alpha_dir.exists(), "logs prune --dry-run deletes nothing")

        code, output = run_hop(env, ["logs", "prune", "--older-than", "3"])
        check(code == 1 and "Confirmation required" in output, "logs prune requires confirmation off tty")

        code, output = run_hop(env, ["logs", "prune", "--older-than", "30"])
        check(code == 0 and "No logs older than 30 day(s)" in output, "logs prune reports no matches")

        code, output = run_hop(env, ["logs", "prune", "--older-than", "3", "--yes"])
        check(code == 0 and "Deleted 1 log(s)" in output, "logs prune deletes with --yes")
        check(not alpha_dir.exists() and beta_dir.exists(), "logs prune removes only old logs")

        code, output = run_hop(env, ["logs", "prune"])
        check(code == 1 and "Specify --older-than DAYS" in output, "logs prune requires age when retention is 0")

        code, output = run_hop(env, ["settings", "set", "log_retention_days", "1"])
        check(code == 0 and "log_retention_days = 1" in output, "settings saves retention for prune")

        gamma_dir = write_fake_record(
            "20000103-000000-gamma.CCCCCC",
            "gamma",
            "gamma@192.0.2.40:22",
            now - 3 * 86400,
            1,
            "GAMMA-OUTPUT",
        )
        code, output = run_hop(env, ["logs", "prune", "--dry-run"])
        check(code == 0 and "Would delete 2 log(s) older than 1 day(s)" in output,
              "logs prune defaults to log_retention_days")
        check(gamma_dir.exists() and beta_dir.exists(), "logs prune default dry-run deletes nothing")

        code, output = run_hop(env, ["logs", "prune", "--yes"])
        check(code == 0 and "Deleted 2 log(s)" in output, "logs prune default deletes old logs")
        check(not gamma_dir.exists() and not beta_dir.exists(), "logs prune default removed old logs")

        # A new recorded session triggers automatic retention cleanup.
        old_auto_dir = write_fake_record(
            "20000104-000000-delta.DDDDDD",
            "delta",
            "delta@192.0.2.50:22",
            now - 2 * 86400,
            0,
            "DELTA-OUTPUT",
        )
        recent_auto_dir = write_fake_record(
            "20000105-000000-epsilon.EEEEEE",
            "epsilon",
            "epsilon@192.0.2.51:22",
            now - 60,
            0,
            "EPSILON-OUTPUT",
        )
        code, pty_output = run_hop_pty(
            env, ["list"], stages=[(b"demo", b"\r")]
        )
        check(code == 7, "retention connection preserves exit code")
        check(not old_auto_dir.exists(), "recording start prunes logs older than retention")
        remaining = sorted(path.name for path in records_dir.glob("*") if path.is_dir())
        check(len(remaining) == 2 and recent_auto_dir.exists(),
              "retention keeps new and recent logs")
        code, output = run_hop(env, ["settings", "set", "log_retention_days", "0"])
        check(code == 0, "settings resets retention for later checks")
    finally:
        shutil.rmtree(str(sandbox), ignore_errors=True)
    return 0


if __name__ == "__main__":
    sys.exit(main())
