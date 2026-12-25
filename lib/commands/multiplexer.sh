#!/bin/bash
# hop - tmux and screen commands
# Connect to a saved profile and attach or create a terminal multiplexer
# session on the remote host.

set -euo pipefail

show_tmux_help() {
    cat << 'EOF'
Usage: hop tmux <index|name> [--session NAME]

Connect to a saved profile and attach to a remote tmux session, creating it
when it does not exist (tmux new-session -A -s NAME). The session name is
validated and limited to letters, digits, underscore and dash.

Options:
  -s, --session NAME   Remote tmux session name (default: hop)
  -h, --help           Show this help

Examples:
  hop tmux web
  hop tmux gpu --session training
EOF
}

show_screen_help() {
    cat << 'EOF'
Usage: hop screen <index|name> [--session NAME]

Connect to a saved profile and attach to a remote GNU screen session,
creating it when needed and detaching other clients (screen -dR NAME). The
session name is validated and limited to letters, digits, underscore and dash.

Options:
  -s, --session NAME   Remote screen session name (default: hop)
  -h, --help           Show this help

Examples:
  hop screen web
  hop screen lab --session build
EOF
}

multiplexer_validate_session() {
    local session=$1
    if [ "${#session}" -gt 64 ] || [[ ! "$session" =~ ^[A-Za-z0-9][A-Za-z0-9_-]*$ ]]; then
        die "Invalid session name: ${session} (use letters, digits, underscore, dash; max 64 chars)"
    fi
}

multiplexer_run() {
    local kind=$1
    shift
    local session="hop" target="" arg
    while [ $# -gt 0 ]; do
        arg=$1
        case "$arg" in
            -h | --help)
                if [ "$kind" = "tmux" ]; then show_tmux_help; else show_screen_help; fi
                return 0
                ;;
            -s | --session)
                [ $# -ge 2 ] || die "--session requires a name (run 'hop ${kind} --help')"
                session=$2
                shift
                ;;
            --session=*) session=${arg#--session=} ;;
            --) shift; break ;;
            -*)
                die "Unknown option for ${kind}: ${arg} (run 'hop ${kind} --help')"
                ;;
            *)
                if [ -n "$target" ]; then
                    die "Usage: hop ${kind} <index|name> [--session NAME]"
                fi
                target=$arg
                ;;
        esac
        shift
    done
    while [ $# -gt 0 ]; do
        if [ -n "$target" ]; then
            die "Usage: hop ${kind} <index|name> [--session NAME]"
        fi
        target=$1
        shift
    done
    if [ -z "$target" ]; then
        die "Usage: hop ${kind} <index|name> [--session NAME]"
    fi
    multiplexer_validate_session "$session"

    resolve_script "$target"
    local name=$RESOLVED_NAME
    local script_file="${SCRIPTS_DIR}/ssh-${name}"
    if [ ! -f "$script_file" ]; then
        die "Script not found: ssh-${name}"
    fi

    if ! prefs_record_recent "$name"; then
        log_warning "Could not save recent connection: ${PREFS_ERROR}"
    fi

    local remote_command
    if [ "$kind" = "tmux" ]; then
        remote_command="tmux new-session -A -s ${session}"
    else
        remote_command="screen -dR ${session}"
    fi

    profile_load_from_script "$script_file"
    local rc=0
    if [ "$PROFILE_AUTH" = "password" ]; then
        if [ "$PROFILE_STRUCTURED" -ne 1 ]; then
            die "Legacy script ssh-${name} cannot run remote commands; migrate it with 'hop edit ${name}' first"
        fi
        # Password wrappers handle the host-key confirmation and remote args.
        connect_session "$name" "$remote_command" || rc=$?
        return "$rc"
    fi
    if ! profile_validate; then
        die "Invalid profile ssh-${name}: ${PROFILE_ERROR}"
    fi
    if [ ! -x "$SSH_BIN" ]; then
        die "ssh binary not found or not executable: ${SSH_BIN}"
    fi
    profile_build_argv
    connect_command_session "$name" "$PROFILE_USER" "$PROFILE_HOST" "$PROFILE_PORT" \
        "$SSH_BIN" ${PROFILE_ARGV[@]+"${PROFILE_ARGV[@]}"} "$remote_command" || rc=$?
    return "$rc"
}

tmux_command() {
    multiplexer_run tmux "$@"
}

screen_command() {
    multiplexer_run screen "$@"
}
