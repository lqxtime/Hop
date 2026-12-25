#!/bin/bash
# hop - Background Status Collection
# Non-blocking per-host probe workers for the live monitor. The monitor polls
# finished workers and merges results into the main shell state.

set -euo pipefail

if [[ -n "${HOP_STATUS_ASYNC_LOADED:-}" ]]; then
    return 0
fi
readonly HOP_STATUS_ASYNC_LOADED=1

# Background collection state used by the live monitor. The monitor polls
# completed workers and merges each result into the main shell arrays.
STATUS_PENDING_COUNT=0
STATUS_QUEUE=()
STATUS_ACTIVE=()
STATUS_WORKER_PIDS=()
STATUS_ASYNC_CHANGED=0
STATUS_ASYNC_LIMIT=8
STATUS_ASYNC_TIMEOUT=8
STATUS_LAST_PID=""

status_spawn_probe() {
    local work=$1 idx=$2 timeout=$3
    local name="${SCRIPT_NAMES[$idx]}"
    rm -f -- "$work/$name.raw" "$work/$name.err" "$work/$name.rc" "$work/$name.done"
    (
        rc=0
        remote_exec "$name" "$HOP_PROBE_COMMAND" "$timeout" > "$work/$name.raw" 2> "$work/$name.err" || rc=$?
        printf '%s\n' "$rc" > "$work/$name.rc"
        : > "$work/$name.done"
    ) < /dev/null &
    STATUS_LAST_PID=$!
}

status_async_pump() {
    local work=$1 idx
    while [ "${#STATUS_QUEUE[@]}" -gt 0 ] && [ "${#STATUS_ACTIVE[@]}" -lt "$STATUS_ASYNC_LIMIT" ]; do
        idx=${STATUS_QUEUE[0]}
        if [ "${#STATUS_QUEUE[@]}" -gt 1 ]; then
            STATUS_QUEUE=("${STATUS_QUEUE[@]:1}")
        else
            STATUS_QUEUE=()
        fi
        status_spawn_probe "$work" "$idx" "$STATUS_ASYNC_TIMEOUT"
        STATUS_ACTIVE+=("$idx")
        STATUS_WORKER_PIDS+=("$STATUS_LAST_PID")
    done
}

# Start background probes for every host. placeholder=1 resets each host to a
# pending row for the monitor's first draw; placeholder=0 refreshes in place.
status_async_start() {
    local work=$1 only_idx=${2:-} placeholder=${3:-1}
    STATUS_ASYNC_TIMEOUT="${HOP_REMOTE_TIMEOUT}"
    STATUS_ASYNC_LIMIT="${HOP_STATUS_PARALLEL}"

    local indices=()
    if [ -n "$only_idx" ]; then
        indices=("$only_idx")
    else
        indices=("${!SCRIPT_NAMES[@]}")
    fi
    STATUS_QUEUE=()
    STATUS_ACTIVE=()
    STATUS_WORKER_PIDS=()
    STATUS_ASYNC_CHANGED=0
    local pending_count=$STATUS_PENDING_COUNT
    if [ "$placeholder" = "1" ]; then
        pending_count=0
    fi

    local i name
    for i in "${indices[@]}"; do
        name="${SCRIPT_NAMES[$i]}"
        if [ "$placeholder" = "1" ]; then
            status_reset_host_state "$i" "$name" "$work"
            STAT_STATUS[$i]="pending"
            STAT_PENDING[$i]=1
            pending_count=$((pending_count + 1))
        elif [ -z "${STAT_PENDING[$i]+present}" ]; then
            STAT_PENDING[$i]=0
        fi
        STATUS_QUEUE+=("$i")
    done
    STATUS_PENDING_COUNT=$pending_count
    status_async_pump "$work"
}

# Merge any finished workers. Sets STATUS_ASYNC_CHANGED to the number parsed.
status_async_poll() {
    local work=$1
    STATUS_ASYNC_CHANGED=0
    if [ "${#STATUS_ACTIVE[@]}" -eq 0 ]; then
        status_async_pump "$work"
        return 0
    fi
    local i idx name changed=0
    local new_active=() new_pids=()
    for i in "${!STATUS_ACTIVE[@]}"; do
        idx=${STATUS_ACTIVE[$i]}
        name="${SCRIPT_NAMES[$idx]}"
        if [ -f "$work/$name.done" ]; then
            status_parse_host "$idx" "$name" "$work"
            status_record_result "$idx"
            wait "${STATUS_WORKER_PIDS[$i]}" 2> /dev/null || true
            rm -f -- "$work/$name.raw" "$work/$name.err" "$work/$name.rc" "$work/$name.done"
            if [ "${STAT_PENDING[$idx]:-0}" = "1" ]; then
                STAT_PENDING[$idx]=0
                if [ "$STATUS_PENDING_COUNT" -gt 0 ]; then
                    STATUS_PENDING_COUNT=$((STATUS_PENDING_COUNT - 1))
                fi
            fi
            changed=$((changed + 1))
        else
            new_active+=("$idx")
            new_pids+=("${STATUS_WORKER_PIDS[$i]}")
        fi
    done
    STATUS_ACTIVE=(${new_active[@]+"${new_active[@]}"})
    STATUS_WORKER_PIDS=(${new_pids[@]+"${new_pids[@]}"})
    if [ "$changed" -gt 0 ]; then
        status_async_pump "$work"
    fi
    STATUS_ASYNC_CHANGED=$changed
}

status_async_is_running() {
    [ "${#STATUS_ACTIVE[@]}" -gt 0 ] || [ "${#STATUS_QUEUE[@]}" -gt 0 ]
}

status_async_cancel() {
    local pid
    for pid in ${STATUS_WORKER_PIDS[@]+"${STATUS_WORKER_PIDS[@]}"}; do
        pkill -P "$pid" 2> /dev/null || true
        kill "$pid" 2> /dev/null || true
    done
    STATUS_ACTIVE=()
    STATUS_WORKER_PIDS=()
    STATUS_QUEUE=()
}
