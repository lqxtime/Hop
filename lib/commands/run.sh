#!/bin/bash
# hop - run command
# Runs a non-interactive command on a saved server through its connection
# script. Never accepts an unknown host key and never prompts for a password.

set -euo pipefail

show_run_help() {
    cat << 'EOF'
Usage: hop run <index|name> [--timeout N] [--] <command...>

Run a command on a saved server and stream its output. The command is passed
to ssh as a single remote shell command. Authentication uses the profile's
existing key, agent, or keyring password; unknown host keys fail instead of
prompting. The remote exit status is returned unchanged.

Options:
      --timeout N  Seconds allowed for the connection (default: 30, 1-86400)
  -h, --help       Show this help

Examples:
  hop run web uptime
  hop run web -- ls -la /srv/app
  hop run gpu --timeout 120 -- nvidia-smi
EOF
}

run_command() {
    local timeout=30 target="" have_target=0 saw_separator=0
    local -a remote_args=()
    local arg

    while [ $# -gt 0 ]; do
        arg=$1
        if [ "$have_target" -eq 0 ]; then
            case "$arg" in
                -h | --help)
                    show_run_help
                    return 0
                    ;;
                --timeout)
                    [ $# -ge 2 ] || die "--timeout requires a value (run 'hop run --help')"
                    timeout=$2
                    shift
                    ;;
                --timeout=*)
                    timeout=${arg#--timeout=}
                    ;;
                --)
                    die "hop run requires a target before '--'"
                    ;;
                -*)
                    die "Unknown option before target: ${arg} (run 'hop run --help')"
                    ;;
                *)
                    target=$arg
                    have_target=1
                    ;;
            esac
        elif [ "$saw_separator" -eq 0 ] && [ "${#remote_args[@]}" -eq 0 ]; then
            case "$arg" in
                --)
                    saw_separator=1
                    ;;
                --timeout)
                    [ $# -ge 2 ] || die "--timeout requires a value (run 'hop run --help')"
                    timeout=$2
                    shift
                    ;;
                --timeout=*)
                    timeout=${arg#--timeout=}
                    ;;
                -h | --help)
                    show_run_help
                    return 0
                    ;;
                *)
                    remote_args+=("$arg")
                    ;;
            esac
        else
            remote_args+=("$arg")
        fi
        shift
    done

    if [ "$have_target" -eq 0 ]; then
        die "Usage: hop run <index|name> [--timeout N] -- <command...>"
    fi
    if [ "${#remote_args[@]}" -eq 0 ]; then
        die "hop run requires a remote command (run 'hop run --help')"
    fi
    if [[ ! "$timeout" =~ ^[0-9]+$ ]] || [ "${#timeout}" -gt 5 ] ||
        [ "$((10#$timeout))" -lt 1 ] || [ "$((10#$timeout))" -gt 86400 ]; then
        die "Invalid timeout: ${timeout} (expected 1-86400 seconds)"
    fi
    timeout=$((10#$timeout))

    resolve_script "$target"
    local name=$RESOLVED_NAME
    local script_file="${SCRIPTS_DIR}/ssh-${name}"
    if [ ! -f "$script_file" ]; then
        die "Script not found: ssh-${name}"
    fi

    local command="" part
    for part in "${remote_args[@]}"; do
        command="${command:+${command} }${part}"
    done

    local work rc=0
    work=$(mktemp -d "${TMPDIR:-/tmp}/hop-run.XXXXXX") || die "Failed to create run work directory"
    HOP_TEMP_DIRS+=("$work")

    remote_exec "$name" "$command" "$timeout" || rc=$?
    if [ "$rc" -ne 0 ]; then
        local message
        message=$(status_error_message "$rc" "$name" "$work")
        log_error "Remote command failed on ${name}: ${message}"
        return "$rc"
    fi
    return 0
}
