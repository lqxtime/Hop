#!/bin/bash
# hop smoke test. Runs entirely in a temp directory with overridden
# HOP_SSH_DIR / HOP_SCRIPTS_DIR, so real scripts and the keychain are untouched.

set -euo pipefail

REPO_DIR="$(cd -P "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
HOP="$REPO_DIR/hop"

SANDBOX="$(mktemp -d)"
trap 'rm -rf "$SANDBOX"' EXIT

export HOP_SSH_DIR="$SANDBOX/ssh"
export HOP_SCRIPTS_DIR="$SANDBOX/ssh/scripts"
export HOP_CONFIG_FILE="$SANDBOX/hop-config"
mkdir -p "$HOP_SCRIPTS_DIR" "$HOP_SSH_DIR/scripts_backup_20260101_000000"

# Keep tests hermetic: on Linux hide secret-tool so no real Secret Service
# (or missing D-Bus session) is touched by delete/create checks.
if [ "$(uname -s)" = "Linux" ]; then
    export HOP_SECRET_TOOL_BIN="$SANDBOX/missing-secret-tool"
fi

# A legacy-style script with an inline password.
cat > "$HOP_SCRIPTS_DIR/ssh-demo" << 'EOF'
#!/usr/bin/env expect -f
spawn /usr/bin/ssh demo@192.0.2.10
expect {
    "*yes/no*" {
        send "yes\r"
        expect "*assword:"
        send "s3cret\r"
    }
    "*assword:" {
        send "s3cret\r"
    }
}
interact
EOF
chmod 700 "$HOP_SCRIPTS_DIR/ssh-demo"
cp -p "$HOP_SCRIPTS_DIR/ssh-demo" "$HOP_SSH_DIR/scripts_backup_20260101_000000/"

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

check_status "help exits 0" 0 "$("$HOP" --help > /dev/null; echo $?)"

out=$("$HOP" list --help)
check_contains "list help explains session recording" "$out" "record_sessions"

out=$("$HOP" list)
check_contains "list shows demo script" "$out" "demo"

out=$("$HOP" list)
check_contains "list shows target host" "$out" "192.0.2.10"

out=$("$HOP" comment demo "demo box")
check_contains "comment sets note" "$out" "Comment for ssh-demo"
out=$("$HOP" comment demo)
check_contains "comment query returns note" "$out" "demo box"
out=$("$HOP" list)
check_contains "list shows host and note" "$out" "192.0.2.10 - demo box"

out=$("$HOP" comment demo --clear)
check_contains "comment clears note" "$out" "Cleared comment"
out=$("$HOP" comment demo)
check_contains "comment cleared query" "$out" "No comment set"

out=$(EDITOR=/usr/bin/true "$HOP" edit --raw demo)
check_contains "edit --raw succeeds" "$out" "Edited"

out=$("$HOP" backup)
check_contains "backup succeeds" "$out" "Backed up"

rm -f "$HOP_SCRIPTS_DIR/ssh-demo"
printf 'y\n' | "$HOP" restore "$HOP_SSH_DIR/scripts_backup_20260101_000000" > /dev/null
if [ -f "$HOP_SCRIPTS_DIR/ssh-demo" ]; then
    echo "  ok  restore brings script back"
else
    echo "FAIL  restore did not recreate script"
    failures=$((failures + 1))
fi

printf 'y\n' | "$HOP" delete demo > /dev/null
if [ ! -f "$HOP_SCRIPTS_DIR/ssh-demo" ]; then
    echo "  ok  delete removes script"
else
    echo "FAIL  delete left script in place"
    failures=$((failures + 1))
fi

rc=0
"$HOP" bogus-command > /dev/null 2>&1 || rc=$?
check_status "unknown command exits nonzero" 1 "$rc"

mkdir -p "$SANDBOX/evil"
cp "$HOP_SSH_DIR/scripts_backup_20260101_000000/ssh-demo" "$SANDBOX/evil/"
rc=0
printf 'y\n' | "$HOP" restore "$SANDBOX/evil" > /dev/null 2>&1 || rc=$?
check_status "restore rejects non-backup directory" 1 "$rc"

rc=0
"$HOP" create 'bad name' user 192.0.2.10 > /dev/null 2>&1 || rc=$?
check_status "create rejects invalid name" 1 "$rc"

out=$("$HOP" create --help)
check_contains "create help lists port" "$out" "--port N"

rc=0
out=$("$HOP" create demo user 192.0.2.10 --port 70000 2>&1) || rc=$?
check_status "create rejects invalid port" 1 "$rc"
check_contains "create explains invalid port" "$out" "port: enter a number from 1 to 65535"

out=$("$HOP" completion bash)
check_contains "completion bash output" "$out" "complete -F _hop_completion hop"
check_status "completion bash is valid bash" 0 "$(printf '%s\n' "$out" | bash -n; echo $?)"

out=$("$HOP" completion zsh)
check_contains "completion zsh output" "$out" "compdef _hop hop"

out=$("$HOP" completion fish)
check_contains "completion fish output" "$out" "complete -c hop"

rc=0
"$HOP" completion tcsh > /dev/null 2>&1 || rc=$?
check_status "completion rejects unknown shell" 1 "$rc"

out=$("$HOP" --help)
check_contains "help lists completion command" "$out" "completion <bash|zsh|fish>"
check_contains "help lists main menu entries" "$out" "(Connect / Add / Monitor / Logs / Settings)"
check_contains "help lists monitor index" "$out" "monitor [--interval N] [name|index]"
check_contains "help lists settings show" "$out" "settings [show|set <key> <value>|reset]"
check_contains "help lists logs command" "$out" "logs [list|show|remove]"
check_contains "help lists key list" "$out" "key <deploy|check|list>"
check_contains "help lists trust command" "$out" "trust <list|show|scan|trust|forget>"
check_contains "help lists web command" "$out" "web [--port N]"

out=$("$HOP" logs --help)
check_contains "logs help lists commands" "$out" "logs [list [filters] | show <id|index>"
check_contains "logs help explains storage" "$out" "connection.log"
check_contains "logs help explains transcript" "$out" "terminal.log"
check_contains "logs help lists html export" "$out" "--format text|html|json"
check_contains "logs help lists redaction" "$out" "--redact"
out=$("$HOP" help logs)
check_contains "help logs shows logs usage" "$out" "Usage: hop logs"

out=$("$HOP" logs list)
check_contains "logs list starts empty" "$out" "No session logs yet"

rc=0
out=$("$HOP" logs show 1 2>&1) || rc=$?
check_status "logs show rejects missing log" 1 "$rc"
check_contains "logs show explains missing log" "$out" "No logs found"

rc=0
out=$("$HOP" logs remove 1 2>&1) || rc=$?
check_status "logs remove rejects missing log" 1 "$rc"

out=$("$HOP" --version)
check_contains "version reports platform" "$out" "Platform:"

# ---------------------------------------------------------------------------
# Settings
# ---------------------------------------------------------------------------
out=$("$HOP" settings)
check_contains "settings lists parallel probes" "$out" "Parallel probes"
check_contains "settings default parallel is 8" "$out" "8 hosts"
check_contains "settings lists record sessions" "$out" "Record sessions"
check_contains "settings default record_sessions is on" "$out" "on         default"
check_contains "settings shows config path" "$out" "$HOP_CONFIG_FILE"

out=$("$HOP" settings set record_sessions off)
check_contains "settings disables recording" "$out" "record_sessions = off"
out=$(HOP_RECORD_SESSIONS=on "$HOP" settings)
check_contains "settings record_sessions environment override" "$out" "on         environment"
rc=0
out=$("$HOP" settings set record_sessions sometimes 2>&1) || rc=$?
check_status "settings rejects invalid record_sessions" 1 "$rc"
check_contains "settings explains record_sessions options" "$out" "enter on or off"
out=$("$HOP" settings set record_sessions on)

out=$("$HOP" settings)
check_contains "settings lists log retention" "$out" "Log retention"
check_contains "settings default log retention is 0 days" "$out" "0 days"
out=$("$HOP" settings set log_retention_days 30)
check_contains "settings saves log retention" "$out" "log_retention_days = 30"
out=$("$HOP" settings)
check_contains "settings reads log retention" "$out" "30 days"
out=$(HOP_LOG_RETENTION_DAYS=7 "$HOP" settings)
check_contains "settings log retention environment override" "$out" "7 days"
rc=0
out=$("$HOP" settings set log_retention_days 3651 2>&1) || rc=$?
check_status "settings rejects log retention above range" 1 "$rc"
check_contains "settings explains log retention range" "$out" "0 to 3650"
rc=0
out=$("$HOP" settings set log_retention_days -1 2>&1) || rc=$?
check_status "settings rejects negative log retention" 1 "$rc"
out=$("$HOP" settings --help)
check_contains "settings help lists log retention key" "$out" "log_retention_days"

out=$("$HOP" settings set status_parallel 4)
check_contains "settings set reports value" "$out" "status_parallel = 4"
out=$("$HOP" settings)
check_contains "settings reads saved value" "$out" "4 hosts"
check_contains "settings reports config source" "$out" "config"

out=$(HOP_STATUS_PARALLEL=3 "$HOP" settings)
check_contains "settings environment overrides config" "$out" "3 hosts"
check_contains "settings reports environment source" "$out" "environment"

rc=0
out=$("$HOP" settings set status_parallel 0 2>&1) || rc=$?
check_status "settings rejects invalid value" 1 "$rc"
check_contains "settings explains invalid range" "$out" "from 1 to 64"

rc=0
out=$("$HOP" settings set warn_pct 90 2>&1) || rc=$?
check_status "settings rejects warn >= crit" 1 "$rc"
check_contains "settings explains threshold order" "$out" "greater than warn_pct"

out=$("$HOP" settings set crit_pct 90)
check_contains "settings saves higher critical threshold" "$out" "crit_pct = 90"
out=$("$HOP" settings set warn_pct 75)
check_contains "settings saves warning threshold" "$out" "warn_pct = 75"

out=$("$HOP" settings reset)
check_contains "settings reset reports defaults" "$out" "Reset settings to defaults"
out=$("$HOP" settings)
check_contains "settings reset restores parallel" "$out" "8 hosts"
check_contains "settings reset restores thresholds" "$out" "70%"

printf 'status_parallel=nope\n' > "$SANDBOX/bad-config"
rc=0
out=$(HOP_CONFIG_FILE="$SANDBOX/bad-config" "$HOP" settings 2>&1) || rc=$?
check_status "settings rejects invalid config file" 1 "$rc"
check_contains "settings reports invalid config line" "$out" "Invalid settings file"

out=$("$HOP" settings --help)
check_contains "settings help lists keys" "$out" "status_parallel"
check_contains "settings help lists AI keys" "$out" "ai_provider"
check_contains "settings help explains interactive AI config" "$out" "Settings edits the monitoring and recording fields"

out=$("$HOP" settings set ai_provider openai)
check_contains "settings saves AI provider" "$out" "ai_provider = openai"
out=$("$HOP" settings set ai_endpoint "http://127.0.0.1:8000/v1")
check_contains "settings saves AI endpoint" "$out" "ai_endpoint = http://127.0.0.1:8000/v1"
out=$("$HOP" settings set ai_model test-model)
check_contains "settings saves AI model" "$out" "ai_model = test-model"
out=$("$HOP" settings)
check_contains "settings shows AI provider" "$out" "openai"
check_contains "settings shows AI endpoint" "$out" "http://127.0.0.1:8000/v1"
check_contains "settings shows AI model" "$out" "test-model"

rc=0
out=$("$HOP" settings set ai_provider invalid 2>&1) || rc=$?
check_status "settings rejects invalid AI provider" 1 "$rc"
check_contains "settings explains AI provider options" "$out" "openai, anthropic"

rc=0
out=$("$HOP" settings set ai_endpoint "ftp://example.com" 2>&1) || rc=$?
check_status "settings rejects invalid AI endpoint" 1 "$rc"
check_contains "settings explains AI endpoint format" "$out" "http(s) URL"

out=$(HOP_AI_PROVIDER=anthropic "$HOP" settings)
check_contains "settings AI environment override" "$out" "anthropic"
out=$("$HOP" settings reset)
check_contains "settings reset clears AI config" "$out" "Reset settings to defaults"

out=$("$HOP" ai --help)
check_contains "ai help lists create" "$out" "create \"<description>\""
out=$("$HOP" ai status)
check_contains "ai status shows unconfigured provider" "$out" "not set"
rc=0
out=$("$HOP" ai plan "server at 192.0.2.10" 2>&1) || rc=$?
check_status "ai plan rejects missing configuration" 1 "$rc"
check_contains "ai plan explains missing provider" "$out" "provider is not configured"
out=$("$HOP" completion bash)
check_contains "completion includes ai" "$out" "settings ai backup"
check_contains "completion includes settings actions" "$out" "show set reset"
check_contains "completion includes AI settings keys" "$out" "ai_provider ai_endpoint ai_model"
check_contains "completion includes AI key actions" "$out" "set clear status"
check_contains "completion includes logs command" "$out" "monitor logs doctor"
check_contains "completion includes record settings key" "$out" "ai_model record_sessions"

if [ "$(uname -s)" = "Linux" ]; then
    rc=0
    out=$("$HOP" create validname user 192.0.2.10 2>&1) || rc=$?
    check_status "create fails without secret-tool" 1 "$rc"
    check_contains "create explains missing secret-tool" "$out" "secret-tool not found"
fi

# ---------------------------------------------------------------------------
# Status and monitor commands (hermetic: wrapper probe fixtures + fake expect)
# ---------------------------------------------------------------------------
cat > "$SANDBOX/fake-expect" << 'EOF'
#!/bin/sh
if [ "${HOP_REMOTE_KIND:-}" = "script" ]; then
    exec "$HOP_REMOTE_SCRIPT" "$HOP_REMOTE_COMMAND"
fi
exit 22
EOF
chmod 700 "$SANDBOX/fake-expect"

mkdir -p "$SANDBOX/status/scripts"

cat > "$SANDBOX/status/scripts/ssh-alpha" << 'EOF'
#!/bin/sh
cat <<'PROBE'
Welcome banner
__HOP_PROBE_BEGIN__
HOST=alpha-node
KERNEL=6.8.0-45-generic
UPTIME=277740
LOAD1=1.20
LOAD5=0.98
LOAD15=0.91
CORES=8
MEM_TOTAL_KB=67108864
MEM_AVAIL_KB=27262976
MEM_FREE_KB=1048576
MEM_BUFFERS_KB=524288
MEM_CACHED_KB=20971520
SWAP_TOTAL_KB=8388608
SWAP_FREE_KB=7340032
CPU=32.0
DISK / 1572864000 1048576000 524288000 67
DISK /data 4194304000 3355443200 838860800 80
DISKIO 1048576 524288
NET 1048576 262144
PROC 31.0 25165824 python3
PROC 12.5 4194304 nginx
GPU 0 NVIDIA_A100-SXM4-80GB 84 71680 81920 63
GPU 1 NVIDIA_A100-SXM4-80GB 12 4096 81920 41
__HOP_PROBE_END__
PROBE
exit 0
exec /usr/bin/ssh alpha@192.0.2.10
EOF
chmod 700 "$SANDBOX/status/scripts/ssh-alpha"

cat > "$SANDBOX/status/scripts/ssh-down" << 'EOF'
#!/bin/sh
exit 22
EOF
chmod 700 "$SANDBOX/status/scripts/ssh-down"

run_status_hop() {
    HOP_SCRIPTS_DIR="$SANDBOX/status/scripts" HOP_SSH_DIR="$SANDBOX/status" \
        HOP_EXPECT_BIN="$SANDBOX/fake-expect" HOP_REMOTE_TIMEOUT=2 \
        "$HOP" "$@"
}

out=$(run_status_hop status)
check_contains "status overview lists online host" "$out" "alpha"
check_contains "status overview lists offline host" "$out" "down"
check_contains "status maps auth exit code" "$out" "Authentication failed"
check_contains "status overview shows header" "$out" "Status  Health"
check_contains "status overview shows summary" "$out" "2 servers · 1 online · 1 warning · 1 offline"
check_contains "status overview shows health score" "$out" "80/100"
case "$out" in
    *"cpu [▰"*) check_contains "status overview omits metric chips" "unexpected chip line" "absent" ;;
    *) echo "  ok  status overview omits metric chips" ;;
esac

out=$(run_status_hop status alpha)
check_contains "status detail shows cpu section" "$out" "1.20 / 0.98 / 0.91"
check_contains "status detail issues identify busy GPU" "$out" "GPU0 84%"
check_contains "status detail shows memory section" "$out" "12.5%"
check_contains "status detail shows disk section" "$out" "/data 3.1 TB / 3.9 TB"
check_contains "status detail shows gpu section" "$out" "NVIDIA A100-SXM4-80GB"
check_contains "status detail shows network section" "$out" "Rates   sampling..."
check_contains "status detail shows io row" "$out" "I/O     sampling..."
check_contains "status detail shows mount summary" "$out" "/data 3.1 TB / 3.9 TB"
check_contains "status detail shows gpu rows" "$out" "GPU0"
check_contains "status detail shows processes" "$out" "python3"
check_contains "status detail shows horizontal bars" "$out" "█"

out=$(run_status_hop status down)
check_contains "status detail shows offline reason" "$out" "Authentication failed"
check_contains "status offline detail suggests edit" "$out" "hop edit down"

out=$(bash -c 'source "$1/lib/core/common.sh"; STAT_STATUS[0]="online"; STAT_CPU[0]="32.0"; STAT_MEM_PCT[0]=20; STAT_DISK_PCT[0]=80; STAT_GPU_COUNT[0]=3; STAT_GPU_UTIL[0]=98; STAT_GPU_UTIL_IDX[0]=2; STAT_GPU_MEM_PCT[0]=0; status_host_issues 0' _ "$REPO_DIR")
check_contains "status issues identify busy GPU" "$out" "GPU2 98%"

out=$(run_status_hop status --json)
python3 - "$out" << 'PYEOF'
import json
import sys
payload = json.loads(sys.argv[1])
hosts = {host["name"]: host for host in payload["hosts"]}
assert hosts["alpha"]["status"] == "online"
assert hosts["alpha"]["state"] in ("ok", "warning", "critical")
assert hosts["alpha"]["gpu_count"] == 2
assert hosts["down"]["status"] == "offline"
assert hosts["down"]["error"] == "Authentication failed"
PYEOF
check_status "status --json parses and reports hosts" 0 "$?"

out=$(run_status_hop status --json alpha)
python3 - "$out" << 'PYEOF'
import json
import sys
payload = json.loads(sys.argv[1])
assert [host["name"] for host in payload["hosts"]] == ["alpha"]
PYEOF
check_status "status --json honors host filter" 0 "$?"

rc=0
out=$(run_status_hop status missing 2>&1) || rc=$?
check_status "status rejects unknown host" 1 "$rc"

out=$(run_status_hop status --help)
check_contains "status help" "$out" "Usage: hop status"

out=$(run_status_hop monitor --help)
check_contains "monitor help" "$out" "Usage: hop monitor"

rc=0
out=$(run_status_hop monitor 2>&1) || rc=$?
check_status "monitor rejects non-terminal run" 1 "$rc"
check_contains "monitor explains terminal requirement" "$out" "interactive terminal"

rc=0
out=$(run_status_hop monitor --interval nope 2>&1) || rc=$?
check_status "monitor rejects invalid interval" 1 "$rc"
check_contains "monitor explains invalid interval" "$out" "Invalid interval"

out=$("$HOP" completion bash)
check_contains "completion includes monitor" "$out" "status monitor"

# Real expect runner check (uses a fake ssh binary; skipped if expect is not installed).
if command -v expect > /dev/null 2>&1 && [ -x "$(command -v expect)" ]; then
    cat > "$SANDBOX/status/scripts/ssh-live" << 'EOF'
#!/usr/bin/env expect -f
spawn /usr/bin/ssh demo@192.0.2.10
expect {
    "*assword:" {
        send "s3cret\r"
    }
}
interact
EOF
    chmod 700 "$SANDBOX/status/scripts/ssh-live"
    cat > "$SANDBOX/status/fake-ssh" << 'EOF'
#!/bin/sh
mode=${FAKE_SSH_MODE:-ok}
case "$mode" in
    ok)
        printf 'banner\r\n__HOP_PROBE_BEGIN__\r\nHOST=live-host\r\nKERNEL=6.1\r\nUPTIME=60\r\nCORES=2\r\nMEM_TOTAL_KB=1048576\r\nMEM_AVAIL_KB=524288\r\nCPU=5.0\r\nDISK / 1048576 524288 524288 50\r\n__HOP_PROBE_END__\r\n'
        exit 0
        ;;
    changed)
        printf 'WARNING: REMOTE HOST IDENTIFICATION HAS CHANGED!\n'
        exit 255
        ;;
    hostkey)
        printf 'Host key verification failed.\n'
        exit 255
        ;;
    refused)
        printf 'ssh: connect to host 192.0.2.10 port 22: Connection refused\n'
        exit 255
        ;;
esac
EOF
    chmod 700 "$SANDBOX/status/fake-ssh"

    run_live_status() {
        HOP_SCRIPTS_DIR="$SANDBOX/status/scripts" HOP_SSH_DIR="$SANDBOX/status" \
            HOP_SSH_BIN="$SANDBOX/status/fake-ssh" HOP_EXPECT_BIN="$(command -v expect)" \
            HOP_REMOTE_TIMEOUT=5 FAKE_SSH_MODE="$1" "$HOP" status --json live
    }

    out=$(run_live_status ok)
    python3 - "$out" << 'PYEOF'
import json
import sys
payload = json.loads(sys.argv[1])
host = payload["hosts"][0]
assert host["status"] == "online", host
assert host["target"] == "192.0.2.10", host
assert host["cpu_percent"] == 5.0, host
PYEOF
    check_status "expect runner succeeds and parses probe" 0 "$?"

    out=$(run_live_status changed)
    python3 - "$out" << 'PYEOF'
import json
import sys
host = json.loads(sys.argv[1])["hosts"][0]
assert host["error"] == "Host key changed", host
PYEOF
    check_status "expect runner maps changed host key" 0 "$?"

    out=$(run_live_status hostkey)
    python3 - "$out" << 'PYEOF'
import json
import sys
host = json.loads(sys.argv[1])["hosts"][0]
assert host["error"] == "Host key verification failed", host
PYEOF
    check_status "expect runner maps host key verification failure" 0 "$?"

    out=$(run_live_status refused)
    python3 - "$out" << 'PYEOF'
import json
import sys
host = json.loads(sys.argv[1])["hosts"][0]
assert host["error"] == "Connection failed", host
PYEOF
    check_status "expect runner maps network failure" 0 "$?"

    cat > "$SANDBOX/status/fake-ssh-auth" << 'EOF'
#!/bin/sh
printf 'demo@192.0.2.10 password: '
IFS= read -r pw
printf '\nPermission denied, please try again.\n'
exit 255
EOF
    chmod 700 "$SANDBOX/status/fake-ssh-auth"
    out=$(HOP_SCRIPTS_DIR="$SANDBOX/status/scripts" HOP_SSH_DIR="$SANDBOX/status" \
        HOP_SSH_BIN="$SANDBOX/status/fake-ssh-auth" HOP_EXPECT_BIN="$(command -v expect)" \
        HOP_REMOTE_TIMEOUT=5 FAKE_SSH_MODE=ok "$HOP" status --json live)
    python3 - "$out" << 'PYEOF'
import json
import sys
host = json.loads(sys.argv[1])["hosts"][0]
assert host["error"] == "Authentication failed", host
PYEOF
    check_status "expect runner maps authentication failure" 0 "$?"
fi

# ---------------------------------------------------------------------------
# Doctor
# ---------------------------------------------------------------------------
TRUE_BIN="/usr/bin/true"
if [ ! -x "$TRUE_BIN" ]; then
    TRUE_BIN="/bin/true"
fi
mkdir -p "$SANDBOX/doctor/scripts"
chmod 700 "$SANDBOX/doctor/scripts"
cat > "$SANDBOX/doctor/scripts/ssh-keyring" << 'EOF'
#!/usr/bin/env expect -f
# Credential: service hop:keyring, account $env(USER)
spawn /usr/bin/ssh user@192.0.2.20
expect "*assword:"
interact
EOF
chmod 700 "$SANDBOX/doctor/scripts/ssh-keyring"
cat > "$SANDBOX/doctor/scripts/ssh-custom" << 'EOF'
#!/bin/sh
echo custom
EOF
chmod 700 "$SANDBOX/doctor/scripts/ssh-custom"
printf 'alpha\nbeta\n' > "$SANDBOX/doctor/favorites"
printf 'keyring\n' > "$SANDBOX/doctor/recent"

run_doctor() {
    if [ "$(uname -s)" = "Linux" ]; then
        HOP_SSH_DIR="$SANDBOX/doctor" HOP_SCRIPTS_DIR="$SANDBOX/doctor/scripts" \
            HOP_CONFIG_FILE="$SANDBOX/hop-config" HOP_STATE_DIR="$SANDBOX/doctor" \
            HOP_EXPECT_BIN="$TRUE_BIN" HOP_SSH_BIN="$TRUE_BIN" HOP_SECRET_TOOL_BIN="$TRUE_BIN" \
            "$HOP" doctor
    else
        HOP_SSH_DIR="$SANDBOX/doctor" HOP_SCRIPTS_DIR="$SANDBOX/doctor/scripts" \
            HOP_CONFIG_FILE="$SANDBOX/hop-config" HOP_STATE_DIR="$SANDBOX/doctor" \
            HOP_EXPECT_BIN="$TRUE_BIN" HOP_SSH_BIN="$TRUE_BIN" HOP_SECURITY_BIN="$TRUE_BIN" \
            "$HOP" doctor
    fi
}

rc=0
out=$(run_doctor 2>&1) || rc=$?
check_status "doctor passes on healthy sandbox" 0 "$rc"
check_contains "doctor reports keyring script credential" "$out" "192.0.2.20 · keyring credential"
check_contains "doctor reports custom script" "$out" "custom script"
check_contains "doctor reports state counts" "$out" "2 favorite(s), 1 recent"
check_contains "doctor reports settings" "$out" "status_parallel"
check_contains "doctor summary shows no failures" "$out" "0 failed"

cat > "$SANDBOX/doctor/scripts/ssh-legacy" << 'EOF'
#!/usr/bin/env expect -f
spawn /usr/bin/ssh user@192.0.2.30
expect {
    "*yes/no*" {
        send "yes\r"
        expect "*assword:"
        send "s3cret\r"
    }
    "*assword:" {
        send "s3cret\r"
    }
}
interact
EOF
chmod 700 "$SANDBOX/doctor/scripts/ssh-legacy"
out=$(run_doctor 2>&1)
check_contains "doctor warns on legacy inline password" "$out" "legacy inline password"
case "$out" in
    *s3cret*) check_contains "doctor never prints passwords" "secret leaked" "absent" ;;
    *) echo "  ok  doctor never prints passwords" ;;
esac

cat > "$SANDBOX/doctor/scripts/ssh-broken" << 'EOF'
#!/usr/bin/env expect -f
expect "never"
EOF
chmod 700 "$SANDBOX/doctor/scripts/ssh-broken"
rc=0
out=$(run_doctor 2>&1) || rc=$?
check_status "doctor fails on broken script" 1 "$rc"
check_contains "doctor explains broken script" "$out" "cannot parse ssh target"

rc=0
out=$(HOP_SSH_DIR="$SANDBOX/doctor" HOP_SCRIPTS_DIR="$SANDBOX/doctor/scripts" \
    HOP_CONFIG_FILE="$SANDBOX/hop-config" HOP_STATE_DIR="$SANDBOX/doctor" \
    HOP_EXPECT_BIN="$SANDBOX/missing-expect" HOP_SSH_BIN="$TRUE_BIN" \
    HOP_SECURITY_BIN="$TRUE_BIN" HOP_SECRET_TOOL_BIN="$TRUE_BIN" \
    "$HOP" doctor 2>&1) || rc=$?
check_status "doctor fails on missing expect" 1 "$rc"
check_contains "doctor explains missing expect" "$out" "not found (install expect)"

out=$("$HOP" doctor --help)
check_contains "doctor help" "$out" "Usage: hop doctor"
out=$("$HOP" completion bash)
check_contains "completion includes doctor" "$out" "logs doctor"

out=$("$HOP")
check_contains "bare hop without tty shows help" "$out" "Usage: hop <command> [options]"


# ---------------------------------------------------------------------------
# Structured profiles, show, test, and OpenSSH config import/export
# ---------------------------------------------------------------------------
REAL_EXPECT="$(command -v expect || true)"
profiles_dir="$SANDBOX/profiles"
mkdir -p "$profiles_dir/ssh/scripts"

cat > "$profiles_dir/fake-ssh" << 'EOF'
#!/bin/sh
if [ -n "${FAKE_LOG_FILE:-}" ]; then
    printf '%s\n' "$0" >> "$FAKE_LOG_FILE"
    printf '%s\n' "$@" >> "$FAKE_LOG_FILE"
fi
case "${FAKE_SSH_MODE:-}" in
    auth)
        printf 'Permission denied, please try again.\n' >&2
        exit 255
        ;;
    changed)
        printf 'WARNING: REMOTE HOST IDENTIFICATION HAS CHANGED!\n' >&2
        exit 255
        ;;
esac
exit 0
EOF
chmod 700 "$profiles_dir/fake-ssh"

run_profiles() {
    HOP_SSH_DIR="$profiles_dir/ssh" HOP_SCRIPTS_DIR="$profiles_dir/ssh/scripts" \
        HOP_CONFIG_FILE="$profiles_dir/config" HOP_STATE_DIR="$profiles_dir" \
        HOP_SSH_BIN="$profiles_dir/fake-ssh" HOP_EXPECT_BIN="${REAL_EXPECT:-}" \
        HOP_RECORD_SESSIONS=off FAKE_LOG_FILE="$profiles_dir/args.log" \
        FAKE_SSH_MODE="${FAKE_SSH_MODE:-}" \
        "$HOP" "$@"
}

out=$("$HOP" --help)
check_contains "help lists show command" "$out" "show <index|name>"
check_contains "help lists test command" "$out" "test <index|name>"
check_contains "help lists import command" "$out" "import [config-file]"
check_contains "help lists export command" "$out" "export [--output FILE]"

out=$("$HOP" show --help)
check_contains "show help lists usage" "$out" "Usage: hop show"
out=$("$HOP" test --help)
check_contains "test help lists timeout" "$out" "--timeout N"
out=$("$HOP" edit --help)
check_contains "edit help lists raw" "$out" "--raw"
check_contains "edit help lists profile flags" "$out" "--proxy-jump"
out=$("$HOP" import --help)
check_contains "import help explains overwrite" "$out" "--overwrite"
out=$("$HOP" export --help)
check_contains "export help explains output" "$out" "--output FILE"

rm -f "$profiles_dir/args.log"
out=$(run_profiles create keybox deploy 192.0.2.50 --auth key \
    --identity /tmp/id_ed25519 --port 2222 --proxy-jump ops@bastion \
    --connect-timeout 5 --keepalive 30 --compression on --agent-forward on \
    --local-forward 8080:127.0.0.1:80 --remote-forward 9090:127.0.0.1:90 \
    --dynamic-forward 1080 --ssh-option 'ProxyCommand=ssh -W %h:%p jump' \
    --group prod --tags web,gpu --comment 'Key box')
check_contains "create key profile succeeds" "$out" "Created script"
check_contains "create key profile reports auth" "$out" "key (/tmp/id_ed25519)"

if [ -f "$profiles_dir/ssh/scripts/ssh-keybox" ] && [ -x "$profiles_dir/ssh/scripts/ssh-keybox" ]; then
    echo "  ok  key profile script exists and is executable"
else
    echo "FAIL  key profile script missing or not executable"
    failures=$((failures + 1))
fi

keybox_script=$(cat "$profiles_dir/ssh/scripts/ssh-keybox")
check_contains "key script starts with sh" "$keybox_script" "#!/bin/sh"
check_contains "key script stores profile marker" "$keybox_script" "# hop-profile: 1"
check_contains "key script stores auth" "$keybox_script" "# hop-auth: key"
check_contains "key script stores identity" "$keybox_script" "# hop-identity: /tmp/id_ed25519"
check_contains "key script stores proxyjump" "$keybox_script" "# hop-proxy-jump: ops@bastion"
check_contains "key script stores timeout" "$keybox_script" "# hop-connect-timeout: 5"
check_contains "key script stores keepalive" "$keybox_script" "# hop-keepalive: 30"
check_contains "key script stores compression" "$keybox_script" "# hop-compression: on"
check_contains "key script stores agent forwarding" "$keybox_script" "# hop-agent-forward: on"
check_contains "key script stores local forward" "$keybox_script" "# hop-forward-local: 8080:127.0.0.1:80"
check_contains "key script stores remote forward" "$keybox_script" "# hop-forward-remote: 9090:127.0.0.1:90"
check_contains "key script stores dynamic forward" "$keybox_script" "# hop-forward-dynamic: 1080"
check_contains "key script stores option" "$keybox_script" "# hop-option: ProxyCommand=ssh -W %h:%p jump"
check_contains "key script stores group" "$keybox_script" "# hop-group: prod"
check_contains "key script stores tags" "$keybox_script" "# hop-tags: web,gpu"
check_contains "key script stores comment" "$keybox_script" "# hop-comment: Key box"

out=$(run_profiles show keybox)
check_contains "show reports target" "$out" "deploy@192.0.2.50:2222"
check_contains "show reports auth" "$out" "key (/tmp/id_ed25519)"
check_contains "show reports keyring-free credential" "$out" "none (key authentication)"
check_contains "show reports proxyjump" "$out" "ProxyJump     ops@bastion"
check_contains "show reports timeout" "$out" "Timeout       5s"
check_contains "show reports keepalive" "$out" "Keepalive     30s"
check_contains "show reports local forward" "$out" "Local fwd     8080:127.0.0.1:80"
check_contains "show reports remote forward" "$out" "Remote fwd    9090:127.0.0.1:90"
check_contains "show reports dynamic forward" "$out" "Dynamic fwd   1080"
check_contains "show reports options" "$out" "ProxyCommand=ssh -W %h:%p jump"
check_contains "show previews ssh command" "$out" "ssh '-p' '2222' '-J' 'ops@bastion' '-L' '8080:127.0.0.1:80'"
check_contains "show previews identity in command" "$out" "'-i' '/tmp/id_ed25519' '-o' 'IdentitiesOnly=yes'"

: > "$profiles_dir/args.log"
FAKE_LOG_FILE="$profiles_dir/args.log" "$profiles_dir/ssh/scripts/ssh-keybox"
logged=$(cat "$profiles_dir/args.log")
check_contains "key script runs ssh binary" "$logged" "$profiles_dir/fake-ssh"
check_contains "key script passes port" "$logged" "2222"
check_contains "key script passes proxyjump" "$logged" "ops@bastion"
check_contains "key script passes local forward" "$logged" "8080:127.0.0.1:80"
check_contains "key script passes remote forward" "$logged" "9090:127.0.0.1:90"
check_contains "key script passes dynamic forward" "$logged" "1080"
check_contains "key script passes identity" "$logged" "/tmp/id_ed25519"
check_contains "key script passes IdentitiesOnly" "$logged" "IdentitiesOnly=yes"
check_contains "key script passes proxy command option" "$logged" "ProxyCommand=ssh -W %h:%p jump"
check_contains "key script targets user and host" "$logged" "deploy@192.0.2.50"
case "$logged" in
    *BatchMode=yes*) check_contains "interactive key launch omits BatchMode" "unexpected BatchMode" "absent" ;;
    *) echo "  ok  interactive key launch omits BatchMode" ;;
esac

if [ -n "$REAL_EXPECT" ]; then
    : > "$profiles_dir/args.log"
    out=$(run_profiles test keybox --timeout 5)
    check_contains "test succeeds on key profile" "$out" "Connection OK: keybox (deploy@192.0.2.50:2222)"
    logged=$(cat "$profiles_dir/args.log")
    check_contains "test runs remote command" "$logged" "true"
    check_contains "test uses batch mode" "$logged" "BatchMode=yes"
    check_contains "test enforces strict host keys" "$logged" "StrictHostKeyChecking=yes"

    rc=0
    out=$(FAKE_SSH_MODE=auth run_profiles test keybox --timeout 5 2>&1) || rc=$?
    check_status "test fails on authentication error" 1 "$rc"
    check_contains "test names authentication failure" "$out" "Authentication failed"

    rc=0
    out=$(FAKE_SSH_MODE=changed run_profiles test keybox --timeout 5 2>&1) || rc=$?
    check_status "test fails on changed host key" 1 "$rc"
    check_contains "test names changed host key" "$out" "Host key changed"
else
    echo "  skip  live expect test checks (expect missing)"
fi

rc=0
out=$(run_profiles test keybox --timeout 0 2>&1) || rc=$?
check_status "test rejects invalid timeout" 1 "$rc"
check_contains "test explains invalid timeout" "$out" "Invalid timeout"

out=$(run_profiles edit keybox --port 2200 --keepalive 45 --comment "Updated key box")
check_contains "edit updates profile fields" "$out" "Updated script"
out=$(run_profiles show keybox)
check_contains "edit updates port" "$out" "deploy@192.0.2.50:2200"
check_contains "edit updates keepalive" "$out" "Keepalive     45s"
check_contains "edit updates comment" "$out" "Updated key box"

out=$(run_profiles edit keybox --clear-forwards --local-forward 1081:127.0.0.1:81)
check_contains "edit replaces forwards" "$out" "Updated script"
out=$(run_profiles show keybox)
check_contains "edit keeps new local forward" "$out" "Local fwd     1081:127.0.0.1:81"
case "$out" in
    *"Remote fwd"*) check_contains "edit clears old remote forward" "unexpected remote forward" "absent" ;;
    *) echo "  ok  edit clears old remote forward" ;;
esac

out=$(run_profiles edit keybox --auth agent --identity "" --certificate "")
check_contains "edit switches to agent auth" "$out" "agent / default keys"
out=$(run_profiles show keybox)
check_contains "show reports agent auth" "$out" "agent / default keys"
case "$out" in
    *IdentitiesOnly*) check_contains "agent command omits identity" "unexpected identity flag" "absent" ;;
    *) echo "  ok  agent command omits identity flag" ;;
esac

out=$(run_profiles create certbox ops 192.0.2.51 --auth key \
    --identity /tmp/id_cert --certificate /tmp/id_cert-cert.pub)
check_contains "create key profile with certificate" "$out" "Created script"
out=$(run_profiles show certbox)
check_contains "show reports certificate" "$out" "Certificate   /tmp/id_cert-cert.pub"
check_contains "show previews certificate option" "$out" "CertificateFile=/tmp/id_cert-cert.pub"

out=$(run_profiles create agentbox admin 192.0.2.52 --auth agent)
check_contains "create agent profile" "$out" "Created script"
out=$(run_profiles show agentbox)
check_contains "show agent profile target" "$out" "admin@192.0.2.52"
check_contains "show agent profile auth" "$out" "agent / default keys"

rc=0
out=$(run_profiles edit keybox 2>&1) || rc=$?
check_status "edit without tty or flags fails" 1 "$rc"
check_contains "edit explains terminal requirement" "$out" "requires an interactive terminal"

rc=0
out=$(run_profiles edit keybox --raw --port 23 2>&1) || rc=$?
check_status "edit rejects raw with field flags" 1 "$rc"
check_contains "edit explains raw conflict" "$out" "--raw cannot be combined"

rc=0
out=$(run_profiles create keybad user 192.0.2.53 --auth key 2>&1) || rc=$?
check_status "create rejects key auth without identity" 1 "$rc"
check_contains "create explains missing identity" "$out" "identity: required for key authentication"

rc=0
out=$(run_profiles create badauth user 192.0.2.53 --auth agent --identity /tmp/x 2>&1) || rc=$?
check_status "create rejects identity with agent auth" 1 "$rc"
check_contains "create explains identity scope" "$out" "identity: only used with key authentication"

rc=0
out=$(run_profiles create badcert user 192.0.2.53 --certificate /tmp/c 2>&1) || rc=$?
check_status "create rejects certificate with password auth" 1 "$rc"
check_contains "create explains certificate scope" "$out" "certificate: only used with key authentication"

rc=0
out=$(run_profiles create badkey user 192.0.2.53 --auth key --identity '/tmp/{key}' 2>&1) || rc=$?
check_status "create rejects unsafe identity path" 1 "$rc"
check_contains "create explains unsafe identity path" "$out" "identity: use a single-line path"

rc=0
out=$(run_profiles create badproxy user 192.0.2.53 --proxy-jump '-oProxyCommand=x' 2>&1) || rc=$?
check_status "create rejects option-like proxyjump" 1 "$rc"
check_contains "create explains proxyjump validation" "$out" "proxyjump: use [user@]host[:port]"

rc=0
out=$(run_profiles create badfwd user 192.0.2.53 --local-forward broken 2>&1) || rc=$?
check_status "create rejects invalid forward" 1 "$rc"
check_contains "create explains forward validation" "$out" "forward: use [bind:]port:host:hostport"

rc=0
out=$(run_profiles create baddyn user 192.0.2.53 --dynamic-forward 70000 2>&1) || rc=$?
check_status "create rejects invalid dynamic port" 1 "$rc"
check_contains "create explains dynamic port validation" "$out" "dynamic forward: enter a port from 1 to 65535"

rc=0
out=$(run_profiles create badopt user 192.0.2.53 --ssh-option NoEquals 2>&1) || rc=$?
check_status "create rejects malformed ssh option" 1 "$rc"
check_contains "create explains option validation" "$out" "options: use Key=Value entries"

rc=0
out=$(run_profiles create badopt user 192.0.2.53 --ssh-option 'ProxyCommand=ssh {x}' 2>&1) || rc=$?
check_status "create rejects braces in option" 1 "$rc"

rc=0
out=$(run_profiles create dup user 192.0.2.53 "note one" --comment "note two" 2>&1) || rc=$?
check_status "create rejects duplicate comment" 1 "$rc"
check_contains "create explains duplicate comment" "$out" "Comment given both positionally and with --comment"

out=$(run_profiles create --help)
check_contains "create help lists key auth" "$out" "--auth MODE"

cat > "$profiles_dir/ssh/scripts/ssh-legacy" << 'EOF'
#!/usr/bin/env expect -f
# hop-comment: Legacy box
spawn /usr/bin/ssh -p 2222 old@192.0.2.70
expect {
    "*assword:" {
        send "s3cret\r"
    }
}
interact
EOF
chmod 700 "$profiles_dir/ssh/scripts/ssh-legacy"
out=$(run_profiles show legacy)
check_contains "show reads legacy target and port" "$out" "old@192.0.2.70:2222"
check_contains "show reads legacy comment" "$out" "Legacy box"
check_contains "show treats legacy script as password auth" "$out" "password (system keyring)"

# Import / export sandbox
import_dir="$SANDBOX/import"
mkdir -p "$import_dir/ssh/scripts"
run_import() {
    HOP_SSH_DIR="$import_dir/ssh" HOP_SCRIPTS_DIR="$import_dir/ssh/scripts" \
        HOP_CONFIG_FILE="$import_dir/config" HOP_STATE_DIR="$import_dir" \
        HOP_RECORD_SESSIONS=off "$HOP" "$@"
}

cat > "$import_dir/extra.conf" << 'EOF'
Host included
    HostName 192.0.2.64
    User incuser
    IdentityFile /keys/id_rsa
    ConnectTimeout 0
    Compression maybe
EOF
cat > "$import_dir/ssh_config" << 'EOF'
Include extra.conf

Host web
    HostName 192.0.2.60
    User deploy
    Port 2222
    IdentityFile ~/.ssh/id_ed25519
    CertificateFile ~/.ssh/id_ed25519-cert.pub
    ProxyJump ops@bastion:22
    ConnectTimeout 8
    ServerAliveInterval 45
    Compression yes
    ForwardAgent yes
    LocalForward 8080 127.0.0.1:80
    RemoteForward 9090 127.0.0.1:90
    DynamicForward 1080
    ServerAliveCountMax 4
    # hop-group: prod
    # hop-tags: web,edge
    # hop-comment: Imported web

Host db
    HostName 192.0.2.61
    User dba

Host ignored-*
    User wild

Host bad/name
    HostName 192.0.2.63

Host *
    ServerAliveInterval 60
    StrictHostKeyChecking accept-new

Match host ignored
    User skipped
EOF

rc=0
out=$(run_import import "$import_dir/ssh_config" --dry-run 2>&1) || rc=$?
check_status "import dry run succeeds" 0 "$rc"
check_contains "import dry run reports profiles" "$out" "3 profile(s) would be imported"
check_contains "import dry run reports skipped host" "$out" "Skipped Host bad/name"
check_contains "import warns on Match block" "$out" "Match block skipped"
check_contains "import dry run includes wildcard options" "$out" "Skipped Host bad/name: invalid hop profile name"
if [ ! -f "$import_dir/ssh/scripts/ssh-web" ]; then
    echo "  ok  import dry run writes nothing"
else
    echo "FAIL  import dry run created a script"
    failures=$((failures + 1))
fi

out=$(run_import import "$import_dir/ssh_config")
check_contains "import succeeds" "$out" "Imported 3 profile(s), 0 skipped"

out=$(run_import show web)
check_contains "import maps hostname" "$out" "deploy@192.0.2.60:2222"
check_contains "import maps identity to key auth" "$out" "key (~/.ssh/id_ed25519)"
check_contains "import maps certificate" "$out" "Certificate   ~/.ssh/id_ed25519-cert.pub"
check_contains "import maps proxyjump" "$out" "ProxyJump     ops@bastion:22"
check_contains "import maps timeout" "$out" "Timeout       8s"
check_contains "import maps keepalive" "$out" "Keepalive     45s"
check_contains "import maps compression" "$out" "Compression   on"
check_contains "import maps agent forwarding" "$out" "Agent forward on"
check_contains "import maps two-token local forward" "$out" "Local fwd     8080:127.0.0.1:80"
check_contains "import maps two-token remote forward" "$out" "Remote fwd    9090:127.0.0.1:90"
check_contains "import maps dynamic forward" "$out" "Dynamic fwd   1080"
check_contains "import preserves unknown option" "$out" "ServerAliveCountMax=4"
check_contains "import preserves wildcard option" "$out" "StrictHostKeyChecking=accept-new"
check_contains "import reads hop group comment" "$out" "Group         prod"
check_contains "import reads hop tags comment" "$out" "Tags          web,edge"
check_contains "import reads hop comment" "$out" "Imported web"

out=$(run_import show included)
check_contains "import includes Host blocks" "$out" "incuser@192.0.2.64"
check_contains "import maps included identity" "$out" "key (/keys/id_rsa)"
check_contains "import keeps wildcard keepalive" "$out" "Keepalive     60s"
check_contains "import preserves invalid timeout as option" "$out" "ConnectTimeout=0"
check_contains "import preserves invalid compression as option" "$out" "Compression=maybe"

out=$(run_import show db)
check_contains "import uses agent without identity" "$out" "agent / default keys"
check_contains "import applies wildcard keepalive" "$out" "Keepalive     60s"
check_contains "import applies wildcard option" "$out" "StrictHostKeyChecking=accept-new"

out=$(run_import list --filter prod)
check_contains "list filter counts matches" "$out" "SSH Scripts (1 of 3)"
check_contains "list filter matches group" "$out" "3. web"
case "$out" in
    *"1. db"* | *"2. included"*) check_contains "list filter hides non-matches" "unexpected row" "absent" ;;
    *) echo "  ok  list filter hides non-matches" ;;
esac
out=$(run_import list --filter dba)
check_contains "list filter matches user and keeps original index" "$out" "1. db"
out=$(run_import list --filter 192.0.2.64)
check_contains "list filter matches host" "$out" "2. included"
out=$(run_import list --filter bastion)
check_contains "list filter matches proxy jump" "$out" "3. web"
out=$(run_import list --filter=web,edge)
check_contains "list filter matches tags" "$out" "3. web"
out=$(run_import list --filter nomatch)
check_contains "list filter reports zero matches" "$out" "SSH Scripts (0 of 3)"
check_contains "list filter explains no matches" "$out" "No scripts match \"nomatch\""
rc=0
out=$(run_import list --filter 2>&1) || rc=$?
check_status "list rejects missing filter value" 1 "$rc"
check_contains "list explains missing filter value" "$out" "--filter requires a query"
rc=0
out=$(run_import list --filter "" 2>&1) || rc=$?
check_status "list rejects empty filter" 1 "$rc"
check_contains "list explains empty filter" "$out" "--filter requires a non-empty query"

out=$(run_import import "$import_dir/ssh_config")
check_contains "import skips existing profiles" "$out" "Imported 0 profile(s), 3 skipped"

cat > "$import_dir/update.conf" << 'EOF'
Host db
    HostName 192.0.2.99
    User dba2
EOF
out=$(run_import import "$import_dir/update.conf" --overwrite)
check_contains "import overwrite replaces existing profile" "$out" "Imported 1 profile(s), 0 skipped"
out=$(run_import show db)
check_contains "import overwrite updates host" "$out" "dba2@192.0.2.99"

out=$(run_import export web db included)
check_contains "export writes Host block" "$out" "Host web"
check_contains "export writes HostName" "$out" "HostName 192.0.2.60"
check_contains "export writes User" "$out" "User deploy"
check_contains "export writes Port" "$out" "Port 2222"
check_contains "export writes IdentityFile" "$out" "IdentityFile ~/.ssh/id_ed25519"
check_contains "export writes CertificateFile" "$out" "CertificateFile ~/.ssh/id_ed25519-cert.pub"
check_contains "export writes ProxyJump" "$out" "ProxyJump ops@bastion:22"
check_contains "export writes ConnectTimeout" "$out" "ConnectTimeout 8"
check_contains "export writes ServerAliveInterval" "$out" "ServerAliveInterval 45"
check_contains "export writes Compression" "$out" "Compression yes"
check_contains "export writes ForwardAgent" "$out" "ForwardAgent yes"
check_contains "export writes LocalForward" "$out" "LocalForward 8080:127.0.0.1:80"
check_contains "export writes RemoteForward" "$out" "RemoteForward 9090:127.0.0.1:90"
check_contains "export writes DynamicForward" "$out" "DynamicForward 1080"
check_contains "export writes preserved option" "$out" "ServerAliveCountMax 4"
check_contains "export writes hop group" "$out" "# hop-group: prod"
check_contains "export writes hop tags" "$out" "# hop-tags: web,edge"
check_contains "export writes hop comment" "$out" "# hop-comment: Imported web"
case "$out" in
    *Password* | *password*) check_contains "export omits passwords" "unexpected password text" "absent" ;;
    *) echo "  ok  export omits passwords" ;;
esac

export_file="$import_dir/exported_config"
out=$(run_import export web db included --output "$export_file")
check_contains "export --output writes file" "$out" "Exported 3 profile(s)"
export_mode=$(python3 -c 'import os,sys; print(oct(os.stat(sys.argv[1]).st_mode & 0o777))' "$export_file")
if [ "$export_mode" = "0o600" ]; then
    echo "  ok  export file mode is 600"
else
    echo "FAIL  export file mode is $export_mode, expected 0o600"
    failures=$((failures + 1))
fi

rc=0
out=$(run_import export web --output "$export_file" 2>&1) || rc=$?
check_status "export refuses existing file" 1 "$rc"
check_contains "export explains existing file" "$out" "use --force to overwrite"
out=$(run_import export web --output "$export_file" --force)
check_contains "export force overwrites file" "$out" "Exported 1 profile(s)"

round_dir="$SANDBOX/roundtrip"
mkdir -p "$round_dir/ssh/scripts"
run_round() {
    HOP_SSH_DIR="$round_dir/ssh" HOP_SCRIPTS_DIR="$round_dir/ssh/scripts" \
        HOP_CONFIG_FILE="$round_dir/config" HOP_STATE_DIR="$round_dir" \
        HOP_RECORD_SESSIONS=off "$HOP" "$@"
}
out=$(run_import export web db included --output "$export_file" --force)
out=$(run_round import "$export_file")
check_contains "export roundtrip imports" "$out" "Imported 3 profile(s), 0 skipped"
out=$(run_round show web)
check_contains "roundtrip keeps target" "$out" "deploy@192.0.2.60:2222"
check_contains "roundtrip keeps identity" "$out" "key (~/.ssh/id_ed25519)"
check_contains "roundtrip keeps certificate" "$out" "Certificate   ~/.ssh/id_ed25519-cert.pub"
check_contains "roundtrip keeps proxyjump" "$out" "ProxyJump     ops@bastion:22"
check_contains "roundtrip keeps forwards" "$out" "Local fwd     8080:127.0.0.1:80"
check_contains "roundtrip keeps options" "$out" "ServerAliveCountMax=4"
check_contains "roundtrip keeps group" "$out" "Group         prod"
check_contains "roundtrip keeps tags" "$out" "Tags          web,edge"
check_contains "roundtrip keeps comment" "$out" "Imported web"
out=$(run_round show included)
check_contains "roundtrip keeps option with value" "$out" "Compression=maybe"
check_contains "roundtrip keeps timeout option" "$out" "ConnectTimeout=0"

# Option values with spaces survive export and re-import.
out=$(run_profiles export keybox)
check_contains "export keybox option with spaces" "$out" "ProxyCommand ssh -W %h:%p jump"
key_export="$profiles_dir/keybox_config"
run_profiles export keybox --output "$key_export" > /dev/null
round2_dir="$SANDBOX/roundtrip-key"
mkdir -p "$round2_dir/ssh/scripts"
out=$(HOP_SSH_DIR="$round2_dir/ssh" HOP_SCRIPTS_DIR="$round2_dir/ssh/scripts" \
    HOP_CONFIG_FILE="$round2_dir/config" HOP_STATE_DIR="$round2_dir" \
    HOP_RECORD_SESSIONS=off "$HOP" import "$key_export")
check_contains "keybox export imports" "$out" "Imported 1 profile(s), 0 skipped"
out=$(HOP_SSH_DIR="$round2_dir/ssh" HOP_SCRIPTS_DIR="$round2_dir/ssh/scripts" \
    HOP_CONFIG_FILE="$round2_dir/config" HOP_STATE_DIR="$round2_dir" \
    HOP_RECORD_SESSIONS=off "$HOP" show keybox)
check_contains "keybox roundtrip keeps option with spaces" "$out" "ProxyCommand=ssh -W %h:%p jump"
check_contains "keybox roundtrip keeps forward" "$out" "Local fwd     1081:127.0.0.1:81"
check_contains "keybox roundtrip keeps group" "$out" "Group         prod"

out=$("$HOP" completion bash)
check_contains "completion includes show test import export" "$out" "show test import export"
out=$("$HOP" completion bash)
check_contains "completion includes new commands" "$out" "tmux screen quick sftp scp forward"
check_contains "completion includes logs export prune" "$out" "list show export prune remove"
check_contains "completion includes retention setting key" "$out" "record_sessions log_retention_days"

# ---------------------------------------------------------------------------
# Quick connect, multiplexer, transfers, port forward manager
# ---------------------------------------------------------------------------
out=$("$HOP" --help)
check_contains "help lists quick command" "$out" "quick <user@host[:port]>"
check_contains "help lists tmux command" "$out" "tmux <index|name>"
check_contains "help lists screen command" "$out" "screen <index|name>"
check_contains "help lists sftp command" "$out" "sftp <index|name>"
check_contains "help lists scp command" "$out" "scp <index|name>"
check_contains "help lists forward command" "$out" "forward <index|name>"

out=$("$HOP" quick --help)
check_contains "quick help shows usage" "$out" "Usage: hop quick"
check_contains "quick help lists identity" "$out" "--identity PATH"
out=$("$HOP" tmux --help)
check_contains "tmux help shows session flag" "$out" "--session NAME"
out=$("$HOP" screen --help)
check_contains "screen help shows session flag" "$out" "--session NAME"
out=$("$HOP" sftp --help)
check_contains "sftp help shows usage" "$out" "Usage: hop sftp"
out=$("$HOP" scp --help)
check_contains "scp help explains remote prefix" "$out" "prefixing"
out=$("$HOP" forward --help)
check_contains "forward help shows usage" "$out" "Usage: hop forward"
check_contains "forward help lists add flags" "$out" "--add-local SPEC"
out=$("$HOP" help forward)
check_contains "help forward routes to forward help" "$out" "Usage: hop forward"

: > "$profiles_dir/args.log"
out=$(run_profiles quick deploy@192.0.2.10:2200 --identity /tmp/qkey \
    --proxy-jump jump@bastion --keepalive 30 --compression on)
logged=$(cat "$profiles_dir/args.log")
check_contains "quick runs ssh binary" "$logged" "$profiles_dir/fake-ssh"
check_contains "quick passes target port" "$logged" "2200"
check_contains "quick passes identity" "$logged" "/tmp/qkey"
check_contains "quick passes proxyjump" "$logged" "jump@bastion"
check_contains "quick passes keepalive" "$logged" "ServerAliveInterval=30"
check_contains "quick passes compression" "$logged" "Compression=yes"
check_contains "quick targets user and host" "$logged" "deploy@192.0.2.10"
if [ ! -f "$profiles_dir/ssh/scripts/ssh-quick" ] && [ ! -f "$profiles_dir/ssh/scripts/ssh-deploy" ]; then
    echo "  ok  quick does not create a saved profile"
else
    echo "FAIL  quick created a saved profile"
    failures=$((failures + 1))
fi

: > "$profiles_dir/args.log"
out=$(run_profiles quick admin@192.0.2.20 --auth agent -p 2222)
logged=$(cat "$profiles_dir/args.log")
check_contains "quick agent target" "$logged" "admin@192.0.2.20"
check_contains "quick port flag" "$logged" "2222"
case "$logged" in
    *IdentitiesOnly*) check_contains "quick agent omits identity" "unexpected identity" "absent" ;;
    *) echo "  ok  quick agent omits identity" ;;
esac

rc=0
out=$(run_profiles quick 192.0.2.10 2>&1) || rc=$?
check_status "quick rejects target without user" 1 "$rc"
check_contains "quick explains missing user" "$out" "requires user@host"
rc=0
out=$(run_profiles quick deploy@192.0.2.10:bad 2>&1) || rc=$?
check_status "quick rejects invalid port" 1 "$rc"
check_contains "quick explains invalid target port" "$out" "Invalid port in quick target"
rc=0
out=$(run_profiles quick deploy@192.0.2.10:2200 --port 2201 2>&1) || rc=$?
check_status "quick rejects duplicate port" 1 "$rc"
check_contains "quick explains duplicate port" "$out" "Port given both"
rc=0
out=$(run_profiles quick deploy@192.0.2.10 --group prod 2>&1) || rc=$?
check_status "quick rejects saved-profile flags" 1 "$rc"
check_contains "quick explains saved-profile flag scope" "$out" "only for saved profiles"

# tmux / screen use the saved profile and pass an interactive remote command.
: > "$profiles_dir/args.log"
out=$(run_profiles tmux keybox --session work)
logged=$(cat "$profiles_dir/args.log")
check_contains "tmux targets saved profile host" "$logged" "deploy@192.0.2.50"
check_contains "tmux runs remote tmux command" "$logged" "tmux new-session -A -s work"
case "$logged" in
    *BatchMode=yes*) check_contains "tmux omits BatchMode" "unexpected BatchMode" "absent" ;;
    *) echo "  ok  tmux omits BatchMode" ;;
esac
: > "$profiles_dir/args.log"
out=$(run_profiles screen keybox --session build)
logged=$(cat "$profiles_dir/args.log")
check_contains "screen runs remote screen command" "$logged" "screen -dR build"
case "$logged" in
    *BatchMode=yes*) check_contains "screen omits BatchMode" "unexpected BatchMode" "absent" ;;
    *) echo "  ok  screen omits BatchMode" ;;
esac
: > "$profiles_dir/args.log"
out=$(run_profiles tmux keybox)
logged=$(cat "$profiles_dir/args.log")
check_contains "tmux default session is hop" "$logged" "tmux new-session -A -s hop"
rc=0
out=$(run_profiles tmux keybox --session 'bad;name' 2>&1) || rc=$?
check_status "tmux rejects unsafe session" 1 "$rc"
check_contains "tmux explains invalid session" "$out" "Invalid session name"
rc=0
out=$(run_profiles screen keybox --session 2>&1) || rc=$?
check_status "screen rejects missing session value" 1 "$rc"
rc=0
out=$(run_profiles tmux missing 2>&1) || rc=$?
check_status "tmux rejects unknown profile" 1 "$rc"
rc=0
out=$(run_profiles tmux legacy 2>&1) || rc=$?
check_status "tmux rejects legacy script remote command" 1 "$rc"
check_contains "tmux explains legacy migration" "$out" "migrate it with 'hop edit legacy'"

# Transfer binaries log argv so we can verify profile options.
cat > "$profiles_dir/fake-sftp" << 'EOF'
#!/bin/sh
printf 'sftp\n' >> "$FAKE_LOG_FILE"
printf '%s\n' "$@" >> "$FAKE_LOG_FILE"
EOF
cat > "$profiles_dir/fake-scp" << 'EOF'
#!/bin/sh
printf 'scp\n' >> "$FAKE_LOG_FILE"
printf '%s\n' "$@" >> "$FAKE_LOG_FILE"
EOF
chmod 700 "$profiles_dir/fake-sftp" "$profiles_dir/fake-scp"

out=$(run_profiles create transferbox ops 192.0.2.80 --auth key \
    --identity /tmp/id_transfer --port 2222 --proxy-jump ops@bastion --compression on)
check_contains "transfer profile created" "$out" "Created script"

run_transfer() {
    HOP_SSH_DIR="$profiles_dir/ssh" HOP_SCRIPTS_DIR="$profiles_dir/ssh/scripts" \
        HOP_CONFIG_FILE="$profiles_dir/config" HOP_STATE_DIR="$profiles_dir" \
        HOP_SSH_BIN="$profiles_dir/fake-ssh" HOP_SFTP_BIN="$profiles_dir/fake-sftp" \
        HOP_SCP_BIN="$profiles_dir/fake-scp" HOP_EXPECT_BIN="${REAL_EXPECT:-}" \
        HOP_RECORD_SESSIONS=off FAKE_LOG_FILE="$profiles_dir/args.log" \
        "$HOP" "$@"
}

: > "$profiles_dir/args.log"
out=$(run_transfer sftp transferbox /var/log)
logged=$(cat "$profiles_dir/args.log")
check_contains "sftp runs sftp binary" "$logged" "sftp"
check_contains "sftp passes port flag" "$logged" "-P"
check_contains "sftp passes port" "$logged" "2222"
check_contains "sftp passes proxyjump option" "$logged" "ProxyJump=ops@bastion"
check_contains "sftp passes identity" "$logged" "/tmp/id_transfer"
check_contains "sftp passes compression" "$logged" "Compression=yes"
check_contains "sftp passes remote path" "$logged" "ops@192.0.2.80:/var/log"

: > "$profiles_dir/args.log"
out=$(run_transfer scp transferbox -r ./dist :/srv/app/dist)
logged=$(cat "$profiles_dir/args.log")
check_contains "scp runs scp binary" "$logged" "scp"
check_contains "scp passes port flag" "$logged" "-P"
check_contains "scp passes proxyjump option" "$logged" "ProxyJump=ops@bastion"
check_contains "scp passes recursive flag" "$logged" "-r"
check_contains "scp keeps local source" "$logged" "./dist"
check_contains "scp rewrites remote destination" "$logged" "ops@192.0.2.80:/srv/app/dist"

: > "$profiles_dir/args.log"
out=$(run_transfer scp transferbox :/var/log/app.log ./app.log)
logged=$(cat "$profiles_dir/args.log")
check_contains "scp rewrites remote source" "$logged" "ops@192.0.2.80:/var/log/app.log"
check_contains "scp keeps local destination" "$logged" "./app.log"

rc=0
out=$(run_transfer scp transferbox ./a :/b :/c 2>&1) || rc=$?
check_status "scp rejects extra paths" 1 "$rc"
rc=0
out=$(run_transfer scp transferbox ./a ./b 2>&1) || rc=$?
check_status "scp rejects two local paths" 1 "$rc"
check_contains "scp explains remote prefix requirement" "$out" "exactly one remote path"
rc=0
out=$(run_transfer scp transferbox :/a :/b 2>&1) || rc=$?
check_status "scp rejects two remote paths" 1 "$rc"
rc=0
out=$(run_transfer scp transferbox ./a:weird :/b 2>&1) || rc=$?
check_status "scp rejects local colon path" 1 "$rc"
check_contains "scp explains local colon path" "$out" "must not contain ':'"
rc=0
out=$(run_transfer scp transferbox -x ./a :/b 2>&1) || rc=$?
check_status "scp rejects unknown option" 1 "$rc"
rc=0
out=$(run_transfer sftp transferbox -bad 2>&1) || rc=$?
check_status "sftp rejects unknown option" 1 "$rc"
rc=0
out=$(run_transfer sftp 2>&1) || rc=$?
check_status "sftp rejects missing profile" 1 "$rc"
check_contains "sftp explains missing profile" "$out" "Usage: hop sftp"

if [ -n "$REAL_EXPECT" ] && [ -x "$REAL_EXPECT" ]; then
    pw_sftp="$profiles_dir/pw-sftp"
    cat > "$pw_sftp" << 'EOF'
#!/bin/sh
stty -echo 2>/dev/null || true
printf 'Password: '
IFS= read -r pw
stty echo 2>/dev/null || true
if [ "$pw" != "s3cret-transfer" ]; then
    printf 'Permission denied\n'
    exit 1
fi
printf 'SFTP-OK %s\n' "$*"
exit 0
EOF
    chmod 700 "$pw_sftp"
    fake_security="$profiles_dir/fake-security"
    cat > "$fake_security" << 'EOF'
#!/bin/sh
case "$1" in
    find-generic-password | lookup)
        printf 's3cret-transfer\n'
        exit 0
        ;;
esac
exit 1
EOF
    chmod 700 "$fake_security"
    cat > "$profiles_dir/ssh/scripts/ssh-pwtransfer" << 'EOF'
#!/bin/sh
# hop-profile: 1
# hop-user: pwuser
# hop-host: 192.0.2.81
# hop-port: 22
# hop-auth: password
# Credential: service hop:pwtransfer, account $env(USER)
EOF
    chmod 700 "$profiles_dir/ssh/scripts/ssh-pwtransfer"
    out=$(HOP_SSH_DIR="$profiles_dir/ssh" HOP_SCRIPTS_DIR="$profiles_dir/ssh/scripts" \
        HOP_CONFIG_FILE="$profiles_dir/config" HOP_STATE_DIR="$profiles_dir" \
        HOP_SFTP_BIN="$pw_sftp" HOP_EXPECT_BIN="$REAL_EXPECT" \
        HOP_SECURITY_BIN="$fake_security" HOP_SECRET_TOOL_BIN="$fake_security" \
        HOP_RECORD_SESSIONS=off "$HOP" sftp pwtransfer /var/log)
    check_contains "password sftp authenticates from keyring" "$out" "SFTP-OK"
    check_contains "password sftp passes destination" "$out" "pwuser@192.0.2.81:/var/log"
    case "$out" in
        *s3cret-transfer*) check_contains "password sftp never echoes password" "secret leaked" "absent" ;;
        *) echo "  ok  password sftp never echoes password" ;;
    esac

    legacy_sftp="$profiles_dir/legacy-sftp"
    cat > "$legacy_sftp" << 'EOF'
#!/bin/sh
stty -echo 2>/dev/null || true
printf 'Password: '
IFS= read -r pw
stty echo 2>/dev/null || true
if [ "$pw" != "s3cret" ]; then
    printf 'Permission denied\n'
    exit 1
fi
printf 'LEGACY-SFTP-OK %s\n' "$*"
exit 0
EOF
    chmod 700 "$legacy_sftp"
    out=$(HOP_SSH_DIR="$profiles_dir/ssh" HOP_SCRIPTS_DIR="$profiles_dir/ssh/scripts" \
        HOP_CONFIG_FILE="$profiles_dir/config" HOP_STATE_DIR="$profiles_dir" \
        HOP_SFTP_BIN="$legacy_sftp" HOP_EXPECT_BIN="$REAL_EXPECT" \
        HOP_RECORD_SESSIONS=off "$HOP" sftp legacy)
    check_contains "legacy password sftp authenticates" "$out" "LEGACY-SFTP-OK"
    check_contains "legacy password sftp targets parsed host" "$out" "old@192.0.2.70"
    case "$out" in
        *s3cret*) check_contains "legacy password sftp never echoes password" "secret leaked" "absent" ;;
        *) echo "  ok  legacy password sftp never echoes password" ;;
    esac
else
    echo "  skip  password sftp checks (expect missing)"
fi

out=$(run_profiles forward transferbox)
check_contains "forward lists empty state" "$out" "No port forwards configured for ssh-transferbox."

out=$(run_profiles forward transferbox --add-local 8080:127.0.0.1:80 \
    --add-remote 9090:127.0.0.1:90 --add-dynamic 1080)
check_contains "forward adds local rule" "$out" "8080:127.0.0.1:80"
check_contains "forward adds remote rule" "$out" "9090:127.0.0.1:90"
check_contains "forward adds dynamic rule" "$out" "1080"
out=$(run_profiles show transferbox)
check_contains "forward manager regenerates local forward" "$out" "Local fwd     8080:127.0.0.1:80"
check_contains "forward manager regenerates remote forward" "$out" "Remote fwd    9090:127.0.0.1:90"
check_contains "forward manager regenerates dynamic forward" "$out" "Dynamic fwd   1080"
check_contains "forward manager preserves identity" "$out" "key (/tmp/id_transfer)"
check_contains "forward manager preserves proxyjump" "$out" "ProxyJump     ops@bastion"

out=$(run_profiles forward transferbox --remove-local 1 --add-local 8081:127.0.0.1:81)
check_contains "forward removes local rule and adds another" "$out" "8081:127.0.0.1:81"
out=$(run_profiles show transferbox)
case "$out" in
    *"Local fwd     8080"*) check_contains "forward removal drops old rule" "old rule remains" "absent" ;;
    *) echo "  ok  forward removal drops old rule" ;;
esac
check_contains "forward removal keeps remote rule" "$out" "Remote fwd    9090:127.0.0.1:90"

out=$(run_profiles forward transferbox --clear --add-dynamic 1081)
check_contains "forward clear replaces rules" "$out" "1081"
out=$(run_profiles show transferbox)
case "$out" in
    *"Local fwd"* | *"Remote fwd"*) check_contains "forward clear removes other rules" "old rules remain" "absent" ;;
    *) echo "  ok  forward clear removes other rules" ;;
esac

rc=0
out=$(run_profiles forward transferbox --remove-local 1 2>&1) || rc=$?
check_status "forward rejects missing removal target" 1 "$rc"
check_contains "forward explains missing local rule" "$out" "0 local forward"
rc=0
out=$(run_profiles forward transferbox --add-local broken 2>&1) || rc=$?
check_status "forward rejects invalid rule" 1 "$rc"
check_contains "forward explains invalid rule" "$out" "forward: use [bind:]port:host:hostport"
rc=0
out=$(run_profiles forward transferbox --clear --remove-dynamic 1 2>&1) || rc=$?
check_status "forward rejects clear with remove" 1 "$rc"
check_contains "forward explains clear conflict" "$out" "--clear cannot be combined"
rc=0
out=$(run_profiles forward transferbox --list --add-dynamic 1082 2>&1) || rc=$?
check_status "forward rejects list with changes" 1 "$rc"
rc=0
out=$(run_profiles forward transferbox --add-local= 2>&1) || rc=$?
check_status "forward rejects empty equals value" 1 "$rc"
out=$(run_profiles forward transferbox --add-dynamic 1082 --remove-dynamic 1)
check_contains "forward removes dynamic position" "$out" "1082"
out=$(run_profiles forward transferbox)
check_contains "forward lists saved dynamic rule" "$out" "1082"

pw_expect="$profiles_dir/pw-expect"
cat > "$pw_expect" << 'EOF'
#!/bin/sh
exit 0
EOF
chmod 700 "$pw_expect"
run_pw_forward() {
    HOP_SSH_DIR="$profiles_dir/ssh" HOP_SCRIPTS_DIR="$profiles_dir/ssh/scripts" \
        HOP_CONFIG_FILE="$profiles_dir/config" HOP_STATE_DIR="$profiles_dir" \
        HOP_SSH_BIN="$profiles_dir/fake-ssh" HOP_EXPECT_BIN="$pw_expect" \
        HOP_SECURITY_BIN="$pw_expect" HOP_SECRET_TOOL_BIN="$pw_expect" \
        HOP_RECORD_SESSIONS=off "$HOP" forward "$@"
}
out=$(run_pw_forward pwtransfer)
check_contains "forward lists password profile" "$out" "No port forwards configured for ssh-pwtransfer."
out=$(run_pw_forward pwtransfer --add-local 5432:db.internal:5432)
check_contains "forward updates password profile" "$out" "5432:db.internal:5432"
pwtransfer_script=$(cat "$profiles_dir/ssh/scripts/ssh-pwtransfer")
check_contains "forward keeps password profile auth" "$pwtransfer_script" "# hop-auth: password"
check_contains "forward keeps password profile keyring reference" "$pwtransfer_script" "# Credential: service hop:pwtransfer"
check_contains "forward keeps password profile forward metadata" "$pwtransfer_script" "# hop-forward-local: 5432:db.internal:5432"

# ---------------------------------------------------------------------------
# Feature suite (operations, logs, bundles, thresholds, AI explain)
# ---------------------------------------------------------------------------
if bash "$REPO_DIR/tests/features_test.sh"; then
    echo "  ok  feature tests"
else
    echo "FAIL  feature tests"
    failures=$((failures + 1))
fi

if command -v python3 > /dev/null 2>&1; then
    if python3 "$REPO_DIR/tests/advanced_features_test.py"; then
        echo "  ok  advanced feature tests"
    else
        echo "FAIL  advanced feature tests"
        failures=$((failures + 1))
    fi
fi

# ---------------------------------------------------------------------------
# Session recording (PTY end-to-end)
# ---------------------------------------------------------------------------
if command -v python3 > /dev/null 2>&1 && command -v script > /dev/null 2>&1; then
    if python3 "$REPO_DIR/tests/record_pty_test.py"; then
        echo "  ok  session recording PTY tests"
    else
        echo "FAIL  session recording PTY tests"
        failures=$((failures + 1))
    fi
else
    echo "  skip  session recording PTY tests (python3 or script utility missing)"
fi

# ---------------------------------------------------------------------------
# Password profile PTY tests (host-key confirmation)
# ---------------------------------------------------------------------------
if command -v python3 > /dev/null 2>&1; then
    if python3 "$REPO_DIR/tests/profile_pty_test.py"; then
        echo "  ok  password profile PTY tests"
    else
        echo "FAIL  password profile PTY tests"
        failures=$((failures + 1))
    fi
else
    echo "  skip  password profile PTY tests (python3 missing)"
fi

# ---------------------------------------------------------------------------
# Grouped UI PTY tests (menus, tools, picker palette, logs search, monitor)
# ---------------------------------------------------------------------------
if command -v python3 > /dev/null 2>&1 && { command -v expect > /dev/null 2>&1 || [ -x /usr/bin/expect ]; }; then
    if python3 "$REPO_DIR/tests/ui_pty_test.py"; then
        echo "  ok  UI PTY tests"
    else
        echo "FAIL  UI PTY tests"
        failures=$((failures + 1))
    fi
else
    echo "  skip  UI PTY tests (python3 or expect missing)"
fi

if [ "$failures" -ne 0 ]; then
    echo "$failures check(s) failed"
    exit 1
fi
echo "all checks passed"
