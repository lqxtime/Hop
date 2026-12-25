#!/bin/bash
# hop - Human-Readable Formatting
# Uptime, storage, percentage, and rate formatting helpers.

set -euo pipefail

if [[ -n "${HOP_FORMAT_LOADED:-}" ]]; then
    return 0
fi
readonly HOP_FORMAT_LOADED=1

# Human-readable uptime from integer seconds.
format_uptime() {
    local seconds=$1 days hours minutes
    case "$seconds" in
        '' | *[!0-9]*) printf '%s' "-"; return 0 ;;
    esac
    days=$((seconds / 86400))
    hours=$(((seconds % 86400) / 3600))
    minutes=$(((seconds % 3600) / 60))
    if [ "$days" -gt 0 ]; then
        printf '%dd %dh' "$days" "$hours"
    elif [ "$hours" -gt 0 ]; then
        printf '%dh %dm' "$hours" "$minutes"
    else
        printf '%dm' "$minutes"
    fi
}

# Human-readable storage size from KiB.
format_kb() {
    local kb=$1
    case "$kb" in
        '' | *[!0-9]*) printf '%s' "-"; return 0 ;;
    esac
    local tenths
    if [ "$kb" -ge 1073741824 ]; then
        tenths=$(((kb * 10 + 536870912) / 1073741824))
        printf '%d.%d TB' "$((tenths / 10))" "$((tenths % 10))"
    elif [ "$kb" -ge 1048576 ]; then
        tenths=$(((kb * 10 + 524288) / 1048576))
        printf '%d.%d GB' "$((tenths / 10))" "$((tenths % 10))"
    else
        printf '%d MB' "$(((kb + 512) / 1024))"
    fi
}

# Format tenths of a percent (e.g. 615 -> 61.5%).
format_pct10() {
    local value=$1
    case "$value" in
        '' | *[!0-9-]*) printf '%s' "-"; return 0 ;;
    esac
    printf '%d.%d%%' "$((value / 10))" "$(((value % 10 + 10) % 10))"
}

# Human-readable network or disk I/O rate from bytes per second.
format_rate() {
    local bytes=$1
    case "$bytes" in
        '' | *[!0-9-]*) printf '%s' "-"; return 0 ;;
    esac
    if [ "$bytes" -lt 0 ]; then
        bytes=0
    fi
    local tenths
    if [ "$bytes" -ge 1073741824 ]; then
        tenths=$(((bytes * 10 + 536870912) / 1073741824))
        printf '%d.%d GB/s' "$((tenths / 10))" "$((tenths % 10))"
    elif [ "$bytes" -ge 1048576 ]; then
        tenths=$(((bytes * 10 + 524288) / 1048576))
        printf '%d.%d MB/s' "$((tenths / 10))" "$((tenths % 10))"
    elif [ "$bytes" -ge 1024 ]; then
        tenths=$(((bytes * 10 + 512) / 1024))
        printf '%d.%d KB/s' "$((tenths / 10))" "$((tenths % 10))"
    else
        printf '%d B/s' "$bytes"
    fi
}
