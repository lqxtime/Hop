#!/bin/bash
# hop - background port-forward manager
# Starts, stops, inspects, and reads logs for long-running ssh -N tunnels built
# from a profile's saved LocalForward, RemoteForward, and DynamicForward rules.

set -euo pipefail

TUNNEL_STATE_DIR="${HOP_STATE_DIR}/tunnels"

show_tunnel_help() {
    cat << 'EOF'
Usage: hop tunnel list
       hop tunnel start <index|name>
       hop tunnel stop <index|name>
       hop tunnel restart <index|name>
       hop tunnel status <index|name>
       hop tunnel logs <index|name> [--lines N]

Manage long-running background SSH tunnels from a profile's saved port
forwards (configure them with hop forward). A tunnel runs ssh -N with strict
host-key checking and ExitOnForwardFailure=yes; password profiles read the
password from the system keyring through expect. Unknown host keys fail
instead of prompting. Runtime PIDs and logs live under
~/.config/hop/state/tunnels with mode 700/600.

Commands:
  list                      Show profiles with forwards and tunnel state
  start NAME                Start the configured forwards in the background
  stop NAME                 Stop a running tunnel and its child processes
  restart NAME              Stop then start
  status NAME               Show running state, PID, log path, and forward rules
  logs NAME [--lines N]     Print recent tunnel log lines (default: 40)

Options:
      --lines N   Number of log lines for logs (default: 40, 1-2000)
  -h, --help      Show this help

Examples:
  hop forward web --add-local 8080:127.0.0.1:80
  hop tunnel start web
  hop tunnel list
  hop tunnel logs web --lines 80
  hop tunnel stop web
EOF
}

tunnel_paths() {
    local name=$1
    TUNNEL_PID_FILE="${TUNNEL_STATE_DIR}/${name}.pid"
    TUNNEL_LOG_FILE="${TUNNEL_STATE_DIR}/${name}.log"
}

tunnel_ensure_state_dir() {
    mkdir -p -m 700 -- "$TUNNEL_STATE_DIR" || die "Failed to create tunnel state directory: ${TUNNEL_STATE_DIR}"
    chmod 700 "$TUNNEL_STATE_DIR" || die "Failed to secure tunnel state directory: ${TUNNEL_STATE_DIR}"
}

# Print the running PID for a tunnel, or return 1 when no live process exists.
# A stale pid file is removed and reported through TUNNEL_STALE.
tunnel_running_pid() {
    local name=$1 pid=""
    TUNNEL_STALE=0
    TUNNEL_RUNNING_PID=""
    tunnel_paths "$name"
    [ -f "$TUNNEL_PID_FILE" ] || return 1
    IFS= read -r pid < "$TUNNEL_PID_FILE" || true
    pid=${pid//[[:space:]]/}
    if [[ ! "$pid" =~ ^[0-9]+$ ]]; then
        TUNNEL_STALE=1
        rm -f -- "$TUNNEL_PID_FILE"
        return 1
    fi
    if ! kill -0 "$pid" 2> /dev/null; then
        TUNNEL_STALE=1
        rm -f -- "$TUNNEL_PID_FILE"
        return 1
    fi
    TUNNEL_RUNNING_PID=$pid
    return 0
}

tunnel_child_pids() {
    local parent=$1 child
    while IFS= read -r child; do
        [ -n "$child" ] || continue
        printf '%s\n' "$child"
        tunnel_child_pids "$child"
    done < <(ps -o pid= -P "$parent" 2> /dev/null | tr -d ' ')
}

tunnel_stop_one() {
    local name=$1 pid children child waited=0
    tunnel_paths "$name"
    if ! tunnel_running_pid "$name"; then
        if [ "$TUNNEL_STALE" -eq 1 ]; then
            log_info "Tunnel ${name} was not running (removed stale pid file)"
            return 0
        fi
        die "Tunnel is not running: ${name}"
    fi
    pid=$TUNNEL_RUNNING_PID
    children=$(tunnel_child_pids "$pid" 2> /dev/null || true)
    kill "$pid" 2> /dev/null || true
    while IFS= read -r child; do
        [ -n "$child" ] || continue
        kill "$child" 2> /dev/null || true
    done <<< "$children"
    while kill -0 "$pid" 2> /dev/null && [ "$waited" -lt 20 ]; do
        sleep 0.1
        waited=$((waited + 1))
    done
    if kill -0 "$pid" 2> /dev/null; then
        kill -9 "$pid" 2> /dev/null || true
        while IFS= read -r child; do
            [ -n "$child" ] || continue
            kill -9 "$child" 2> /dev/null || true
        done <<< "$children"
    fi
    rm -f -- "$TUNNEL_PID_FILE"
    log_success "Stopped tunnel: ${name} (pid ${pid})"
}

tunnel_profile_has_forwards() {
    local name=$1
    profile_load_from_script "${SCRIPTS_DIR}/ssh-${name}"
    if [ "${#PROFILE_FORWARD_LOCAL[@]}" -eq 0 ] && [ "${#PROFILE_FORWARD_REMOTE[@]}" -eq 0 ] &&
        [ "${#PROFILE_FORWARD_DYNAMIC[@]}" -eq 0 ]; then
        return 1
    fi
    return 0
}

tunnel_start_one() {
    local name=$1 pid log_file
    local password="" ps_line
    tunnel_paths "$name"
    if tunnel_running_pid "$name"; then
        die "Tunnel already running for ${name} (pid ${TUNNEL_RUNNING_PID})"
    fi
    profile_load_from_script "${SCRIPTS_DIR}/ssh-${name}"
    if [ "$PROFILE_STRUCTURED" -ne 1 ] && [ "$PROFILE_AUTH" = "password" ]; then
        : # legacy password script still validated below
    fi
    if ! profile_validate; then
        die "Invalid profile ${name}: ${PROFILE_ERROR}"
    fi
    if ! tunnel_profile_has_forwards "$name"; then
        die "No port forwards configured for ${name}; add one with 'hop forward ${name} --add-local ...'"
    fi
    tunnel_ensure_state_dir
    log_file=$TUNNEL_LOG_FILE
    : > "$log_file" || die "Failed to create tunnel log: ${log_file}"
    chmod 600 "$log_file" || die "Failed to secure tunnel log: ${log_file}"

    profile_build_argv
    if [ "$PROFILE_AUTH" = "password" ]; then
        if [ ! -x "$EXPECT_BIN" ]; then
            die "${EXPECT_BIN} not found: install expect first"
        fi
        if grep -q '^# Credential: service hop:' "${SCRIPTS_DIR}/ssh-${name}"; then
            if ! keyring_available; then
                die "$(keyring_missing_hint)"
            fi
            if ! password=$(keyring_lookup "$name" 2> /dev/null) || [ -z "$password" ]; then
                die "No stored credential for ssh-${name} (service ${KEYRING_SERVICE_PREFIX}${name})"
            fi
        else
            password=$(legacy_script_password "${SCRIPTS_DIR}/ssh-${name}")
            if [ -z "$password" ]; then
                die "No inline password found in legacy script ssh-${name}"
            fi
        fi
        (umask 077; nohup env HOP_TUNNEL_SSH_BIN="$SSH_BIN" HOP_REMOTE_PASSWORD="$password" \
            "$EXPECT_BIN" -f "$HOP_LIB_DIR/core/tunnel_exec.exp" \
            ${PROFILE_ARGV[@]+"${PROFILE_ARGV[@]}"} >> "$log_file" 2>&1 < /dev/null & echo $! > "$TUNNEL_PID_FILE")
    else
        local -a args=()
        args=(-N -o ExitOnForwardFailure=yes -o BatchMode=yes -o StrictHostKeyChecking=yes)
        if [ -z "$PROFILE_KEEPALIVE" ]; then
            args+=(-o ServerAliveInterval=30)
        fi
        args+=(${PROFILE_ARGV[@]+"${PROFILE_ARGV[@]}"})
        (umask 077; nohup "$SSH_BIN" "${args[@]}" >> "$log_file" 2>&1 < /dev/null & echo $! > "$TUNNEL_PID_FILE")
    fi
    chmod 600 "$TUNNEL_PID_FILE" 2> /dev/null || true
    sleep 0.4
    if ! tunnel_running_pid "$name"; then
        log_error "Tunnel failed to stay running for ${name}; last log lines:"
        tail -n 10 "$log_file" >&2 || true
        rm -f -- "$TUNNEL_PID_FILE"
        return 1
    fi
    printf 'Tunnel started: %s (pid %s)\n' "$name" "$TUNNEL_RUNNING_PID"
    printf '  Log: %s\n' "$log_file"
    tunnel_print_forwards "$name"
}

tunnel_print_forwards() {
    local name=$1 spec
    profile_load_from_script "${SCRIPTS_DIR}/ssh-${name}"
    for spec in ${PROFILE_FORWARD_LOCAL[@]+"${PROFILE_FORWARD_LOCAL[@]}"}; do
        printf '  Local    %s\n' "$spec"
    done
    for spec in ${PROFILE_FORWARD_REMOTE[@]+"${PROFILE_FORWARD_REMOTE[@]}"}; do
        printf '  Remote   %s\n' "$spec"
    done
    for spec in ${PROFILE_FORWARD_DYNAMIC[@]+"${PROFILE_FORWARD_DYNAMIC[@]}"}; do
        printf '  Dynamic  %s\n' "$spec"
    done
}

tunnel_print_status() {
    local name=$1 pid
    tunnel_paths "$name"
    if ! tunnel_profile_has_forwards "$name"; then
        die "No port forwards configured for ${name}"
    fi
    if tunnel_running_pid "$name"; then
        pid=$TUNNEL_RUNNING_PID
        printf 'Tunnel %s: running (pid %s)\n' "$name" "$pid"
    else
        if [ "$TUNNEL_STALE" -eq 1 ]; then
            printf 'Tunnel %s: stopped (removed stale pid file)\n' "$name"
        else
            printf 'Tunnel %s: stopped\n' "$name"
        fi
    fi
    printf '  Log: %s\n' "$TUNNEL_LOG_FILE"
    tunnel_print_forwards "$name"
}

tunnel_list_command() {
    local i name found=0
    load_script_names
    printf 'Tunnels:\n'
    for i in "${!SCRIPT_NAMES[@]}"; do
        name=${SCRIPT_NAMES[$i]}
        if ! tunnel_profile_has_forwards "$name"; then
            continue
        fi
        found=1
        if tunnel_running_pid "$name"; then
            printf '  %-20s running  pid %s\n' "$name" "$TUNNEL_RUNNING_PID"
        else
            printf '  %-20s stopped\n' "$name"
        fi
    done
    if [ "$found" -eq 0 ]; then
        printf '  No profiles have saved port forwards.\n'
    fi
}

tunnel_logs_command() {
    local name=$1 lines=$2
    tunnel_paths "$name"
    if [ ! -f "$TUNNEL_LOG_FILE" ]; then
        die "No tunnel log for ${name} (expected ${TUNNEL_LOG_FILE})"
    fi
    tail -n "$lines" "$TUNNEL_LOG_FILE"
}

tunnel_command() {
    local action=${1:-list}
    if [ "$action" = "-h" ] || [ "$action" = "--help" ]; then
        show_tunnel_help
        return 0
    fi
    shift || true
    case "$action" in
        list)
            if [ $# -ne 0 ]; then
                die "tunnel list takes no arguments"
            fi
            tunnel_list_command
            ;;
        start | stop | restart | status | logs)
            local target="" lines=40 arg
            while [ $# -gt 0 ]; do
                arg=$1
                case "$arg" in
                    --lines)
                        [ "$action" = "logs" ] || die "--lines is only valid for tunnel logs"
                        [ $# -ge 2 ] || die "--lines requires a value"
                        lines=$2
                        shift
                        ;;
                    --lines=*)
                        [ "$action" = "logs" ] || die "--lines is only valid for tunnel logs"
                        lines=${arg#--lines=}
                        ;;
                    --help)
                        show_tunnel_help
                        return 0
                        ;;
                    -*)
                        die "Unknown option for tunnel ${action}: ${arg}"
                        ;;
                    *)
                        if [ -n "$target" ]; then
                            die "Usage: hop tunnel ${action} <index|name>"
                        fi
                        target=$arg
                        ;;
                esac
                shift
            done
            if [ -z "$target" ]; then
                die "Usage: hop tunnel ${action} <index|name>"
            fi
            if [[ ! "$lines" =~ ^[0-9]+$ ]] || [ "$((10#$lines))" -lt 1 ] || [ "$((10#$lines))" -gt 2000 ]; then
                die "Invalid --lines: ${lines} (expected 1-2000)"
            fi
            lines=$((10#$lines))
            resolve_script "$target"
            local name=$RESOLVED_NAME
            case "$action" in
                start) tunnel_start_one "$name" ;;
                stop) tunnel_stop_one "$name" ;;
                restart)
                    if tunnel_running_pid "$name"; then
                        tunnel_stop_one "$name"
                    else
                        tunnel_paths "$name"
                        rm -f -- "$TUNNEL_PID_FILE"
                    fi
                    tunnel_start_one "$name"
                    ;;
                status) tunnel_print_status "$name" ;;
                logs) tunnel_logs_command "$name" "$lines" ;;
            esac
            ;;
        *)
            die "Unknown tunnel action: ${action} (use list, start, stop, restart, status, or logs)"
            ;;
    esac
}
