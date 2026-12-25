#!/bin/bash
# hop - test command
# Tests a saved connection with a short non-interactive remote command.

set -euo pipefail

show_test_help() {
    cat << 'EOF'
Usage: hop test <index|name> [--timeout N]

Test a saved connection by running a non-interactive `true` command over the
connection script. Host-key prompts are not accepted during the test; unknown
or changed host keys fail explicitly. On success prints the target; on failure
prints the classified reason (host key, authentication, timeout, network, or
missing credential).

Options:
      --timeout N  Seconds allowed for the test (default: 10, range 1-120)
  -h, --help       Show this help
EOF
}

test_connection() {
    if [[ "${1:-}" == "-h" || "${1:-}" == "--help" ]]; then
        show_test_help
        return 0
    fi

    local timeout=10 filter="" arg
    while [ $# -gt 0 ]; do
        arg=$1
        case "$arg" in
            -h | --help)
                show_test_help
                return 0
                ;;
            --timeout)
                [ $# -ge 2 ] || die "--timeout requires a value (run 'hop test --help')"
                timeout=$2
                shift
                ;;
            --timeout=*) timeout=${arg#--timeout=} ;;
            -*)
                die "Unknown option for test: ${arg} (run 'hop test --help')"
                ;;
            *)
                if [ -n "$filter" ]; then
                    die "Usage: hop test <index|name> [--timeout N]"
                fi
                filter=$arg
                ;;
        esac
        shift
    done

    if [ -z "$filter" ]; then
        die "Usage: hop test <index|name> [--timeout N]"
    fi
    if [[ ! "$timeout" =~ ^[0-9]+$ ]] || [ "${#timeout}" -gt 3 ] ||
        [ "$((10#$timeout))" -lt 1 ] || [ "$((10#$timeout))" -gt 120 ]; then
        die "Invalid timeout: ${timeout} (expected 1-120 seconds)"
    fi
    timeout=$((10#$timeout))

    resolve_script "$filter"
    local name=$RESOLVED_NAME
    local script_file="${SCRIPTS_DIR}/ssh-${name}"
    if [ ! -f "$script_file" ]; then
        die "Script not found: ssh-${name}"
    fi
    load_script_metadata "$script_file"
    local target="${SCRIPT_HOST:-${name}}"
    if [ -n "$SCRIPT_TARGET_USER" ]; then
        target="${SCRIPT_TARGET_USER}@${target}"
    fi

    local work rc=0
    work=$(mktemp -d "${TMPDIR:-/tmp}/hop-test.XXXXXX") || die "Failed to create test work directory"
    HOP_TEMP_DIRS+=("$work")

    remote_exec "$name" "true" "$timeout" > "$work/$name.out" 2> "$work/$name.err" || rc=$?
    if [ "$rc" -ne 0 ]; then
        local message
        message=$(status_error_message "$rc" "$name" "$work")
        log_error "Connection failed: ${name} (${target}): ${message}"
        return 1
    fi
    log_success "Connection OK: ${name} (${target})"
    return 0
}
