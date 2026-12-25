#!/bin/bash
# hop - Status Health Scoring
# Derives health scores, levels, and issue labels from parsed metrics.

set -euo pipefail

if [[ -n "${HOP_STATUS_HEALTH_LOADED:-}" ]]; then
    return 0
fi
readonly HOP_STATUS_HEALTH_LOADED=1

status_cpu_int() {
    local cpu=$(status_cpu_value "$1")
    case "$cpu" in
        '' | *[!0-9.]*) printf '' ;;
        *) printf '%s' "$(( ${cpu%%.*} ))" ;;
    esac
}

status_cpu_value() {
    local cpu=$1
    if [[ "$cpu" =~ ^[0-9]+(\.[0-9]+)?$ ]]; then
        printf '%s' "$cpu"
    fi
}

status_pct_penalty() {
    local pct=$1
    case "$pct" in '' | *[!0-9-]*) printf '0'; return 0 ;; esac
    if [ "$pct" -ge "$HOP_CRIT_PCT" ]; then
        printf '25'
    elif [ "$pct" -ge "$HOP_WARN_PCT" ]; then
        printf '10'
    else
        printf '0'
    fi
}

status_host_score() {
    local idx=$1
    if [ "${STAT_STATUS[$idx]:-offline}" != "online" ]; then
        printf '0'
        return 0
    fi
    local score=100 pct
    pct=$(status_cpu_int "${STAT_CPU[$idx]:-}")
    if [ -n "$pct" ]; then
        score=$((score - $(status_pct_penalty "$pct")))
    fi
    score=$((score - $(status_pct_penalty "${STAT_MEM_PCT[$idx]:-0}")))
    score=$((score - $(status_pct_penalty "${STAT_DISK_PCT[$idx]:-0}")))
    if [ "${STAT_GPU_COUNT[$idx]:-0}" -gt 0 ]; then
        if [ -n "${STAT_GPU_UTIL[$idx]:-}" ]; then
            score=$((score - $(status_pct_penalty "${STAT_GPU_UTIL[$idx]}")))
        fi
        score=$((score - $(status_pct_penalty "${STAT_GPU_MEM_PCT[$idx]:-0}")))
    fi
    if [ "$score" -lt 0 ]; then
        score=0
    fi
    printf '%s\n' "$score"
}

status_host_level() {
    local idx=$1
    if [ "${STAT_STATUS[$idx]:-offline}" != "online" ]; then
        printf 'offline'
        return 0
    fi
    local critical=0 warning=0 pct
    pct=$(status_cpu_int "${STAT_CPU[$idx]:-}")
    if [ -n "$pct" ]; then
        if [ "$pct" -ge "$HOP_CRIT_PCT" ]; then critical=1
        elif [ "$pct" -ge "$HOP_WARN_PCT" ]; then warning=1
        fi
    fi
    pct=${STAT_MEM_PCT[$idx]:-0}
    if [ "$pct" -ge "$HOP_CRIT_PCT" ]; then critical=1
    elif [ "$pct" -ge "$HOP_WARN_PCT" ]; then warning=1
    fi
    pct=${STAT_DISK_PCT[$idx]:-0}
    if [ "$pct" -ge "$HOP_CRIT_PCT" ]; then critical=1
    elif [ "$pct" -ge "$HOP_WARN_PCT" ]; then warning=1
    fi
    if [ "${STAT_GPU_COUNT[$idx]:-0}" -gt 0 ]; then
        pct=${STAT_GPU_UTIL[$idx]:-0}
        if [ -n "$pct" ]; then
            if [ "$pct" -ge "$HOP_CRIT_PCT" ]; then critical=1
            elif [ "$pct" -ge "$HOP_WARN_PCT" ]; then warning=1
            fi
        fi
        pct=${STAT_GPU_MEM_PCT[$idx]:-0}
        if [ "$pct" -ge "$HOP_CRIT_PCT" ]; then critical=1
        elif [ "$pct" -ge "$HOP_WARN_PCT" ]; then warning=1
        fi
    fi
    if [ "$critical" -eq 1 ]; then
        printf 'critical'
    elif [ "$warning" -eq 1 ]; then
        printf 'warning'
    else
        printf 'ok'
    fi
}

# Value-bearing issue labels for the dashboard cards and focus line, for
# example "disk 88% · gpu 91%". Returns "clear" when every metric is healthy.
status_host_issues() {
    local idx=$1 out="" pct
    if [ "${STAT_STATUS[$idx]:-offline}" != "online" ]; then
        printf 'offline'
        return 0
    fi
    pct=$(status_cpu_int "${STAT_CPU[$idx]:-}")
    if [ -n "$pct" ] && [ "$pct" -ge "$HOP_WARN_PCT" ]; then
        out="${out:+${out} · }cpu ${pct}%"
    fi
    if [ "${STAT_MEM_PCT[$idx]:-0}" -ge "$HOP_WARN_PCT" ]; then
        out="${out:+${out} · }mem ${STAT_MEM_PCT[$idx]}%"
    fi
    if [ "${STAT_DISK_PCT[$idx]:-0}" -ge "$HOP_WARN_PCT" ]; then
        out="${out:+${out} · }disk ${STAT_DISK_PCT[$idx]}%"
    fi
    if [ "${STAT_GPU_COUNT[$idx]:-0}" -gt 0 ]; then
        pct=${STAT_GPU_UTIL[$idx]:-0}
        if [ -n "$pct" ] && [ "$pct" -ge "$HOP_WARN_PCT" ]; then
            out="${out:+${out} · }gpu ${pct}%"
        elif [ "${STAT_GPU_MEM_PCT[$idx]:-0}" -ge "$HOP_WARN_PCT" ]; then
            out="${out:+${out} · }gpu mem ${STAT_GPU_MEM_PCT[$idx]}%"
        fi
    fi
    printf '%s' "${out:-clear}"
}
