#!/usr/bin/env python3
# -*- coding: utf-8 -*-
"""End-to-end PTY test for generated password profiles and host-key prompts.

Generates a structured password profile against fake keyring and ssh binaries,
then runs the script in a PTY to verify that an unknown host key requires an
explicit yes/no answer before the password from the keyring is sent.
"""

import fcntl
import os
import platform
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
PASSWORD = "hunter2-secret"

FAKE_SSH = r"""#!/bin/sh
target=""
for arg in "$@"; do
    case "$arg" in
        *@*) target=$arg ;;
    esac
done
if [ "${FAKE_SSH_KNOWN:-}" != "1" ]; then
    printf "The authenticity of host '%s' can't be established.\n" "$target" >&2
    printf "Are you sure you want to continue connecting (yes/no/[fingerprint])? " >&2
    IFS= read -r answer || exit 255
    printf '%s' "$answer" > "$FAKE_SSH_ANSWER_FILE"
    if [ "$answer" != "yes" ]; then
        printf "Host key verification failed.\n" >&2
        exit 255
    fi
fi
printf "%s's password: " "$target"
IFS= read -r password || exit 255
printf '%s' "$password" > "$FAKE_SSH_PASSWORD_FILE"
printf "\nlogin-ok\n"
exit 0
"""

FAKE_SFTP = r"""#!/bin/sh
target=""
for arg in "$@"; do
    case "$arg" in
        *@*) target=$arg ;;
    esac
done
if [ "${FAKE_SFTP_KNOWN:-}" != "1" ]; then
    printf "The authenticity of host '%s' can't be established.\n" "$target" >&2
    printf "Are you sure you want to continue connecting (yes/no/[fingerprint])? " >&2
    IFS= read -r answer || exit 255
    printf '%s' "$answer" > "$FAKE_SFTP_ANSWER_FILE"
    if [ "$answer" != "yes" ]; then
        printf "Host key verification failed.\n" >&2
        exit 255
    fi
fi
stty -echo 2>/dev/null || true
printf "%s's password: " "$target"
IFS= read -r password || exit 255
stty echo 2>/dev/null || true
printf '%s' "$password" > "$FAKE_SFTP_PASSWORD_FILE"
printf "\nSFTP-OK %s\n" "$*"
exit 0
"""

FAKE_SECURITY = r"""#!/bin/sh
mode=$1
shift
service=""
password=""
show=0
while [ $# -gt 0 ]; do
    case "$1" in
        -a | -s)
            name=$1
            value=$2
            shift
            if [ "$name" = "-s" ]; then
                service=$value
            fi
            ;;
        -w)
            if [ "$mode" = "add-generic-password" ]; then
                password=$2
                shift
            else
                show=1
            fi
            ;;
    esac
    shift
done
file="$FAKE_KEYRING_DIR/$service"
case "$mode" in
    add-generic-password)
        printf '%s' "$password" > "$file"
        exit 0
        ;;
    find-generic-password)
        if [ "$show" -eq 1 ] && [ -r "$file" ]; then
            cat "$file"
            exit 0
        fi
        exit 44
        ;;
    delete-generic-password)
        if [ -e "$file" ]; then
            rm -f "$file"
            exit 0
        fi
        exit 44
        ;;
esac
exit 1
"""

FAKE_SECRET_TOOL = r"""#!/bin/sh
command=$1
shift
service=""
while [ $# -gt 0 ]; do
    case "$1" in
        service)
            service=$2
            shift
            ;;
    esac
    shift
done
file="$FAKE_KEYRING_DIR/$service"
case "$command" in
    store)
        cat > "$file"
        exit 0
        ;;
    lookup)
        if [ -r "$file" ]; then
            cat "$file"
            exit 0
        fi
        exit 1
        ;;
    clear)
        rm -f "$file"
        exit 0
        ;;
esac
exit 1
"""


def fail(message):
    """Print a failure and exit nonzero."""
    sys.stderr.write("FAIL  " + message + "\n")
    raise SystemExit(1)


def check(condition, message):
    """Print an ok line or fail with the given message."""
    if not condition:
        fail(message)
    print("  ok  " + message)


def run_hop_pty(env, argv, stages=None, cols=80, rows=24, timeout=15):
    """Run a command in a PTY and send keys after output triggers appear."""
    if stages is None:
        stages = []
    pid, master = pty.fork()
    if pid == 0:
        os.execve(argv[0], argv, env)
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
        fail("command timed out: " + " ".join(argv) + " :: " + repr(output[-500:]))
    try:
        os.close(master)
    except OSError:
        pass
    if os.WIFEXITED(status):
        return os.WEXITSTATUS(status), output
    return -os.WTERMSIG(status), output


def write_executable(path, text):
    """Write an executable script fixture."""
    path.write_text(text)
    path.chmod(0o700)


def main():
    """Generate a password profile and verify host-key confirmation behavior."""
    expect_bin = shutil.which("expect") or "/usr/bin/expect"
    if not os.access(expect_bin, os.X_OK):
        print("  skip  password profile PTY tests (expect missing)")
        return 0

    sandbox = Path(tempfile.mkdtemp(prefix="hop profile test "))
    try:
        scripts_dir = sandbox / "ssh" / "scripts"
        scripts_dir.mkdir(parents=True)
        keyring_dir = sandbox / "keyring"
        keyring_dir.mkdir()
        fake_ssh = sandbox / "fake-ssh"
        write_executable(fake_ssh, FAKE_SSH)
        env = os.environ.copy()
        env.update(
            {
                "HOP_SSH_DIR": str(sandbox / "ssh"),
                "HOP_SCRIPTS_DIR": str(scripts_dir),
                "HOP_CONFIG_FILE": str(sandbox / "config"),
                "HOP_STATE_DIR": str(sandbox),
                "HOP_RECORD_SESSIONS": "off",
                "HOP_EXPECT_BIN": expect_bin,
                "HOP_SSH_BIN": str(fake_ssh),
                "FAKE_KEYRING_DIR": str(keyring_dir),
                "USER": "hopuser",
                "TERM": "xterm-256color",
            }
        )
        is_macos = platform.system() == "Darwin"
        if is_macos:
            fake_keyring = sandbox / "fake-security"
            write_executable(fake_keyring, FAKE_SECURITY)
            env["HOP_SECURITY_BIN"] = str(fake_keyring)
        else:
            fake_keyring = sandbox / "fake-secret-tool"
            write_executable(fake_keyring, FAKE_SECRET_TOOL)
            env["HOP_SECRET_TOOL_BIN"] = str(fake_keyring)

        generator = (
            'source "$1/lib/core/common.sh"\n'
            "profile_reset\n"
            "PROFILE_NAME=pwbox\n"
            "PROFILE_USER=deploy\n"
            "PROFILE_HOST=192.0.2.80\n"
            "PROFILE_PORT=2222\n"
            "PROFILE_AUTH=password\n"
            "PROFILE_PROXY_JUMP=ops@bastion\n"
            'install_profile_script keyring_store_password 1 "$2"\n'
        )
        result = subprocess.run(
            ["bash", "-c", generator, "bash", str(REPO_DIR), PASSWORD],
            env=env,
            stdout=subprocess.PIPE,
            stderr=subprocess.PIPE,
        )
        output = (result.stdout + result.stderr).decode("utf-8", errors="replace")
        check(result.returncode == 0, "password profile generation succeeds: " + output.strip())
        script = scripts_dir / "ssh-pwbox"
        check(script.is_file(), "password profile script exists")
        check(stat.S_IMODE(script.stat().st_mode) == 0o700, "password script mode is 700")
        script_text = script.read_text()
        check(PASSWORD not in script_text, "generated password script never stores the password")
        check("# hop-profile: 1" in script_text, "password script stores profile marker")
        check("# hop-auth: password" in script_text, "password script stores password auth")
        check("# hop-proxy-jump: ops@bastion" in script_text, "password script stores proxyjump")
        check("Continue connecting and add this host key?" in script_text, "password script asks before accepting host keys")
        check('send "yes\\r"' in script_text, "password script sends yes only after confirmation")

        answer_file = sandbox / "answer.txt"
        password_file = sandbox / "password.txt"

        run_env = env.copy()
        run_env["FAKE_SSH_ANSWER_FILE"] = str(answer_file)
        run_env["FAKE_SSH_PASSWORD_FILE"] = str(password_file)
        code, pty_output = run_hop_pty(
            run_env,
            [str(script)],
            stages=[(b"Continue connecting and add this host key? (yes/no): ", b"yes\r")],
        )
        text = pty_output.decode("utf-8", errors="replace")
        check(code == 0, "confirmed host key connection exits 0: " + text[-300:])
        check("host key is not in known_hosts" in text, "script reports unknown host key")
        check(answer_file.read_text() == "yes" if answer_file.exists() else False, "script forwards yes to ssh")
        check(password_file.read_text() == PASSWORD if password_file.exists() else False, "script sends keyring password after confirmation")
        check("login-ok" in text, "connection output is shown after authentication")

        answer_file.unlink(missing_ok=True)
        password_file.unlink(missing_ok=True)
        code, pty_output = run_hop_pty(
            run_env,
            [str(script)],
            stages=[(b"Continue connecting and add this host key? (yes/no): ", b"no\r")],
        )
        text = pty_output.decode("utf-8", errors="replace")
        check(code == 1, "rejected host key exits nonzero")
        check("host key was not accepted" in text, "script reports rejected host key")
        check(not password_file.exists(), "script does not send password after host key rejection")

        known_env = run_env.copy()
        known_env["FAKE_SSH_KNOWN"] = "1"
        code, pty_output = run_hop_pty(known_env, [str(script)])
        text = pty_output.decode("utf-8", errors="replace")
        check(code == 0, "known host connection exits 0: " + text[-300:])
        check("host key is not in known_hosts" not in text, "known host skips confirmation prompt")
        check(password_file.read_text() == PASSWORD if password_file.exists() else False, "known host still authenticates with keyring password")

        fake_sftp = sandbox / "fake-sftp"
        write_executable(fake_sftp, FAKE_SFTP)
        sftp_answer_file = sandbox / "sftp-answer.txt"
        sftp_password_file = sandbox / "sftp-password.txt"
        transfer_env = env.copy()
        transfer_env.update(
            {
                "HOP_SFTP_BIN": str(fake_sftp),
                "FAKE_SFTP_ANSWER_FILE": str(sftp_answer_file),
                "FAKE_SFTP_PASSWORD_FILE": str(sftp_password_file),
            }
        )
        code, pty_output = run_hop_pty(
            transfer_env,
            [HOP, "sftp", "pwbox", "/var/log"],
            stages=[(b"Continue connecting and add this host key? (yes/no): ", b"yes\r")],
        )
        text = pty_output.decode("utf-8", errors="replace")
        check(code == 0, "confirmed transfer host key exits 0: " + text[-300:])
        check("host key is not in known_hosts" in text, "transfer reports unknown host key")
        check(sftp_answer_file.read_text() == "yes" if sftp_answer_file.exists() else False, "transfer forwards yes to sftp")
        check(sftp_password_file.read_text() == PASSWORD if sftp_password_file.exists() else False, "transfer sends keyring password after confirmation")
        check("SFTP-OK" in text, "transfer output is shown after authentication")
        check("-P 2222" in text and "ProxyJump=ops@bastion" in text and "deploy@192.0.2.80:/var/log" in text, "transfer passes profile options and remote path")
        check(PASSWORD not in text, "transfer never echoes the password")

        sftp_answer_file.unlink(missing_ok=True)
        sftp_password_file.unlink(missing_ok=True)
        code, pty_output = run_hop_pty(
            transfer_env,
            [HOP, "sftp", "pwbox", "/var/log"],
            stages=[(b"Continue connecting and add this host key? (yes/no): ", b"no\r")],
        )
        text = pty_output.decode("utf-8", errors="replace")
        check(code == 1, "rejected transfer host key exits nonzero")
        check("host key was not accepted" in text, "transfer reports rejected host key")
        check(not sftp_password_file.exists(), "transfer does not send password after host key rejection")

        known_transfer_env = transfer_env.copy()
        known_transfer_env["FAKE_SFTP_KNOWN"] = "1"
        code, pty_output = run_hop_pty(known_transfer_env, [HOP, "sftp", "pwbox", "/var/log"])
        text = pty_output.decode("utf-8", errors="replace")
        check(code == 0, "known host transfer exits 0: " + text[-300:])
        check("host key is not in known_hosts" not in text, "known host transfer skips confirmation prompt")
        check(sftp_password_file.read_text() == PASSWORD if sftp_password_file.exists() else False, "known host transfer authenticates with keyring password")
    finally:
        shutil.rmtree(str(sandbox), ignore_errors=True)
    return 0


if __name__ == "__main__":
    sys.exit(main())
