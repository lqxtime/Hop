#!/usr/bin/env python3
"""Tests for SFTP batch commands, host-key trust, key list, logs HTML/JSON,
and the local web console."""

import http.cookiejar
import json
import os
import re
import shutil
import stat
import subprocess
import sys
import tempfile
import textwrap
import time
import urllib.error
import urllib.parse
import urllib.request
from pathlib import Path

REPO = Path(__file__).resolve().parent.parent
HOP = str(REPO / "hop")
FAILURES = []


def check(label, condition, detail=""):
    if condition:
        print(f"  ok  {label}")
    else:
        FAILURES.append(label)
        print(f"FAIL  {label}: {detail}")


def run(cmd, env, cwd=None):
    return subprocess.run(cmd, env=env, cwd=cwd, text=True, capture_output=True, timeout=90)


def write_exec(path, content, mode=0o700):
    path.parent.mkdir(parents=True, exist_ok=True)
    path.write_text(textwrap.dedent(content))
    path.chmod(mode)


def main():
    sandbox = Path(tempfile.mkdtemp(prefix="hop-advanced-"))
    try:
        home = sandbox / "home"
        ssh_dir = home / ".ssh"
        scripts_dir = ssh_dir / "scripts"
        records_dir = sandbox / "records"
        for path in (ssh_dir, scripts_dir, records_dir):
            path.mkdir(parents=True, exist_ok=True)
        env = os.environ.copy()
        env.update(
            {
                "HOME": str(home),
                "HOP_SSH_DIR": str(ssh_dir),
                "HOP_SCRIPTS_DIR": str(scripts_dir),
                "HOP_CONFIG_FILE": str(sandbox / "config"),
                "HOP_STATE_DIR": str(sandbox / "state"),
                "HOP_RECORDS_DIR": str(records_dir),
                "HOP_RECORD_SESSIONS": "off",
                "NO_COLOR": "1",
                "HOP_SECRET_TOOL_BIN": str(sandbox / "missing-secret-tool"),
                "HOP_SECURITY_BIN": str(sandbox / "missing-security"),
            }
        )
        (sandbox / "state").mkdir(exist_ok=True)
        expect_bin = shutil.which("expect")
        if expect_bin:
            env["HOP_EXPECT_BIN"] = expect_bin

        key_path = ssh_dir / "id_test"
        via_ssh_keygen = run(
            ["ssh-keygen", "-q", "-t", "ed25519", "-N", "", "-f", str(key_path)], env
        )
        check("ssh-keygen creates test key", via_ssh_keygen.returncode == 0, via_ssh_keygen.stderr)

        created = run(
            [
                HOP,
                "create",
                "demo",
                "tester",
                "example.com",
                "--port",
                "2222",
                "--auth",
                "key",
                "--identity",
                str(key_path),
            ],
            env,
        )
        check("create key profile", created.returncode == 0, created.stderr + created.stdout)

        pub_parts = (ssh_dir / "id_test.pub").read_text().split()
        public_blob = f"{pub_parts[0]} {pub_parts[1]}"
        keyscan_file = sandbox / "keyscan.out"
        keyscan_file.write_text(f"example.com {public_blob}\n")
        fake_keyscan = sandbox / "fake-keyscan"
        write_exec(fake_keyscan, f"#!/bin/sh\ncat {keyscan_file}\n")
        env["HOP_SSH_KEYSCAN_BIN"] = str(fake_keyscan)

        # ---------------------------------------------------------------- trust
        print("  -- host key trust --")
        res = run([HOP, "trust", "list", "--json"], env)
        check("trust list json exits 0", res.returncode == 0, res.stderr)
        trust = json.loads(res.stdout)
        check("trust list shows missing host key", trust and trust[0]["status"] == "missing", res.stdout)
        res = run([HOP, "trust", "scan", "demo"], env)
        check("trust scan shows fingerprint", res.returncode == 0 and "SHA256:" in res.stdout, res.stderr + res.stdout)
        res = run([HOP, "trust", "trust", "demo"], env)
        check("trust trust requires confirmation non-interactively", res.returncode != 0 and "Confirmation required" in res.stderr, res.stderr)
        res = run([HOP, "trust", "trust", "demo", "--yes"], env)
        check("trust trust --yes adds host key", res.returncode == 0, res.stderr + res.stdout)
        known = (ssh_dir / "known_hosts").read_text()
        check("known_hosts has non-default port lookup", "[example.com]:2222 ssh-ed25519" in known, known)
        res = run([HOP, "trust", "list", "--json"], env)
        trust = json.loads(res.stdout)
        check("trust list now trusted", trust[0]["status"] == "trusted" and trust[0]["fingerprints"], res.stdout)
        res = run([HOP, "trust", "show", "demo"], env)
        check("trust show prints fingerprint", res.returncode == 0 and "SHA256:" in res.stdout, res.stderr)
        res = run([HOP, "trust", "forget", "demo", "--yes"], env)
        check("trust forget removes host key", res.returncode == 0, res.stderr)
        res = run([HOP, "trust", "list", "--json"], env)
        check("trust list shows missing after forget", json.loads(res.stdout)[0]["status"] == "missing", res.stdout)
        res = run([HOP, "trust", "trust", "demo", "--yes"], env)
        check("trust trust can re-add after forget", res.returncode == 0, res.stderr)

        # -------------------------------------------------------------- key list
        print("  -- key manager --")
        res = run([HOP, "key", "list", "--json"], env)
        check("key list json exits 0", res.returncode == 0, res.stderr)
        keys = json.loads(res.stdout)
        entry = next((k for k in keys if k["path"] == str(ssh_dir / "id_test.pub")), None)
        check("key list finds profile key", entry is not None, res.stdout)
        if entry:
            check("key list fingerprint and profile", entry["fingerprint"].startswith("SHA256:") and "demo" in entry["profiles"], str(entry))
        res = run([HOP, "key", "list"], env)
        check("key list shows used by profile", "used by demo" in res.stdout, res.stdout)

        # -------------------------------------------------------------- SFTP batch
        print("  -- SFTP batch operations --")
        capture = sandbox / "sftp-capture.log"
        fake_sftp = sandbox / "fake-sftp"
        write_exec(
            fake_sftp,
            f'''#!/usr/bin/env python3
import os, shlex, sys
capture = {str(capture)!r}
args = sys.argv[1:]
batch = None
i = 0
while i < len(args):
    if args[i] in ("-b",):
        batch = args[i + 1]
        i += 2
    elif args[i] in ("-o", "-i", "-P", "-J", "-F"):
        i += 2
    elif args[i].startswith("-"):
        i += 1
    else:
        i += 1
if not batch:
    sys.stderr.write("missing -b\\n")
    sys.exit(2)
lines = [line.strip() for line in open(batch) if line.strip()]
with open(capture, "a") as log:
    log.write(repr(args) + "\\n")
    log.write("BATCH:" + "|".join(lines) + "\\n")
for line in lines:
    tokens = shlex.split(line)
    cmd = tokens[0]
    if cmd == "ls":
        print("drwxr-xr-x    2 user group 4096 Jan  1 12:00 docs")
        print("-rw-r--r--    1 user group  123 Jan  1 12:00 hello world.txt")
    elif cmd == "get":
        open(tokens[-1], "w").write("remote-content")
    elif cmd == "put":
        if not os.path.exists(tokens[-2]):
            sys.stderr.write("local missing\\n")
            sys.exit(1)
    elif cmd in ("mkdir", "rmdir", "rm"):
        pass
    else:
        sys.stderr.write("unknown command " + cmd + "\\n")
        sys.exit(1)
''',
        )
        env["HOP_SFTP_BIN"] = str(fake_sftp)
        # Ensure BatchMode and strict checking are used for key profiles.
        res = run([HOP, "sftp", "demo", "ls", "/tmp"], env)
        check("sftp ls returns listing", res.returncode == 0 and "hello world.txt" in res.stdout, res.stderr + res.stdout)
        first_capture = capture.read_text()
        check("sftp batch uses strict host key and BatchMode", "StrictHostKeyChecking=yes" in first_capture and "BatchMode=yes" in first_capture, first_capture)
        check("sftp ls quotes remote path", 'ls -l "/tmp"' in first_capture, first_capture)

        download = sandbox / "downloaded.txt"
        res = run([HOP, "sftp", "demo", "get", "/remote/hello world.txt", str(download)], env)
        check("sftp get downloads file", res.returncode == 0 and download.read_text() == "remote-content", res.stderr + res.stdout)
        upload_src = sandbox / "upload me.txt"
        upload_src.write_text("upload-content")
        res = run([HOP, "sftp", "demo", "put", str(upload_src), "/remote/up me.txt"], env)
        check("sftp put uploads file", res.returncode == 0, res.stderr + res.stdout)
        res = run([HOP, "sftp", "demo", "mkdir", "/remote/new"], env)
        check("sftp mkdir records command", res.returncode == 0 and 'mkdir "/remote/new"' in capture.read_text(), res.stderr)
        res = run([HOP, "sftp", "demo", "rm", "/remote/old"], env)
        check("sftp rm records command", res.returncode == 0 and 'rm "/remote/old"' in capture.read_text(), res.stderr)
        res = run([HOP, "sftp", "demo", "put", str(sandbox / "nope.txt")], env)
        check("sftp put rejects missing local file", res.returncode != 0 and "Local path not found" in res.stderr, res.stderr)
        res = run([HOP, "sftp", "demo", "get", "--", "-bad"], env)
        check("sftp rejects option-like path", res.returncode != 0 and "must not start with -" in res.stderr, res.stderr)

        if expect_bin:
            # Password profiles go through transfer_exec.exp in batch mode; the
            # fake sftp prompts for the keyring/legacy password on the pty.
            legacy = scripts_dir / "ssh-legacy"
            write_exec(
                legacy,
                """#!/usr/bin/env expect -f
spawn /usr/bin/ssh tester@example.com
expect {
    "*yes/no*" {
        send "yes\\r"
        expect "*assword:"
        send "legacy-pass\\r"
    }
    "*assword:" {
        send "legacy-pass\\r"
    }
}
interact
""",
            )
            pw_capture = sandbox / "sftp-pw-capture.log"
            fake_sftp_pw = sandbox / "fake-sftp-pw"
            write_exec(
                fake_sftp_pw,
                f'''#!/usr/bin/env python3
import shlex, sys
args = sys.argv[1:]
batch = None
i = 0
while i < len(args):
    if args[i] == "-b":
        batch = args[i + 1]
        i += 2
    elif args[i] in ("-o", "-i", "-P", "-J", "-F"):
        i += 2
    else:
        i += 1
sys.stdout.write("tester@example.com's password: ")
sys.stdout.flush()
password = sys.stdin.readline().strip()
with open({str(pw_capture)!r}, "w") as log:
    log.write(repr(args) + "\\n" + password + "\\n")
if password != "legacy-pass":
    sys.stdout.write("Permission denied\\n")
    sys.exit(1)
for line in open(batch):
    tokens = shlex.split(line.strip())
    if tokens and tokens[0] == "ls":
        print("-rw-r--r--    1 user group  5 Jan  1 12:00 pwfile.txt")
sys.exit(0)
''',
            )
            pw_env = env.copy()
            pw_env["HOP_SFTP_BIN"] = str(fake_sftp_pw)
            res = run([HOP, "sftp", "legacy", "ls", "/tmp"], pw_env)
            check("sftp password batch succeeds via expect", res.returncode == 0 and "pwfile.txt" in res.stdout, res.stderr + res.stdout)
            pw_log = pw_capture.read_text() if pw_capture.exists() else ""
            pw_lines = pw_log.splitlines()
            check("sftp password batch never puts password in argv", len(pw_lines) >= 2 and "legacy-pass" not in pw_lines[0] and pw_lines[1] == "legacy-pass", pw_log)
            check("sftp password batch uses strict host key check", "StrictHostKeyChecking=yes" in pw_log, pw_log)

        # ------------------------------------------------------------- logs I/O
        print("  -- logs JSON / HTML / redaction --")
        log_id = "20260101-000000-demo.abc123"
        log_dir = records_dir / log_id
        log_dir.mkdir(parents=True)
        (log_dir / "connection.log").write_text(
            "# hop connection log\n"
            f"id={log_id}\n"
            "name=demo\n"
            "target=tester@example.com:2222\n"
            "user=tester\n"
            "host=example.com\n"
            "port=2222\n"
            "started_at=2026-01-01T00:00:00Z\n"
            "started_local=2026-01-01 00:00:00\n"
            "started_epoch=1767225600\n"
            "ended_at=2026-01-01T00:01:00Z\n"
            "ended_local=2026-01-01 00:01:00\n"
            "duration_seconds=60\n"
            "exit_code=0\n"
        )
        (log_dir / "terminal.log").write_text(
            "Password: s3cret\r\n"
            "export API_KEY=abcd1234\r\n"
            "Authorization: Bearer tok_xyz\r\n"
            "hello <b>world</b> & bye\r\n"
        )
        res = run([HOP, "logs", "list", "--json"], env)
        check("logs list json exits 0", res.returncode == 0, res.stderr)
        logs = json.loads(res.stdout)
        check("logs list json has metadata", len(logs) == 1 and logs[0]["name"] == "demo" and "terminal" not in logs[0], res.stdout)
        res = run([HOP, "logs", "show", "1", "--redact"], env)
        check("logs show --redact masks secrets", res.returncode == 0 and "s3cret" not in res.stdout and "abcd1234" not in res.stdout and "tok_xyz" not in res.stdout and "[REDACTED]" in res.stdout, res.stdout + res.stderr)
        res = run([HOP, "logs", "show", log_id, "--json", "--redact"], env)
        check("logs show json exits 0", res.returncode == 0, res.stderr)
        shown = json.loads(res.stdout)[0]
        check("logs show json redacts terminal", shown["redacted"] is True and "s3cret" not in shown["terminal"] and "[REDACTED]" in shown["terminal"], res.stdout)
        html_path = sandbox / "logs.html"
        res = run([HOP, "logs", "export", "--format", "html", "--output", str(html_path)], env)
        check("logs export html exits 0", res.returncode == 0 and html_path.exists(), res.stderr)
        html_out = html_path.read_text()
        check("logs html escapes content", "<!doctype html>" in html_out and "hello &lt;b&gt;world&lt;/b&gt; &amp; bye" in html_out, html_out[:300])
        html_redacted = sandbox / "logs-redacted.html"
        res = run([HOP, "logs", "export", "--format", "html", "--redact", "--output", str(html_redacted)], env)
        check("logs html redacts secrets", res.returncode == 0 and "s3cret" not in html_redacted.read_text() and "Common secret patterns were redacted" in html_redacted.read_text(), res.stderr)
        txt_redacted = sandbox / "logs-redacted.txt"
        res = run([HOP, "logs", "export", "--redact", "--output", str(txt_redacted)], env)
        check("logs text export redacts secrets", res.returncode == 0 and "s3cret" not in txt_redacted.read_text() and "[REDACTED]" in txt_redacted.read_text(), res.stderr)
        json_export = sandbox / "logs.json"
        res = run([HOP, "logs", "export", "--format", "json", "--redact", "--output", str(json_export)], env)
        exported = json.loads(json_export.read_text()) if json_export.exists() else []
        check("logs JSON export redacts terminal", res.returncode == 0 and exported and "s3cret" not in exported[0]["terminal"] and "[REDACTED]" in exported[0]["terminal"], res.stderr + (json_export.read_text() if json_export.exists() else ""))
        res = run([HOP, "logs", "list", "--format", "bogus"], env)
        check("logs rejects unsupported format", res.returncode != 0 and "Unsupported format" in res.stderr, res.stderr)

        # -------------------------------------------------------------- web console
        print("  -- web console --")
        proc = subprocess.Popen(
            [HOP, "web", "--port", "0", "--no-open"],
            env=env,
            text=True,
            stdout=subprocess.PIPE,
            stderr=subprocess.PIPE,
        )
        try:
            line = ""
            deadline = time.time() + 10
            while time.time() < deadline:
                line = proc.stdout.readline()
                if line:
                    break
                if proc.poll() is not None:
                    break
                time.sleep(0.1)
            match = re.search(r"(http://127\.0\.0\.1:\d+/\?token=\S+)", line)
            check("web prints authenticated URL", match is not None, line + (proc.stderr.read() if proc.poll() is not None else ""))
            if match:
                url = match.group(1)
                jar = http.cookiejar.CookieJar()
                opener = urllib.request.build_opener(urllib.request.HTTPCookieProcessor(jar))
                try:
                    unauth = urllib.request.urlopen(url.split("/?")[0] + "/api/servers", timeout=5)
                    unauth_status = unauth.status
                except urllib.error.HTTPError as exc:
                    unauth_status = exc.code
                check("web rejects unauthenticated API access", unauth_status == 401, str(unauth_status))
                page = opener.open(url, timeout=10)
                page_html = page.read().decode()
                check("web index loads HTML console", "hop · local console" in page_html and "SFTP files" in page_html, page_html[:200])
                check("web sets CSP header", "default-src 'self'" in page.headers.get("Content-Security-Policy", ""), str(page.headers))
                servers = json.loads(opener.open(url.split("/?")[0] + "/api/servers", timeout=10).read().decode())
                check("web servers API lists demo", any(item["name"] == "demo" for item in servers), str(servers))
                trust_api = json.loads(opener.open(url.split("/?")[0] + "/api/trust", timeout=10).read().decode())
                check("web trust API reports trusted", trust_api and trust_api[0]["status"] == "trusted", str(trust_api))
                logs_api = json.loads(opener.open(url.split("/?")[0] + "/api/logs?limit=5", timeout=10).read().decode())
                check("web logs API lists log", len(logs_api) == 1 and logs_api[0]["id"] == log_id, str(logs_api))
                log_api = json.loads(opener.open(url.split("/?")[0] + f"/api/log?id={log_id}&redact=1", timeout=10).read().decode())
                check("web log API redacts", "[REDACTED]" in log_api["terminal"] and "s3cret" not in log_api["terminal"], str(log_api))
                listing = json.loads(opener.open(url.split("/?")[0] + "/api/sftp/list?server=demo&path=%2Ftmp", timeout=20).read().decode())
                names = [item["name"] for item in listing["entries"]]
                check("web SFTP list parses entries", "docs" in names and "hello world.txt" in names and listing["entries"][0]["kind"] == "dir", str(listing))
                dl = opener.open(url.split("/?")[0] + "/api/sftp/download?server=demo&path=%2Ftmp%2Fhello.txt", timeout=20)
                dl_bytes = dl.read()
                check("web SFTP download works", dl_bytes == b"remote-content" and "attachment" in dl.headers.get("Content-Disposition", ""), str(dl.headers))
                upload_url = url.split("/?")[0] + "/api/sftp/upload?server=demo&dir=%2Ftmp&name=up.txt"
                req = urllib.request.Request(upload_url, data=b"uploaded!", method="PUT", headers={"X-Hop-Request": "1", "Content-Type": "application/octet-stream"})
                up = json.loads(opener.open(req, timeout=20).read().decode())
                check("web SFTP upload works", up.get("ok") is True and up.get("path") == "/tmp/up.txt", str(up))
                bad_req = urllib.request.Request(upload_url, data=b"x", method="PUT")
                try:
                    opener.open(bad_req, timeout=10)
                    bad_status = 200
                except urllib.error.HTTPError as exc:
                    bad_status = exc.code
                check("web upload requires X-Hop-Request header", bad_status == 400, str(bad_status))
                final_capture = capture.read_text()
                check("web upload invoked sftp put", 'put ' in final_capture and '/tmp/up.txt' in final_capture, final_capture)
        finally:
            proc.terminate()
            try:
                proc.wait(timeout=5)
            except subprocess.TimeoutExpired:
                proc.kill()
                proc.wait(timeout=5)
    finally:
        shutil.rmtree(sandbox, ignore_errors=True)

    if FAILURES:
        print(f"{len(FAILURES)} advanced feature check(s) failed")
        return 1
    print("Advanced feature tests passed")
    return 0


if __name__ == "__main__":
    sys.exit(main())
