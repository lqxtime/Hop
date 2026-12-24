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
mkdir -p "$HOP_SCRIPTS_DIR" "$HOP_SSH_DIR/scripts_backup_20260101_000000"

# Keep tests hermetic: on Linux hide secret-tool so no real Secret Service
# (or missing D-Bus session) is touched by delete/create checks.
if [ "$(uname -s)" = "Linux" ]; then
    export HOP_SECRET_TOOL_BIN="$SANDBOX/missing-secret-tool"
fi

# A legacy-style script with an inline password, used to check masking.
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
check_contains "list shows demo script" "$out" "ssh-demo"

out=$("$HOP" show demo)
check_contains "show masks inline password" "$out" 'send "***"'
check_status "show hides real password" 1 "$([[ "$out" == *s3cret* ]] && echo 0 || echo 1)"

out=$("$HOP" show demo --reveal)
check_contains "show --reveal prints password" "$out" "s3cret"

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

out=$("$HOP" --version)
check_contains "version reports platform" "$out" "Platform:"

if [ "$(uname -s)" = "Linux" ]; then
    rc=0
    out=$("$HOP" create validname user 192.0.2.10 2>&1) || rc=$?
    check_status "create fails without secret-tool" 1 "$rc"
    check_contains "create explains missing secret-tool" "$out" "secret-tool not found"
fi

out=$("$HOP")
check_contains "bare hop without tty shows help" "$out" "Usage: hop <command> [options]"

if [ "$failures" -ne 0 ]; then
    echo "$failures check(s) failed"
    exit 1
fi
echo "all checks passed"
