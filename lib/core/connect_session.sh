#!/bin/bash
# hop - Interactive Connection Session
# Launches a connection script and records interactive sessions when
# record_sessions is on, preserving the script's exit status.

set -euo pipefail

if [[ -n "${HOP_CONNECT_SESSION_LOADED:-}" ]]; then
    return 0
fi
readonly HOP_CONNECT_SESSION_LOADED=1

connect_session() {
    local name=$1
    shift
    local script_file="${SCRIPTS_DIR}/ssh-${name}"

    if [[ ! -t 0 || ! -t 1 ]] || [ "${TERM:-}" = "dumb" ]; then
        "$script_file" "$@"
        return $?
    fi

    local recording=0
    if [ "${HOP_RECORD_SESSIONS:-on}" = "on" ]; then
        if ! record_session_begin "$name"; then
            log_error "Failed to start session recording: ${RECORD_ERROR}"
            return 1
        fi
        recording=1
    fi

    record_and_finish "$recording" "$script_file" "$@"
}

# Run an explicit command (used by saved-profile connections and quick
# connects) with optional session recording, passing its exit code through.
record_and_finish() {
    local recording=$1
    shift
    local rc=0
    if [ "$recording" -eq 1 ]; then
        record_session_run "$@" < /dev/tty > /dev/tty 2>&1 || rc=$?
    else
        "$@" || rc=$?
    fi
    if [ "$recording" -eq 1 ] && ! record_session_finish "$rc"; then
        log_error "Failed to finish session recording: ${RECORD_ERROR}"
    fi
    return "$rc"
}

# Connect without a saved profile: run command argv with its target recorded
# as name, user, host, and port.
connect_command_session() {
    local name=$1 user=$2 host=$3 port=$4
    shift 4

    if [[ ! -t 0 || ! -t 1 ]] || [ "${TERM:-}" = "dumb" ]; then
        "$@"
        return $?
    fi

    local recording=0
    if [ "${HOP_RECORD_SESSIONS:-on}" = "on" ]; then
        if ! record_session_begin_fields "$name" "$user" "$host" "$port"; then
            log_error "Failed to start session recording: ${RECORD_ERROR}"
            return 1
        fi
        recording=1
    fi

    record_and_finish "$recording" "$@"
}
