#!/bin/bash
# hop - Background Batch Diagnostics
# Non-blocking per-host read-only diagnostic workers for the monitor's
# batch inspection view. Workers share the monitor work directory.

set -euo pipefail

if [[ -n "${HOP_DIAG_ASYNC_LOADED:-}" ]]; then
    return 0
fi
readonly HOP_DIAG_ASYNC_LOADED=1

DIAG_WORK=""
DIAG_TARGETS=()
DIAG_QUEUE=()
DIAG_ACTIVE=()
DIAG_PIDS=()
DIAG_LIMIT=8
DIAG_TIMEOUT=8
DIAG_CHANGED=0
DIAG_TOTAL=0
DIAG_DONE_COUNT=0
DIAG_LAST_PID=""
DIAG_ERROR=""

_diag_spawn() {
    local idx=$1
    local name="${SCRIPT_NAMES[$idx]}"
    rm -f -- "$DIAG_WORK/$name.raw" "$DIAG_WORK/$name.err" "$DIAG_WORK/$name.rc" "$DIAG_WORK/$name.done"
    (
        rc=0
        remote_exec "$name" "$HOP_DIAG_COMMAND" "$DIAG_TIMEOUT" > "$DIAG_WORK/$name.raw" 2> "$DIAG_WORK/$name.err" || rc=$?
        printf '%s\n' "$rc" > "$DIAG_WORK/$name.rc"
        : > "$DIAG_WORK/$name.done"
    ) < /dev/null &
    DIAG_LAST_PID=$!
}

diag_pump() {
    local idx
    while [ "${#DIAG_QUEUE[@]}" -gt 0 ] && [ "${#DIAG_ACTIVE[@]}" -lt "$DIAG_LIMIT" ]; do
        idx=${DIAG_QUEUE[0]}
        if [ "${#DIAG_QUEUE[@]}" -gt 1 ]; then
            DIAG_QUEUE=("${DIAG_QUEUE[@]:1}")
        else
            DIAG_QUEUE=()
        fi
        _diag_spawn "$idx"
        DIAG_ACTIVE+=("$idx")
        DIAG_PIDS+=("$DIAG_LAST_PID")
    done
}

# Start diagnostic workers for the given script indices. Returns 1 with
# DIAG_ERROR set when no targets were supplied or the work directory fails.
diag_start() {
    local work=$1
    shift
    DIAG_ERROR=""
    if [ $# -eq 0 ]; then
        DIAG_ERROR="No hosts selected"
        return 1
    fi
    DIAG_WORK=$work
    if ! mkdir -p -- "$DIAG_WORK"; then
        DIAG_ERROR="Failed to create diagnostic work directory: ${DIAG_WORK}"
        return 1
    fi

    DIAG_TIMEOUT="${HOP_REMOTE_TIMEOUT}"
    DIAG_LIMIT="${HOP_STATUS_PARALLEL}"
    DIAG_TARGETS=()
    DIAG_QUEUE=()
    DIAG_ACTIVE=()
    DIAG_PIDS=()
    DIAG_CHANGED=0
    DIAG_TOTAL=0
    DIAG_DONE_COUNT=0

    local idx name
    for idx in "$@"; do
        name="${SCRIPT_NAMES[$idx]}"
        rm -f -- "$DIAG_WORK/$name.raw" "$DIAG_WORK/$name.err" "$DIAG_WORK/$name.rc" "$DIAG_WORK/$name.done"
        DIAG_TARGETS+=("$idx")
        DIAG_QUEUE+=("$idx")
    done
    DIAG_TOTAL=${#DIAG_TARGETS[@]}
    diag_pump
}

# Merge any finished workers. Sets DIAG_CHANGED to the number completed.
diag_poll() {
    DIAG_CHANGED=0
    if [ "${#DIAG_ACTIVE[@]}" -eq 0 ]; then
        diag_pump
        return 0
    fi

    local i idx name changed=0
    local -a new_active new_pids
    new_active=()
    new_pids=()
    for i in "${!DIAG_ACTIVE[@]}"; do
        idx=${DIAG_ACTIVE[$i]}
        name="${SCRIPT_NAMES[$idx]}"
        if [ -f "$DIAG_WORK/$name.done" ]; then
            wait "${DIAG_PIDS[$i]}" 2> /dev/null || true
            DIAG_DONE_COUNT=$((DIAG_DONE_COUNT + 1))
            changed=$((changed + 1))
        else
            new_active+=("$idx")
            new_pids+=("${DIAG_PIDS[$i]}")
        fi
    done
    DIAG_ACTIVE=(${new_active[@]+"${new_active[@]}"})
    DIAG_PIDS=(${new_pids[@]+"${new_pids[@]}"})
    if [ "$changed" -gt 0 ]; then
        diag_pump
    fi
    DIAG_CHANGED=$changed
}

diag_is_running() {
    [ "${#DIAG_ACTIVE[@]}" -gt 0 ] || [ "${#DIAG_QUEUE[@]}" -gt 0 ]
}

diag_cancel() {
    local pid
    for pid in ${DIAG_PIDS[@]+"${DIAG_PIDS[@]}"}; do
        pkill -P "$pid" 2> /dev/null || true
        kill "$pid" 2> /dev/null || true
    done
    DIAG_ACTIVE=()
    DIAG_PIDS=()
    DIAG_QUEUE=()
}
