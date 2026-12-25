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

out=$(EDITOR=/usr/bin/true "$HOP" edit demo)
check_contains "edit succeeds" "$out" "Edited"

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
check_contains "create explains invalid port" "$out" "Invalid port"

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
check_contains "help lists five-item menu" "$out" "(Link / Add / Monitor / Edit / Settings)"
check_contains "help lists monitor index" "$out" "monitor [--interval N] [name|index]"
check_contains "help lists settings show" "$out" "settings [show|set <key> <value>|reset]"

out=$("$HOP" --version)
check_contains "version reports platform" "$out" "Platform:"

# ---------------------------------------------------------------------------
# Settings
# ---------------------------------------------------------------------------
out=$("$HOP" settings)
check_contains "settings lists parallel probes" "$out" "Parallel probes"
check_contains "settings default parallel is 8" "$out" "8 hosts"
check_contains "settings shows config path" "$out" "$HOP_CONFIG_FILE"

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
check_contains "settings help explains interactive AI config" "$out" "Settings edits the monitoring fields plus AI"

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
check_contains "completion includes doctor" "$out" "status monitor doctor"

out=$("$HOP")
check_contains "bare hop without tty shows help" "$out" "Usage: hop <command> [options]"

if [ "$failures" -ne 0 ]; then
    echo "$failures check(s) failed"
    exit 1
fi
echo "all checks passed"
