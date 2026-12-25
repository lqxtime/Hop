#!/bin/bash
# hop - Status History, Cache, and Alerts
# Persists one lightweight sample per probe under HOP_STATE_DIR so pickers and
# status history can show recent health without re-probing, and runs the
# explicitly configured alert hook when a host health level changes.

set -euo pipefail

if [[ -n "${HOP_STATUS_HISTORY_LOADED:-}" ]]; then
    return 0
fi
readonly HOP_STATUS_HISTORY_LOADED=1

STATUS_HISTORY_LIMIT=500
STATUS_CACHE_LEVEL=""
STATUS_CACHE_SCORE=""
STATUS_CACHE_TS=""
STATUS_CACHE_ERROR=""

status_history_dir() {
    printf '%s/monitor-history' "$HOP_STATE_DIR"
}

status_alert_state_dir() {
    printf '%s/status-alerts' "$HOP_STATE_DIR"
}

# Append one probe result for idx and update the alert hook state. Never
# aborts the caller; failures are logged as warnings.
status_record_result() {
    local idx=$1
    local name=${SCRIPT_NAMES[$idx]}
    local dir file ts level score cpu mem disk gpu err line tmp
    dir=$(status_history_dir)
    if ! mkdir -p -- "$dir" || ! chmod 700 "$dir" 2> /dev/null; then
        log_warning "Could not create monitor history directory: ${dir}"
        return 0
    fi
    file="${dir}/${name}.log"
    level=$(status_host_level "$idx")
    score=$(status_host_score "$idx")
    cpu=${STAT_CPU[$idx]:-}
    mem=${STAT_MEM_PCT[$idx]:-}
    disk=${STAT_DISK_PCT[$idx]:-}
    gpu=${STAT_GPU_UTIL[$idx]:-}
    err=${STAT_ERROR[$idx]:-}
    err=${err//$'\n'/ }
    err=${err//|/ }
    ts=$(date +%s)
    line="${ts}|${level}|${score}|${cpu}|${mem}|${disk}|${gpu}|${err}"
    if ! printf '%s\n' "$line" >> "$file"; then
        log_warning "Could not append monitor history: ${file}"
    else
        chmod 600 "$file" 2> /dev/null || true
        if [ "$(wc -l < "$file" 2> /dev/null || printf '0')" -gt "$STATUS_HISTORY_LIMIT" ]; then
            if tmp=$(mktemp "${dir}/.history.XXXXXX" 2> /dev/null); then
                tail -n "$STATUS_HISTORY_LIMIT" "$file" > "$tmp" 2> /dev/null || true
                chmod 600 "$tmp" 2> /dev/null || true
                mv -f -- "$tmp" "$file" 2> /dev/null || rm -f -- "$tmp"
            fi
        fi
    fi
    status_maybe_alert "$idx" "$level" "$score"
}

# Run the configured alert_command when the host level changes and is not ok.
status_maybe_alert() {
    local idx=$1 level=$2 score=$3
    local name=${SCRIPT_NAMES[$idx]}
    local command="" state_dir state_file previous message alert_log rc=0
    if ! command=$(settings_get alert_command); then
        log_warning "Alert hook skipped: ${SETTING_ERROR}"
        return 0
    fi
    if [ -z "$command" ]; then
        return 0
    fi
    state_dir=$(status_alert_state_dir)
    if ! mkdir -p -- "$state_dir" || ! chmod 700 "$state_dir" 2> /dev/null; then
        log_warning "Could not create alert state directory: ${state_dir}"
        return 0
    fi
    state_file="${state_dir}/${name}.level"
    previous=""
    if [ -f "$state_file" ]; then
        IFS= read -r previous < "$state_file" || previous=""
    fi
    if [ "$previous" = "$level" ]; then
        return 0
    fi
    if ! printf '%s\n' "$level" > "$state_file"; then
        log_warning "Could not save alert state: ${state_file}"
        return 0
    fi
    chmod 600 "$state_file" 2> /dev/null || true
    if [ "$level" = "ok" ]; then
        return 0
    fi
    if [ "${STAT_STATUS[$idx]:-offline}" = "online" ]; then
        message=$(status_host_issues "$idx")
    else
        message=${STAT_ERROR[$idx]:-Connection failed}
    fi
    alert_log="${HOP_STATE_DIR}/alerts.log"
    HOP_ALERT_HOST="$name" \
        HOP_ALERT_TARGET="${STAT_TARGET[$idx]:-}" \
        HOP_ALERT_LEVEL="$level" \
        HOP_ALERT_SCORE="$score" \
        HOP_ALERT_MESSAGE="$message" \
        HOP_ALERT_TIMESTAMP="$(date '+%Y-%m-%d %H:%M:%S')" \
        /bin/sh -c "$command" >> "$alert_log" 2>&1 || rc=$?
    if [ "$rc" -ne 0 ]; then
        printf '%s alert hook failed for %s (exit %s): %s\n' "$(date '+%Y-%m-%d %H:%M:%S')" "$name" "$rc" "$command" >> "$alert_log"
    fi
    chmod 600 "$alert_log" 2> /dev/null || true
    return 0
}

# Load the newest cached sample for a script name into STATUS_CACHE_*.
# Returns 1 when no cache exists.
status_cache_read() {
    local name=$1 dir file line
    STATUS_CACHE_LEVEL=""
    STATUS_CACHE_SCORE=""
    STATUS_CACHE_TS=""
    STATUS_CACHE_ERROR=""
    dir=$(status_history_dir)
    file="${dir}/${name}.log"
    [ -f "$file" ] || return 1
    line=$(tail -n 1 "$file" 2> /dev/null) || return 1
    [ -n "$line" ] || return 1
    local ts level score cpu mem disk gpu err
    IFS='|' read -r ts level score cpu mem disk gpu err <<< "$line"
    case "$level" in
        ok | warning | critical | offline) ;;
        *) return 1 ;;
    esac
    STATUS_CACHE_TS=$ts
    STATUS_CACHE_LEVEL=$level
    STATUS_CACHE_SCORE=$score
    STATUS_CACHE_ERROR=$err
    return 0
}

# Print recent history rows for a host name (oldest first) or all available.
status_history_print() {
    local name=$1 limit=${2:-20}
    local dir file line ts level score cpu mem disk gpu err count=0
    local -a lines=()
    dir=$(status_history_dir)
    file="${dir}/${name}.log"
    if [ ! -f "$file" ]; then
        printf '  No monitor history for %s (run hop status or hop monitor first)\n' "$name"
        return 0
    fi
    while IFS= read -r line; do
        [ -n "$line" ] || continue
        lines+=("$line")
    done < <(tail -n "$limit" "$file")
    printf '  %-19s %-8s %-6s %-5s %-5s %-5s %-5s %s\n' "Time" "State" "Score" "CPU" "MEM" "DISK" "GPU" "Detail"
    for line in ${lines[@]+"${lines[@]}"}; do
        IFS='|' read -r ts level score cpu mem disk gpu err <<< "$line"
        local when=""
        if [[ "$ts" =~ ^[0-9]+$ ]]; then
            if [ "$HOP_OS" = "macos" ]; then
                when=$(date -r "$ts" '+%Y-%m-%d %H:%M:%S' 2> /dev/null) || when=$ts
            else
                when=$(date -d "@${ts}" '+%Y-%m-%d %H:%M:%S' 2> /dev/null) || when=$ts
            fi
        fi
        [ -n "$cpu" ] && cpu="${cpu}%" || cpu="-"
        [ -n "$mem" ] && mem="${mem}%" || mem="-"
        [ -n "$disk" ] && disk="${disk}%" || disk="-"
        [ -n "$gpu" ] && gpu="${gpu}%" || gpu="-"
        [ -n "$score" ] || score="-"
        [ -n "$err" ] || err="-"
        printf '  %-19s %-8s %-6s %-5s %-5s %-5s %-5s %s\n' "$when" "$level" "$score" "$cpu" "$mem" "$disk" "$gpu" "$err"
        count=$((count + 1))
    done
    return 0
}

status_history_json_rows() {
    local name=$1 limit=${2:-20}
    local dir file line ts level score cpu mem disk gpu err first=1
    dir=$(status_history_dir)
    file="${dir}/${name}.log"
    printf '['
    if [ -f "$file" ]; then
        while IFS= read -r line; do
            [ -n "$line" ] || continue
            IFS='|' read -r ts level score cpu mem disk gpu err <<< "$line"
            if [ "$first" -eq 0 ]; then printf ','; fi
            first=0
            printf '{"timestamp":%s,"state":"%s","score":%s,"cpu_percent":%s,"memory_percent":%s,"disk_percent":%s,"gpu_max_percent":%s,"error":"%s"}' \
                "${ts:-null}" "$(status_json_escape "$level")" "${score:-null}" \
                "${cpu:-null}" "${mem:-null}" "${disk:-null}" "${gpu:-null}" \
                "$(status_json_escape "$err")"
        done < <(tail -n "$limit" "$file")
    fi
    printf ']'
}
