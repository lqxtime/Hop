#!/bin/bash
# hop feature smoke tests: history/thresholds/alerts, JSON output, clone,
# quick history, run, key, tunnel, batch, logs search/cap, bundles, AI explain.
# Runs entirely in a temp directory with fake ssh/expect binaries.

set -euo pipefail

REPO_DIR="$(cd -P "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
HOP="$REPO_DIR/hop"

T="$(mktemp -d)"
srv_pid=""
cleanup() {
    if [ -n "$srv_pid" ]; then
        kill "$srv_pid" 2> /dev/null || true
        wait "$srv_pid" 2> /dev/null || true
    fi
    if [ -n "${T:-}" ] && [ -d "$T/state/tunnels" ]; then
        local pf pid
        for pf in "$T/state/tunnels"/*.pid; do
            [ -f "$pf" ] || continue
            IFS= read -r pid < "$pf" || true
            [ -n "$pid" ] && kill "$pid" 2> /dev/null || true
        done
    fi
    rm -rf -- "$T"
}
trap cleanup EXIT

export HOP_SSH_DIR="$T/ssh"
export HOP_SCRIPTS_DIR="$T/ssh/scripts"
export HOP_CONFIG_FILE="$T/config"
export HOP_STATE_DIR="$T/state"
export HOP_RECORDS_DIR="$T/records"
export HOP_RECORD_SESSIONS=off
mkdir -p "$HOP_SCRIPTS_DIR" "$T/records" "$T/home/.ssh"
export HOME="$T/home"

failures=0
check_contains() {
    local label=$1 output=$2 expected=$3
    if [[ "$output" == *"$expected"* ]]; then
        echo "  ok  $label"
    else
        echo "FAIL  $label: output missing [$expected]"
        echo "$output"
        failures=$((failures + 1))
    fi
}
check_status() {
    local label=$1 expected=$2 actual=$3
    if [ "$actual" -eq "$expected" ]; then
        echo "  ok  $label"
    else
        echo "FAIL  $label: exit $actual, expected $expected"
        failures=$((failures + 1))
    fi
}

cat > "$T/id_ed25519" << 'EOF'
TEST-PRIVATE-KEY
EOF
cat > "$T/id_ed25519.pub" << 'EOF'
ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAITestKeyMaterial test@local
EOF
chmod 600 "$T/id_ed25519"

cat > "$T/fake-ssh" << 'EOF'
#!/bin/sh
if [ -n "${FAKE_LOG_FILE:-}" ]; then
    printf '%s\n' "$*" >> "$FAKE_LOG_FILE"
fi
case "$*" in
    *__HOP_PROBE_BEGIN__*)
        cat <<'PROBE'
__HOP_PROBE_BEGIN__
HOST=fake-host
KERNEL=6.8.0
UPTIME=1000
LOAD1=1.0
LOAD5=1.0
LOAD15=1.0
CORES=4
MEM_TOTAL_KB=100000
MEM_AVAIL_KB=35000
MEM_FREE_KB=10000
CPU=30.0
DISK / 1000000 600000 400000 60
__HOP_PROBE_END__
PROBE
        exit 0
        ;;
esac
for a in "$@"; do
    if [ "$a" = "-N" ]; then
        sleep 30
        exit 0
    fi
done
case "$*" in
    *__HOP_KEY_PRESENT__*)
        echo __HOP_KEY_ADDED__
        exit 0
        ;;
esac
if [ "${FAKE_TEST_FAIL:-0}" = "1" ]; then
    printf 'Permission denied (publickey).\n' >&2
    exit 22
fi
echo "FAKE-SSH $*"
exit 0
EOF
chmod 700 "$T/fake-ssh"

cat > "$T/fake-expect" << 'EOF'
#!/bin/sh
if [ "${HOP_REMOTE_KIND:-}" = "script" ]; then
    exec "$HOP_REMOTE_SCRIPT" "$HOP_REMOTE_COMMAND"
fi
exit 22
EOF
chmod 700 "$T/fake-expect"
export HOP_SSH_BIN="$T/fake-ssh"
export HOP_EXPECT_BIN="$T/fake-expect"
export FAKE_LOG_FILE="$T/ssh-args.log"

echo "  -- profiles, JSON, edit --set, clone, doctor --"

out=$("$HOP" create plainbox ops 192.0.2.10 --auth agent --group prod \
    --tags web,edge --warn-pct 50 --crit-pct 90 --local-forward 8080:127.0.0.1:80)
check_contains "create plainbox" "$out" "Created script"
out=$("$HOP" create plaindup ops 192.0.2.10 --auth agent 2>&1)
check_contains "create warns about duplicate target" "$out" "Same target is already configured in"
out=$("$HOP" create dbbox root 192.0.2.20 --auth key --identity "$T/id_ed25519" \
    --group prod --tags db --comment "DB box")
check_contains "create dbbox" "$out" "Created script"

out=$("$HOP" show plainbox --json)
if printf '%s' "$out" | python3 -m json.tool > /dev/null 2>&1; then
    echo "  ok  show --json is valid JSON"
else
    echo "FAIL  show --json is not valid JSON: $out"
    failures=$((failures + 1))
fi
check_contains "show --json includes host" "$out" '"host":"192.0.2.10"'
check_contains "show --json includes thresholds" "$out" '"warn_pct":50'
check_contains "show --json includes forward array" "$out" '"local_forwards":["8080:127.0.0.1:80"]'

out=$("$HOP" list --json)
if printf '%s' "$out" | python3 -m json.tool > /dev/null 2>&1; then
    echo "  ok  list --json is valid JSON"
else
    echo "FAIL  list --json is not valid JSON: $out"
    failures=$((failures + 1))
fi
check_contains "list --json includes profile" "$out" '"name":"plainbox"'
check_contains "list --json includes group" "$out" '"group":"prod"'

out=$("$HOP" list --filter 'tag:web')
check_contains "list filter tag includes matching profile" "$out" "plainbox"
case "$out" in
    *dbbox*) echo "FAIL  list filter tag included nonmatching profile"; failures=$((failures + 1)) ;;
    *) echo "  ok  list filter tag excludes nonmatching profile" ;;
esac
out=$("$HOP" list --group prod --tag db)
check_contains "list group and tag filter" "$out" "dbbox"
case "$out" in
    *plainbox*) echo "FAIL  list group+tag included plainbox"; failures=$((failures + 1)) ;;
    *) echo "  ok  list group+tag excludes plainbox" ;;
esac
out=$("$HOP" list --filter 'host:192.0.2.20')
check_contains "list structured host filter" "$out" "dbbox"
out=$("$HOP" list --filter 'auth:key')
check_contains "list structured auth filter" "$out" "dbbox"
out=$("$HOP" list --sort name)
check_contains "list sort name lists profiles" "$out" "dbbox"
rc=0
out=$("$HOP" list --sort bogus 2>&1) || rc=$?
check_status "list rejects invalid sort" 1 "$rc"
check_contains "list explains invalid sort" "$out" "Invalid --sort mode"

out=$("$HOP" edit dbbox --set port=2222 --set 'comment=Updated DB' --set keepalive=15)
check_contains "edit --set updates profile" "$out" "Updated script"
out=$("$HOP" show dbbox --json)
check_contains "edit --set port applied" "$out" '"port":2222'
check_contains "edit --set comment applied" "$out" '"comment":"Updated DB"'
check_contains "edit --set keepalive applied" "$out" '"keepalive":15'
rc=0
out=$("$HOP" edit dbbox --set password=secret 2>&1) || rc=$?
check_status "edit --set rejects password" 1 "$rc"
check_contains "edit --set explains password rejection" "$out" "--set cannot change passwords"
rc=0
out=$("$HOP" edit dbbox --set nonsense=x 2>&1) || rc=$?
check_status "edit --set rejects unknown field" 1 "$rc"
check_contains "edit --set lists supported fields" "$out" "Unknown --set field"

out=$("$HOP" clone dbbox dbbox2)
check_contains "clone succeeds" "$out" "Cloned dbbox"
out=$("$HOP" show dbbox2)
check_contains "clone copies port" "$out" "root@192.0.2.20:2222"
check_contains "clone copies identity" "$out" "key ($T/id_ed25519)"
check_contains "clone copies group and tags" "$out" "Group         prod"
rc=0
out=$("$HOP" clone dbbox dbbox 2>&1) || rc=$?
check_status "clone rejects same name" 1 "$rc"
rc=0
out=$("$HOP" clone dbbox plainbox 2>&1) || rc=$?
check_status "clone rejects existing profile" 1 "$rc"
check_contains "clone explains existing profile" "$out" "Profile already exists"

out=$("$HOP" doctor plainbox --json)
if printf '%s' "$out" | python3 -m json.tool > /dev/null 2>&1; then
    echo "  ok  doctor --json is valid JSON"
else
    echo "FAIL  doctor --json is not valid JSON: $out"
    failures=$((failures + 1))
fi
check_contains "doctor JSON names host" "$out" '"host":"plainbox"'
check_contains "doctor JSON reports profile target" "$out" "profile target ops@192.0.2.10"
check_contains "doctor JSON reports forwards" "$out" "1 configured (local 1, remote 0, dynamic 0)"
check_contains "doctor JSON reports thresholds" "$out" "warn 50% crit 90%"
check_contains "doctor JSON reports known_hosts check" "$out" "known_hosts"
out=$("$HOP" doctor dbbox)
check_contains "doctor named host reports key readable" "$out" "key file readable"
rc=0
out=$("$HOP" doctor missing 2>&1) || rc=$?
check_status "doctor rejects unknown host" 1 "$rc"

echo "  -- quick history/promote, run, key, tunnel --"
out=$("$HOP" quick deploy@192.0.2.30:2222 --identity "$T/id_ed25519")
check_contains "quick connection runs" "$out" "FAKE-SSH"
out=$("$HOP" quick --history)
check_contains "quick history records target" "$out" "deploy@192.0.2.30:2222"
check_contains "quick history records auth" "$out" "key, $T/id_ed25519"
out=$("$HOP" quick --promote 1 qpromo)
check_contains "quick promote creates profile" "$out" "Saved quick target as profile"
out=$("$HOP" show qpromo)
check_contains "quick promoted target" "$out" "deploy@192.0.2.30:2222"
check_contains "quick promoted identity" "$out" "Identity      $T/id_ed25519"
rc=0
out=$("$HOP" quick --promote 99 qbad 2>&1) || rc=$?
check_status "quick promote rejects bad index" 1 "$rc"
check_contains "quick promote explains range" "$out" "Invalid history index"

out=$("$HOP" run plainbox -- uptime)
check_contains "run executes remote command" "$out" "FAKE-SSH"
check_contains "run passes command" "$out" "uptime"
check_contains "run uses batch mode" "$out" "BatchMode=yes"
check_contains "run enforces strict host keys" "$out" "StrictHostKeyChecking=yes"
out=$("$HOP" run plainbox -- echo "hello world")
check_contains "run preserves shell command text" "$out" "echo hello world"
rc=0
out=$(FAKE_TEST_FAIL=1 "$HOP" run plainbox -- uptime 2>&1) || rc=$?
check_status "run propagates remote failure" 22 "$rc"
check_contains "run classifies authentication failure" "$out" "Authentication failed"
rc=0
out=$("$HOP" run plainbox 2>&1) || rc=$?
check_status "run requires command" 1 "$rc"
rc=0
out=$("$HOP" run plainbox --timeout 0 -- uptime 2>&1) || rc=$?
check_status "run rejects invalid timeout" 1 "$rc"

out=$("$HOP" key check dbbox)
check_contains "key check succeeds with profile identity" "$out" "Public key authentication works: dbbox"
rc=0
out=$(FAKE_TEST_FAIL=1 "$HOP" key check dbbox 2>&1) || rc=$?
check_status "key check fails on auth error" 22 "$rc"
check_contains "key check surfaces ssh error" "$out" "Permission denied"
out=$("$HOP" key deploy dbbox)
check_contains "key deploy uses profile key pair" "$out" "Deployed public key to dbbox"
out=$("$HOP" key deploy plainbox --identity "$T/id_ed25519.pub")
check_contains "key deploy accepts explicit public key" "$out" "Deployed public key to plainbox"
rc=0
out=$("$HOP" key deploy plainbox 2>&1) || rc=$?
check_status "key deploy requires identity for agent profile" 1 "$rc"
check_contains "key deploy explains identity requirement" "$out" "pass --identity"

out=$("$HOP" tunnel start plainbox)
check_contains "tunnel start reports running" "$out" "Tunnel started: plainbox"
out=$("$HOP" tunnel list)
check_contains "tunnel list shows running profile" "$out" "plainbox"
check_contains "tunnel list shows running state" "$out" "running"
out=$("$HOP" tunnel status plainbox)
check_contains "tunnel status shows forward rule" "$out" "Local    8080:127.0.0.1:80"
out=$("$HOP" tunnel logs plainbox)
check_contains "tunnel logs readable" "$out" ""
out=$("$HOP" tunnel stop plainbox)
check_contains "tunnel stop succeeds" "$out" "Stopped tunnel: plainbox"
out=$("$HOP" tunnel status plainbox)
check_contains "tunnel status shows stopped" "$out" "Tunnel plainbox: stopped"
rc=0
out=$("$HOP" tunnel stop plainbox 2>&1) || rc=$?
check_status "tunnel stop rejects stopped tunnel" 1 "$rc"
rc=0
out=$("$HOP" tunnel start dbbox 2>&1) || rc=$?
check_status "tunnel start rejects profile without forwards" 1 "$rc"
check_contains "tunnel explains missing forwards" "$out" "No port forwards configured"

echo "  -- batch --"
out=$("$HOP" batch --hosts plainbox,dbbox --dry-run -- uptime)
check_contains "batch dry-run lists count" "$out" "Dry run: 2 host(s)"
check_contains "batch dry-run lists plainbox" "$out" "plainbox"
check_contains "batch dry-run lists dbbox" "$out" "dbbox"
out=$("$HOP" batch --hosts plainbox,dbbox --yes -- uptime)
check_contains "batch executes on all hosts" "$out" "Batch summary: 2 succeeded, 0 failed, 0 skipped"
out=$("$HOP" batch --filter 'tag:web' --yes -- uptime)
check_contains "batch filter selects matching host" "$out" "Batch summary: 1 succeeded, 0 failed, 0 skipped"
rc=0
out=$("$HOP" batch --hosts plainbox -- uptime 2>&1) || rc=$?
check_status "batch requires confirmation without tty" 1 "$rc"
check_contains "batch explains --yes requirement" "$out" "pass --yes"
rc=0
out=$("$HOP" batch --yes -- uptime 2>&1) || rc=$?
check_status "batch requires selector" 1 "$rc"
rc=0
out=$("$HOP" batch --hosts plainbox --all --yes -- uptime 2>&1) || rc=$?
check_status "batch rejects multiple selectors" 1 "$rc"
rc=0
out=$(FAKE_TEST_FAIL=1 "$HOP" batch --hosts plainbox,dbbox --yes -- uptime 2>&1) || rc=$?
check_status "batch fails when a host fails" 1 "$rc"
check_contains "batch stops on first failure by default" "$out" "Batch summary: 0 succeeded, 1 failed, 1 skipped"
rc=0
out=$(FAKE_TEST_FAIL=1 "$HOP" batch --hosts plainbox,dbbox --yes --continue-on-error -- uptime 2>&1) || rc=$?
check_status "batch returns failure with continue-on-error" 1 "$rc"
check_contains "batch continue-on-error runs remaining hosts" "$out" "Batch summary: 0 succeeded, 2 failed, 0 skipped"

echo "  -- logs search and size cap --"
mkdir -p "$T/records/20260101-000001-plainbox.AAAA" "$T/records/20260102-000001-dbbox.BBBB"
cat > "$T/records/20260101-000001-plainbox.AAAA/connection.log" << 'EOF'
name=plainbox
target=ops@192.0.2.10:22
started_local=2026-01-01 00:00:01
started_epoch=1767225601
ended_local=2026-01-01 00:00:05
duration_seconds=4
exit_code=255
EOF
printf 'hello\nConnection refused by peer\n' > "$T/records/20260101-000001-plainbox.AAAA/terminal.log"
cat > "$T/records/20260102-000001-dbbox.BBBB/connection.log" << 'EOF'
name=dbbox
target=root@192.0.2.20:22
started_local=2026-01-02 00:00:01
started_epoch=1767312001
ended_local=2026-01-02 00:00:05
duration_seconds=4
exit_code=0
EOF
head -c 1200000 /dev/zero > "$T/records/20260102-000001-dbbox.BBBB/terminal.log"
out=$("$HOP" logs list --grep 'connection refused')
check_contains "logs grep finds matching log" "$out" "plainbox"
case "$out" in
    *dbbox*) echo "FAIL  logs grep included nonmatching log"; failures=$((failures + 1)) ;;
    *) echo "  ok  logs grep excludes nonmatching log" ;;
esac
out=$("$HOP" logs plainbox --failed)
check_contains "logs profile alias filters by server" "$out" "plainbox"
out=$("$HOP" logs show 2 --grep refused)
check_contains "logs show grep filters lines" "$out" "Connection refused"
out=$("$HOP" logs prune --max-mb 1 --dry-run)
check_contains "logs prune max-mb dry-run reports deletion" "$out" "Would delete"
out=$("$HOP" logs prune --max-mb 1 --yes)
check_contains "logs prune max-mb deletes old logs" "$out" "Deleted"
out=$("$HOP" logs list)
check_contains "logs list empty after cap prune" "$out" "No session logs yet"

echo "  -- encrypted bundles --"
bundle_file="$T/profiles.hop"
out=$(HOP_BUNDLE_PASSWORD='test bundle pass' "$HOP" bundle export "$bundle_file" plainbox dbbox)
check_contains "bundle export succeeds" "$out" "Exported 2 profile(s)"
if grep -q 'hop-profile' "$bundle_file" 2> /dev/null; then
    echo "FAIL  bundle contains plaintext metadata"
    failures=$((failures + 1))
else
    echo "  ok  bundle content is encrypted"
fi
rc=0
out=$(HOP_BUNDLE_PASSWORD='test bundle pass' "$HOP" bundle export "$bundle_file" plainbox 2>&1) || rc=$?
check_status "bundle export refuses overwrite" 1 "$rc"
rc=0
out=$(HOP_BUNDLE_PASSWORD='wrong password' "$HOP" bundle import "$bundle_file" 2>&1) || rc=$?
check_status "bundle import refuses wrong password" 1 "$rc"
rc=0
out=$("$HOP" bundle import "$bundle_file" 2>&1) || rc=$?
check_status "bundle import requires password" 1 "$rc"
check_contains "bundle explains password env" "$out" "HOP_BUNDLE_PASSWORD"

import_dir="$T/import"
mkdir -p "$import_dir/ssh/scripts"
run_import() {
    HOP_SSH_DIR="$import_dir/ssh" HOP_SCRIPTS_DIR="$import_dir/ssh/scripts" \
        HOP_CONFIG_FILE="$import_dir/config" HOP_STATE_DIR="$import_dir" \
        HOP_RECORD_SESSIONS=off HOP_BUNDLE_PASSWORD='test bundle pass' \
        "$HOP" "$@"
}
out=$(run_import bundle import "$bundle_file")
check_contains "bundle import succeeds in clean directory" "$out" "Imported 2 profile(s)"
out=$(run_import show plainbox)
check_contains "bundle import restores host" "$out" "ops@192.0.2.10"
check_contains "bundle import restores thresholds" "$out" "warn 50% · crit 90%"
rc=0
out=$(run_import bundle import "$bundle_file" 2>&1) || rc=$?
check_status "bundle import refuses existing profiles" 1 "$rc"
out=$(run_import bundle import "$bundle_file" --force)
check_contains "bundle import --force overwrites" "$out" "Imported 2 profile(s)"

cat > "$HOP_SCRIPTS_DIR/ssh-legacy" << 'EOF'
#!/usr/bin/env expect -f
spawn /usr/bin/ssh legacy@192.0.2.99
expect "*assword:" { send "inline-secret\r" }
EOF
chmod 700 "$HOP_SCRIPTS_DIR/ssh-legacy"
rc=0
out=$(HOP_BUNDLE_PASSWORD='test bundle pass' "$HOP" bundle export "$T/all.hop" --all 2>&1) || rc=$?
check_status "bundle --all rejects legacy scripts" 1 "$rc"
check_contains "bundle explains legacy refusal" "$out" "convert it with 'hop edit legacy'"
rm -f "$HOP_SCRIPTS_DIR/ssh-legacy"

echo "  -- AI explain --"
if command -v python3 > /dev/null 2>&1; then
    cat > "$T/ai_server.py" << 'PY'
import http.server
import json
import sys

class Handler(http.server.BaseHTTPRequestHandler):
    def do_POST(self):
        length = int(self.headers.get("Content-Length", "0"))
        payload = json.loads(self.rfile.read(length) or b"{}")
        user = payload["messages"][-1]["content"]
        text = "Mock explanation: check auth.\nContext lines: %d" % len(user.splitlines())
        body = json.dumps({"choices": [{"message": {"content": text}}]}).encode()
        self.send_response(200)
        self.send_header("Content-Type", "application/json")
        self.send_header("Content-Length", str(len(body)))
        self.end_headers()
        self.wfile.write(body)

    def log_message(self, *args):
        pass

server = http.server.HTTPServer(("127.0.0.1", 0), Handler)
with open(sys.argv[1], "w", encoding="utf-8") as handle:
    handle.write(str(server.server_port))
server.serve_forever()
PY
    python3 "$T/ai_server.py" "$T/ai_port" &
    srv_pid=$!
    for _ in 1 2 3 4 5 6 7 8 9 10; do
        [ -s "$T/ai_port" ] && break
        sleep 0.2
    done
    ai_port=$(cat "$T/ai_port")
    "$HOP" settings set ai_provider openai > /dev/null
    "$HOP" settings set ai_endpoint "http://127.0.0.1:$ai_port/v1" > /dev/null
    "$HOP" settings set ai_model test-model > /dev/null

    mkdir -p "$T/records/20260103-000001-plainbox.CCCC"
    cat > "$T/records/20260103-000001-plainbox.CCCC/connection.log" << 'EOF'
name=plainbox
target=ops@192.0.2.10:22
started_local=2026-01-03 00:00:01
started_epoch=1767398401
ended_local=2026-01-03 00:00:05
duration_seconds=4
exit_code=255
EOF
    printf 'Permission denied (publickey).\n' > "$T/records/20260103-000001-plainbox.CCCC/terminal.log"
    out=$("$HOP" ai explain --log 1 --dry-run)
    check_contains "ai explain dry-run shows metadata" "$out" "Connection metadata"
    check_contains "ai explain dry-run shows terminal tail" "$out" "Permission denied"
    rc=0
    out=$("$HOP" ai explain --log 1 2>&1) || rc=$?
    check_status "ai explain requires confirmation without tty" 1 "$rc"
    check_contains "ai explain explains --yes" "$out" "pass --yes"
    out=$("$HOP" ai explain --log 1 --yes)
    check_contains "ai explain log returns model text" "$out" "Mock explanation"
    out=$("$HOP" ai explain --test dbbox --yes)
    check_contains "ai explain successful test reports no failure" "$out" "no failure to explain"
    rc=0
    out=$(FAKE_TEST_FAIL=1 "$HOP" ai explain --test dbbox --yes 2>&1) || rc=$?
    check_status "ai explain failed test succeeds in explaining" 0 "$rc"
    check_contains "ai explain failed test includes classification" "$out" "Mock explanation"
    kill "$srv_pid" 2> /dev/null || true
    wait "$srv_pid" 2> /dev/null || true
    srv_pid=""
    "$HOP" settings reset > /dev/null
else
    echo "  skip  AI explain tests (python3 missing)"
fi

echo "  -- status history, thresholds, alerts, picker cache --"
out=$("$HOP" settings set alert_command 'printf "%s %s %s\n" "$HOP_ALERT_HOST" "$HOP_ALERT_LEVEL" "$HOP_ALERT_SCORE" >> "$HOP_STATE_DIR/alert-fired"')
check_contains "settings sets alert hook" "$out" "alert_command ="
out=$("$HOP" status --json plainbox)
if printf '%s' "$out" | python3 -m json.tool > /dev/null 2>&1; then
    echo "  ok  status --json valid after thresholds"
else
    echo "FAIL  status --json invalid: $out"
    failures=$((failures + 1))
fi
check_contains "per-host thresholds mark plainbox warning" "$out" '"name":"plainbox","target":"192.0.2.10","status":"online","health":80,"state":"warning"'
out=$("$HOP" status --json dbbox)
check_contains "default thresholds keep dbbox ok" "$out" '"name":"dbbox","target":"192.0.2.20:2222","status":"online","health":100,"state":"ok"'
"$HOP" status plainbox > /dev/null 2>&1 || true
out=$(cat "$T/state/alert-fired" 2> /dev/null || true)
check_contains "alert hook fired for plainbox warning" "$out" "plainbox warning 80"
case "$out" in
    *dbbox*)
        "$HOP" status plainbox > /dev/null 2>&1 || true
        out=$(cat "$T/state/alert-fired")
        case "$out" in
            *dbbox*) echo "FAIL  alert hook fired for healthy dbbox"; failures=$((failures + 1)) ;;
            *) echo "  ok  alert hook ignores healthy host" ;;
        esac
        ;;
    *) echo "  ok  alert hook ignores healthy host" ;;
esac
lines_before=$(wc -l < "$T/state/alert-fired" | tr -d ' ')
"$HOP" status plainbox > /dev/null 2>&1 || true
lines_after=$(wc -l < "$T/state/alert-fired" | tr -d ' ')
if [ "$lines_before" -eq "$lines_after" ]; then
    echo "  ok  alert hook deduplicates unchanged level"
else
    echo "FAIL  alert hook fired again for unchanged level ($lines_before -> $lines_after)"
    failures=$((failures + 1))
fi
out=$("$HOP" status --history plainbox)
check_contains "status history prints samples" "$out" "warning"
out=$("$HOP" status --history --json plainbox)
if printf '%s' "$out" | python3 -m json.tool > /dev/null 2>&1; then
    echo "  ok  status history JSON valid"
else
    echo "FAIL  status history JSON invalid: $out"
    failures=$((failures + 1))
fi
check_contains "status history JSON contains state" "$out" '"state":"warning"'
out=$("$HOP" list --json)
check_contains "list JSON uses cached status" "$out" '"name":"plainbox"'
check_contains "list JSON cached status value" "$out" '"status":"warning"'

echo "  -- help and completions --"
out=$("$HOP" --help)
for word in "run <index|name>" "key <deploy|check|list>" "tunnel <list|start|stop|status|logs>" "batch <selector>" "bundle <export|import>" "clone <index|name>"; do
    check_contains "help lists ${word%% *} command" "$out" "$word"
done
for cmd in run key tunnel batch bundle clone; do
    out=$("$HOP" help "$cmd")
    check_contains "help ${cmd} exit 0 usage" "$out" "Usage: hop ${cmd}"
done
out=$("$HOP" completion bash)
check_contains "bash completion includes run" "$out" "run key trust web tunnel batch bundle clone"
check_contains "bash completion includes explain" "$out" "create plan diagnose explain status key"
check_contains "bash completion includes log max setting" "$out" "log_retention_days log_max_mb alert_command"
out=$("$HOP" completion zsh)
check_contains "zsh completion includes batch" "$out" "batch:Run one command on selected hosts"
check_contains "zsh completion includes explain" "$out" "create plan diagnose explain status key"
out=$("$HOP" completion fish)
check_contains "fish completion includes bundle" "$out" "-a bundle"
check_contains "fish completion includes log max setting" "$out" "log_retention_days log_max_mb alert_command"

if [ "$failures" -ne 0 ]; then
    echo "$failures feature check(s) failed"
    exit 1
fi
echo "all feature checks passed"
