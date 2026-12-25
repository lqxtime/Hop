#!/bin/bash
# hop - Status State and Collection
# Per-host state arrays, parallel probe collection, and error messages.

set -euo pipefail

if [[ -n "${HOP_STATUS_DATA_LOADED:-}" ]]; then
    return 0
fi
readonly HOP_STATUS_DATA_LOADED=1

# Per-host state, indexed like SCRIPT_NAMES. Parallel arrays keep this
# compatible with Bash 3.2 (no associative arrays).
STAT_STATUS=()
STAT_PENDING=()
STAT_RC=()
STAT_ERROR=()
STAT_TARGET=()
STAT_HOSTNAME=()
STAT_KERNEL=()
STAT_UPTIME=()
STAT_CORES=()
STAT_LOAD1=()
STAT_LOAD5=()
STAT_LOAD15=()
STAT_CPU=()
STAT_MEM_TOTAL_KB=()
STAT_MEM_USED_KB=()
STAT_MEM_AVAIL_KB=()
STAT_MEM_FREE_KB=()
STAT_MEM_BUFFERS_KB=()
STAT_MEM_CACHED_KB=()
STAT_MEM_PCT=()
STAT_MEM_PCT10=()
STAT_SWAP_TOTAL_KB=()
STAT_SWAP_FREE_KB=()
STAT_SWAP_PCT10=()
STAT_DISK_LINES=()
STAT_DISK_PCT=()
STAT_DISK_MOUNT=()
STAT_DISK_USED_KB=()
STAT_DISK_TOTAL_KB=()
STAT_DISK_COUNT=()
STAT_PROC_LINES=()
STAT_GPU_LINES=()
STAT_GPU_COUNT=()
STAT_GPU_UTIL=()
STAT_GPU_UTIL_IDX=()
STAT_GPU_MEM_PCT10=()
STAT_GPU_MEM_PCT=()
STAT_GPU_TEMP=()
STAT_NET_RX_RATE=()
STAT_NET_TX_RATE=()
STAT_DISKIO_R_RATE=()
STAT_DISKIO_W_RATE=()
STAT_COLLECT_TS=()
STAT_LAST_OK=()
STAT_WARN_PCT=()
STAT_CRIT_PCT=()
# Previous raw counters and timestamps for rate calculation across refreshes.
PREV_NET_RX=()
PREV_NET_TX=()
PREV_NET_TS=()
PREV_DIO_R=()
PREV_DIO_W=()
PREV_DIO_TS=()
# History series (space-separated samples) for sparklines.
HIST_CPU=()
HIST_MEM=()
HIST_DISK=()
HIST_GPU=()
HIST_NET_DOWN=()
HIST_NET_UP=()
HIST_IO_R=()
HIST_IO_W=()
status_create_work() {
    STATUS_WORK=$(mktemp -d "${TMPDIR:-/tmp}/hop-status.XXXXXX") || die "Failed to create status work directory"
    HOP_TEMP_DIRS+=("$STATUS_WORK")
}

status_error_message() {
    local rc=$1 name=$2 work=$3 detail=""
    case "$rc" in
        20) printf '%s' "Host key verification failed" ;;
        21) printf '%s' "Host key changed" ;;
        22) printf '%s' "Authentication failed" ;;
        23) printf '%s' "Connection timed out" ;;
        24) printf '%s' "Connection failed" ;;
        25)
            if [ -f "$work/$name.err" ]; then
                IFS= read -r detail < "$work/$name.err" || true
            fi
            printf '%s' "${detail:-Credential or expect unavailable}"
            ;;
        26)
            if [ -f "$work/$name.err" ]; then
                IFS= read -r detail < "$work/$name.err" || true
            fi
            printf '%s' "${detail:-Unsupported connection script}"
            ;;
        *) printf '%s' "SSH error (exit ${rc})" ;;
    esac
}

status_append_history() {
    local values=$1 sample=$2
    if [ -n "$values" ]; then
        printf '%s %s' "$values" "$sample"
    else
        printf '%s' "$sample"
    fi
}

# When $2 is an index, only that host is probed (used by one-shot filters).
# Clear one host slot, preserving STAT_LAST_OK so "last seen" survives
# failed refreshes. Also records the script target for placeholder rows.
status_reset_host_state() {
    local idx=$1 name=$2 work=$3
    load_script_metadata "${SCRIPTS_DIR}/ssh-${name}"
    STAT_WARN_PCT[$idx]=""
    STAT_CRIT_PCT[$idx]=""
    if grep -q '^# hop-profile: 1$' "${SCRIPTS_DIR}/ssh-${name}"; then
        profile_load_from_script "${SCRIPTS_DIR}/ssh-${name}"
        STAT_WARN_PCT[$idx]=$PROFILE_WARN_PCT
        STAT_CRIT_PCT[$idx]=$PROFILE_CRIT_PCT
    fi
    STAT_STATUS[$idx]="offline"
    STAT_PENDING[$idx]=0
    STAT_RC[$idx]=1
    STAT_ERROR[$idx]=""
    STAT_TARGET[$idx]="$SCRIPT_HOST"
    STAT_HOSTNAME[$idx]=""
    STAT_KERNEL[$idx]=""
    STAT_UPTIME[$idx]=""
    STAT_CORES[$idx]=""
    STAT_LOAD1[$idx]=""
    STAT_LOAD5[$idx]=""
    STAT_LOAD15[$idx]=""
    STAT_CPU[$idx]=""
    STAT_MEM_TOTAL_KB[$idx]=0
    STAT_MEM_USED_KB[$idx]=0
    STAT_MEM_AVAIL_KB[$idx]=0
    STAT_MEM_FREE_KB[$idx]=0
    STAT_MEM_BUFFERS_KB[$idx]=0
    STAT_MEM_CACHED_KB[$idx]=0
    STAT_MEM_PCT[$idx]=0
    STAT_MEM_PCT10[$idx]=0
    STAT_SWAP_TOTAL_KB[$idx]=0
    STAT_SWAP_FREE_KB[$idx]=0
    STAT_SWAP_PCT10[$idx]=0
    STAT_DISK_LINES[$idx]=""
    STAT_DISK_PCT[$idx]=0
    STAT_DISK_MOUNT[$idx]=""
    STAT_DISK_USED_KB[$idx]=0
    STAT_DISK_TOTAL_KB[$idx]=0
    STAT_DISK_COUNT[$idx]=0
    STAT_PROC_LINES[$idx]=""
    STAT_GPU_LINES[$idx]=""
    STAT_GPU_COUNT[$idx]=0
    STAT_GPU_UTIL[$idx]=""
    STAT_GPU_UTIL_IDX[$idx]=""
    STAT_GPU_MEM_PCT10[$idx]=0
    STAT_GPU_MEM_PCT[$idx]=0
    STAT_GPU_TEMP[$idx]=""
    STAT_NET_RX_RATE[$idx]=""
    STAT_NET_TX_RATE[$idx]=""
    STAT_DISKIO_R_RATE[$idx]=""
    STAT_DISKIO_W_RATE[$idx]=""
    STAT_COLLECT_TS[$idx]=0
    if [ -z "${STAT_LAST_OK[$idx]+present}" ]; then
        STAT_LAST_OK[$idx]=""
    fi
    rm -f -- "$work/$name.raw" "$work/$name.err" "$work/$name.rc" "$work/$name.done"
}

status_collect_all() {
    local work=$1
    local only_idx=${2:-}
    local timeout="${HOP_REMOTE_TIMEOUT}"
    local max_parallel="${HOP_STATUS_PARALLEL}"

    load_script_names
    local indices=()
    if [ -n "$only_idx" ]; then
        indices=("$only_idx")
    else
        indices=("${!SCRIPT_NAMES[@]}")
    fi
    local i name idx
    for i in "${indices[@]}"; do
        idx=$i
        name="${SCRIPT_NAMES[$i]}"
        status_reset_host_state "$idx" "$name" "$work"
    done

    local pids=()
    for i in "${indices[@]}"; do
        name="${SCRIPT_NAMES[$i]}"
        (
            rc=0
            remote_exec "$name" "$HOP_PROBE_COMMAND" "$timeout" > "$work/$name.raw" 2> "$work/$name.err" || rc=$?
            printf '%s\n' "$rc" > "$work/$name.rc"
        ) &
        pids+=("$!")
        if [ "${#pids[@]}" -ge "$max_parallel" ]; then
            wait "${pids[0]}" 2> /dev/null || true
            if [ "${#pids[@]}" -gt 1 ]; then
                pids=("${pids[@]:1}")
            else
                pids=()
            fi
        fi
    done
    local pid
    for pid in ${pids[@]+"${pids[@]}"}; do
        wait "$pid" 2> /dev/null || true
    done

    for i in "${indices[@]}"; do
        status_parse_host "$i" "${SCRIPT_NAMES[$i]}" "$work"
        status_record_result "$i"
    done
}
