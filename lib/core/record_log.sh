#!/bin/bash
# hop - Session Recording Log
# Parses connection.log files and loads recorded session metadata into the
# RECORD_* arrays shared by the recorder list and viewer.

set -euo pipefail

if [[ -n "${HOP_RECORD_LOG_LOADED:-}" ]]; then
    return 0
fi
readonly HOP_RECORD_LOG_LOADED=1

RECORD_ENTRY_ID=""
RECORD_ENTRY_NAME=""
RECORD_ENTRY_TARGET=""
RECORD_ENTRY_STARTED=""
RECORD_ENTRY_STARTED_AT=""
RECORD_ENTRY_STARTED_EPOCH=""
RECORD_ENTRY_ENDED=""
RECORD_ENTRY_ENDED_AT=""
RECORD_ENTRY_DURATION=""
RECORD_ENTRY_EXIT=""

RECORD_IDS=()
RECORD_NAMES=()
RECORD_TARGETS=()
RECORD_STARTED=()
RECORD_STARTED_EPOCHS=()
RECORD_DURATIONS=()
RECORD_EXITS=()
RECORD_NAME_WIDTH=0
RECORD_LIST_INDEXES=()
RECORD_PRUNE_COUNT=0
RECORD_PRUNE_MATCHED=0
RECORD_PRUNE_TOTAL_KB=0

# Format a whole number of seconds as a short duration label.
record_format_duration() {
    local seconds=$1
    if [ "$seconds" -lt 60 ]; then
        printf '%ss\n' "$seconds"
        return 0
    fi
    if [ "$seconds" -lt 3600 ]; then
        printf '%dm %02ds\n' "$((seconds / 60))" "$((seconds % 60))"
        return 0
    fi
    printf '%dh %02dm %02ds\n' "$((seconds / 3600))" "$(((seconds % 3600) / 60))" "$((seconds % 60))"
}

# Parse one recording directory into RECORD_ENTRY_* fields.
record_load_entry() {
    local dir=$1
    local log="${dir}/connection.log"
    local line

    RECORD_ENTRY_ID=${dir##*/}
    RECORD_ENTRY_NAME=""
    RECORD_ENTRY_TARGET=""
    RECORD_ENTRY_STARTED=""
    RECORD_ENTRY_STARTED_AT=""
    RECORD_ENTRY_STARTED_EPOCH=""
    RECORD_ENTRY_ENDED=""
    RECORD_ENTRY_ENDED_AT=""
    RECORD_ENTRY_DURATION=""
    RECORD_ENTRY_EXIT=""

    if [ ! -f "$log" ]; then
        RECORD_ERROR="Recording is missing connection.log: ${dir}"
        return 1
    fi
    if [ ! -r "$log" ]; then
        RECORD_ERROR="Cannot read connection log: ${log}"
        return 1
    fi

    while IFS= read -r line || [ -n "$line" ]; do
        line=${line%$'\r'}
        case "$line" in
            '' | '#'*) continue ;;
            name=*) RECORD_ENTRY_NAME=${line#name=} ;;
            target=*) RECORD_ENTRY_TARGET=${line#target=} ;;
            started_at=*) RECORD_ENTRY_STARTED_AT=${line#started_at=} ;;
            started_local=*) RECORD_ENTRY_STARTED=${line#started_local=} ;;
            started_epoch=*) RECORD_ENTRY_STARTED_EPOCH=${line#started_epoch=} ;;
            ended_at=*) RECORD_ENTRY_ENDED_AT=${line#ended_at=} ;;
            ended_local=*) RECORD_ENTRY_ENDED=${line#ended_local=} ;;
            duration_seconds=*) RECORD_ENTRY_DURATION=${line#duration_seconds=} ;;
            exit_code=*) RECORD_ENTRY_EXIT=${line#exit_code=} ;;
        esac
    done < "$log"

    if [ -z "$RECORD_ENTRY_NAME" ] || [ -z "$RECORD_ENTRY_TARGET" ] || [ -z "$RECORD_ENTRY_STARTED" ]; then
        RECORD_ERROR="Connection log is missing required fields: ${log}"
        return 1
    fi
    if ! [[ "$RECORD_ENTRY_STARTED_EPOCH" =~ ^[0-9]+$ ]]; then
        RECORD_ERROR="Connection log is missing started_epoch: ${log}"
        return 1
    fi
    if [ -n "$RECORD_ENTRY_EXIT" ]; then
        if [ -z "$RECORD_ENTRY_ENDED" ] || [ -z "$RECORD_ENTRY_DURATION" ]; then
            RECORD_ERROR="Connection log has incomplete end fields: ${log}"
            return 1
        fi
        if ! [[ "$RECORD_ENTRY_DURATION" =~ ^[0-9]+$ ]] || ! [[ "$RECORD_ENTRY_EXIT" =~ ^[0-9]+$ ]]; then
            RECORD_ERROR="Connection log has invalid duration or exit code: ${log}"
            return 1
        fi
    fi
    return 0
}

# Load all recordings newest first into the RECORD_* arrays.
load_record_entries() {
    RECORD_IDS=()
    RECORD_NAMES=()
    RECORD_TARGETS=()
    RECORD_STARTED=()
    RECORD_STARTED_EPOCHS=()
    RECORD_DURATIONS=()
    RECORD_EXITS=()
    RECORD_NAME_WIDTH=0
    RECORD_LIST_INDEXES=()
    RECORD_ERROR=""

    if [ ! -e "$HOP_RECORDS_DIR" ]; then
        return 0
    fi
    if [ ! -d "$HOP_RECORDS_DIR" ]; then
        RECORD_ERROR="Recordings path is not a directory: ${HOP_RECORDS_DIR}"
        return 1
    fi
    if [ ! -r "$HOP_RECORDS_DIR" ]; then
        RECORD_ERROR="Recordings directory is not readable: ${HOP_RECORDS_DIR}"
        return 1
    fi

    local -a dirs=()
    local path i
    for path in "$HOP_RECORDS_DIR"/*; do
        if [ -d "$path" ]; then
            dirs+=("$path")
        fi
    done

    for ((i = ${#dirs[@]} - 1; i >= 0; i--)); do
        path=${dirs[$i]}
        if ! record_load_entry "$path"; then
            return 1
        fi
        RECORD_IDS+=("$RECORD_ENTRY_ID")
        RECORD_NAMES+=("$RECORD_ENTRY_NAME")
        RECORD_TARGETS+=("$RECORD_ENTRY_TARGET")
        RECORD_STARTED+=("$RECORD_ENTRY_STARTED")
        RECORD_STARTED_EPOCHS+=("$RECORD_ENTRY_STARTED_EPOCH")
        RECORD_DURATIONS+=("$RECORD_ENTRY_DURATION")
        RECORD_EXITS+=("$RECORD_ENTRY_EXIT")
        if [ "${#RECORD_ENTRY_NAME}" -gt "$RECORD_NAME_WIDTH" ]; then
            RECORD_NAME_WIDTH=${#RECORD_ENTRY_NAME}
        fi
    done
    for i in "${!RECORD_IDS[@]}"; do
        RECORD_LIST_INDEXES+=("$i")
    done
    return 0
}

# Delete recordings whose started_epoch is older than cutoff_epoch. With
# dry_run=1 nothing is deleted and RECORD_PRUNE_MATCHED reports the candidates.
# Sets RECORD_PRUNE_COUNT and RECORD_PRUNE_MATCHED; on failure sets
# RECORD_ERROR and returns 1.
record_prune_older_than_epoch() {
    local cutoff_epoch=$1 dry_run=$2 i id epoch dir
    RECORD_PRUNE_COUNT=0
    RECORD_PRUNE_MATCHED=0
    RECORD_ERROR=""
    if ! load_record_entries; then
        return 1
    fi
    for i in "${!RECORD_IDS[@]}"; do
        epoch=${RECORD_STARTED_EPOCHS[$i]}
        if [ "$epoch" -ge "$cutoff_epoch" ]; then
            continue
        fi
        RECORD_PRUNE_MATCHED=$((RECORD_PRUNE_MATCHED + 1))
        if [ "$dry_run" -eq 1 ]; then
            continue
        fi
        id=${RECORD_IDS[$i]}
        dir="${HOP_RECORDS_DIR}/${id}"
        if ! rm -rf -- "$dir"; then
            RECORD_ERROR="Failed to delete log: ${dir}"
            return 1
        fi
        RECORD_PRUNE_COUNT=$((RECORD_PRUNE_COUNT + 1))
    done
    return 0
}

# Delete the oldest recordings until the storage directory fits within
# max_mb megabytes. The newest log is still deleted if it alone exceeds the
# cap, because the cap is an explicit storage boundary. With dry_run=1 nothing
# is deleted. Sets RECORD_PRUNE_MATCHED, RECORD_PRUNE_COUNT, and
# RECORD_PRUNE_TOTAL_KB; returns 1 with RECORD_ERROR on failure.
record_prune_over_size_mb() {
    local max_mb=$1 dry_run=$2
    local i id dir kb total=0 count max_kb
    local -a sizes=()
    RECORD_PRUNE_COUNT=0
    RECORD_PRUNE_MATCHED=0
    RECORD_PRUNE_TOTAL_KB=0
    RECORD_ERROR=""
    if ! load_record_entries; then
        return 1
    fi
    count=${#RECORD_IDS[@]}
    for i in "${!RECORD_IDS[@]}"; do
        dir="${HOP_RECORDS_DIR}/${RECORD_IDS[$i]}"
        if ! kb=$(du -sk "$dir" 2> /dev/null | awk '{ print $1 + 0 }'); then
            RECORD_ERROR="Failed to measure log size: ${dir}"
            return 1
        fi
        sizes[$i]=$kb
        total=$((total + kb))
    done
    RECORD_PRUNE_TOTAL_KB=$total
    max_kb=$((max_mb * 1024))
    if [ "$total" -le "$max_kb" ]; then
        return 0
    fi
    i=$((count - 1))
    while [ "$i" -ge 0 ] && [ "$total" -gt "$max_kb" ]; do
        id=${RECORD_IDS[$i]}
        RECORD_PRUNE_MATCHED=$((RECORD_PRUNE_MATCHED + 1))
        total=$((total - sizes[$i]))
        if [ "$dry_run" -eq 0 ]; then
            dir="${HOP_RECORDS_DIR}/${id}"
            if ! rm -rf -- "$dir"; then
                RECORD_ERROR="Failed to delete log: ${dir}"
                return 1
            fi
            RECORD_PRUNE_COUNT=$((RECORD_PRUNE_COUNT + 1))
        fi
        i=$((i - 1))
    done
    return 0
}
