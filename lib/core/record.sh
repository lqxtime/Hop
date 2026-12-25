#!/bin/bash
# hop - Session Recording
# Records every interactive hop connection with a connection log and a raw
# terminal transcript. Files are stored with mode 600 under HOP_RECORDS_DIR.

set -euo pipefail

if [[ -n "${HOP_RECORD_LOADED:-}" ]]; then
    return 0
fi
readonly HOP_RECORD_LOADED=1

RECORD_SESSION_DIR=""
RECORD_SESSION_LOG=""
RECORD_SESSION_TERMINAL=""
RECORD_STARTED_EPOCH=""
RECORD_ERROR=""

# Start a recording for an interactive connection to ssh-<name>. Sets the
# RECORD_SESSION_* paths; on failure RECORD_ERROR explains what went wrong.
record_session_begin() {
    local name=$1
    local script_file="${SCRIPTS_DIR}/ssh-${name}"
    load_script_target "$script_file"
    record_session_begin_fields "$name" "${SCRIPT_TARGET_USER:-}" "${SCRIPT_TARGET_HOST:-}" "${SCRIPT_TARGET_PORT:-}"
}

# Start a recording from explicit target fields. Used by profile connections
# and by quick connections that do not have a saved script.
record_session_begin_fields() {
    local name=$1 user=$2 host=$3 port=$4
    local base="$HOP_RECORDS_DIR"
    RECORD_ERROR=""
    RECORD_SESSION_DIR=""
    RECORD_SESSION_LOG=""
    RECORD_SESSION_TERMINAL=""
    RECORD_STARTED_EPOCH=""

    if [ -z "$RECORD_SCRIPT_BIN" ] || [ ! -x "$RECORD_SCRIPT_BIN" ]; then
        RECORD_ERROR="Terminal recorder utility not found: install script (util-linux) and retry"
        return 1
    fi
    if ! mkdir -p -- "$base"; then
        RECORD_ERROR="Failed to create recordings directory: ${base}"
        return 1
    fi
    if ! chmod 700 "$base"; then
        RECORD_ERROR="Failed to set permissions 700 on recordings directory: ${base}"
        return 1
    fi

    local stamp dir
    stamp=$(date -u +%Y%m%d-%H%M%S)
    if ! dir=$(mktemp -d "${base}/${stamp}-${name}.XXXXXX"); then
        RECORD_ERROR="Failed to create recording directory in ${base}"
        return 1
    fi
    if ! chmod 700 "$dir"; then
        rm -rf -- "$dir"
        RECORD_ERROR="Failed to set permissions 700 on recording directory: ${dir}"
        return 1
    fi

    local log="${dir}/connection.log"
    local terminal="${dir}/terminal.log"
    if ! : > "$log" || ! chmod 600 "$log" || ! : > "$terminal" || ! chmod 600 "$terminal"; then
        rm -rf -- "$dir"
        RECORD_ERROR="Failed to initialize recording files in ${dir}"
        return 1
    fi

    local target="unknown"
    if [ -n "$host" ]; then
        target=$host
        if [ -n "$user" ]; then
            target="${user}@${target}"
        fi
        if [ -n "$port" ]; then
            target="${target}:${port}"
        fi
    fi

    local id="${dir##*/}"
    local started_epoch started_at started_local
    started_epoch=$(date +%s)
    started_at=$(date -u +%Y-%m-%dT%H:%M:%SZ)
    started_local=$(date '+%Y-%m-%d %H:%M:%S')

    if ! {
        printf '# hop connection log\n'
        printf 'id=%s\n' "$id"
        printf 'name=%s\n' "$name"
        printf 'target=%s\n' "$target"
        printf 'user=%s\n' "$user"
        printf 'host=%s\n' "$host"
        printf 'port=%s\n' "$port"
        printf 'started_at=%s\n' "$started_at"
        printf 'started_local=%s\n' "$started_local"
        printf 'started_epoch=%s\n' "$started_epoch"
    } > "$log"; then
        rm -rf -- "$dir"
        RECORD_ERROR="Failed to write connection log: ${log}"
        return 1
    fi

    RECORD_SESSION_DIR=$dir
    RECORD_SESSION_LOG=$log
    RECORD_SESSION_TERMINAL=$terminal
    RECORD_STARTED_EPOCH=$started_epoch
    record_maybe_auto_prune
    return 0
}

# Prune recordings older than the configured log_retention_days setting.
# Retention 0 keeps logs forever. Cleanup failures are reported explicitly and
# never prevent the new connection from starting.
record_maybe_auto_prune() {
    local retention=0 max_mb=0 cutoff
    if ! retention=$(settings_get log_retention_days); then
        log_warning "Log retention cleanup skipped: ${SETTING_ERROR}"
    elif [ "$retention" -gt 0 ]; then
        cutoff=$(($(date +%s) - retention * 86400))
        if ! record_prune_older_than_epoch "$cutoff" 0; then
            log_warning "Log retention cleanup skipped: ${RECORD_ERROR}"
        fi
    fi
    if ! max_mb=$(settings_get log_max_mb); then
        log_warning "Log size cleanup skipped: ${SETTING_ERROR}"
        return 0
    fi
    if [ "$max_mb" -gt 0 ]; then
        if ! record_prune_over_size_mb "$max_mb" 0; then
            log_warning "Log size cleanup skipped: ${RECORD_ERROR}"
        fi
    fi
}

# Run a command (usually a connection script) through the platform terminal
# recorder so the session output is written to RECORD_SESSION_TERMINAL. Extra
# arguments are passed to the command unchanged; its exit code is preserved.
record_session_run() {
    if [ -z "$RECORD_SESSION_DIR" ] || [ -z "$RECORD_SESSION_TERMINAL" ]; then
        RECORD_ERROR="Recording session is not initialized"
        return 1
    fi
    case "$HOP_OS" in
        macos)
            (umask 077; "$RECORD_SCRIPT_BIN" -q -F "$RECORD_SESSION_TERMINAL" "$@")
            ;;
        linux)
            local quoted="" arg
            for arg in "$@"; do
                quoted="${quoted:+${quoted} }$(profile_shell_quote "$arg")"
            done
            (umask 077; "$RECORD_SCRIPT_BIN" -q -e -f -c "exec ${quoted}" "$RECORD_SESSION_TERMINAL")
            ;;
        *)
            RECORD_ERROR="Unsupported platform for terminal recording: ${HOP_OS}"
            return 1
            ;;
    esac
}

# Append the end event to the connection log and clear the active session.
record_session_finish() {
    local rc=$1
    if [ -z "$RECORD_SESSION_DIR" ] || [ -z "$RECORD_SESSION_LOG" ]; then
        RECORD_ERROR="Recording session is not active"
        return 1
    fi
    local ended_epoch ended_at ended_local duration
    ended_epoch=$(date +%s)
    ended_at=$(date -u +%Y-%m-%dT%H:%M:%SZ)
    ended_local=$(date '+%Y-%m-%d %H:%M:%S')
    duration=$((ended_epoch - RECORD_STARTED_EPOCH))

    if ! {
        printf 'ended_at=%s\n' "$ended_at"
        printf 'ended_local=%s\n' "$ended_local"
        printf 'ended_epoch=%s\n' "$ended_epoch"
        printf 'duration_seconds=%s\n' "$duration"
        printf 'exit_code=%s\n' "$rc"
    } >> "$RECORD_SESSION_LOG"; then
        RECORD_ERROR="Failed to write session end to ${RECORD_SESSION_LOG}"
        RECORD_SESSION_DIR=""
        RECORD_SESSION_LOG=""
        RECORD_SESSION_TERMINAL=""
        RECORD_STARTED_EPOCH=""
        return 1
    fi

    RECORD_SESSION_DIR=""
    RECORD_SESSION_LOG=""
    RECORD_SESSION_TERMINAL=""
    RECORD_STARTED_EPOCH=""
    return 0
}

