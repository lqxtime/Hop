#!/bin/bash
# hop - status command
# CLI handling, JSON output, and one-shot dashboard entry point.

set -euo pipefail

status_find_index() {
    local input=$1 i
    for i in "${!SCRIPT_NAMES[@]}"; do
        if [ "${SCRIPT_NAMES[$i]}" = "$input" ]; then
            printf '%s\n' "$i"
            return 0
        fi
    done
    return 1
}

show_status_help() {
    cat << 'EOF'
Usage: hop status [--json] [--history] [name|index]

Show a visualized health overview for every connection script, or the detailed
dashboard for one server. Uses the existing ssh-* scripts to run a read-only
probe; passwords are read from the system keyring and never printed.

Every probe appends a lightweight sample to ~/.config/hop/monitor-history so
--history can show recent states and CPU/memory/disk/GPU values without
re-probing.

Options:
  --json           Print machine-readable JSON instead of the dashboard
  --history        Show recent persisted samples instead of probing now
  -h, --help       Show this help

Examples:
  hop status
  hop status A100
  hop status --history A100
  hop status --json
  hop monitor
EOF
}

status_json_escape() {
    printf '%s' "$1" | sed 's/\\/\\\\/g; s/"/\\"/g' | tr '\n' ' '
}

status_print_json() {
    local filter_idx=${1:-}
    local indices=()
    if [ -n "$filter_idx" ]; then
        indices=("$filter_idx")
    else
        indices=("${!SCRIPT_NAMES[@]}")
    fi
    local i name level score first=1
    printf '{"generated_at":"%s","hosts":[' "$(date -u +%Y-%m-%dT%H:%M:%SZ)"
    for i in "${indices[@]}"; do
        if [ "$first" -eq 0 ]; then
            printf ','
        fi
        first=0
        name=${SCRIPT_NAMES[$i]}
        level=$(status_host_level "$i")
        score=$(status_host_score "$i")
        local target=${STAT_TARGET[$i]:-}
        local error=${STAT_ERROR[$i]:-}
        local cpu=$(status_cpu_value "${STAT_CPU[$i]:-}")
        local mem_json="null" disk_json="null" total_json="null" used_json="null"
        if [ "${STAT_MEM_TOTAL_KB[$i]:-0}" -gt 0 ]; then
            mem_json=${STAT_MEM_PCT[$i]:-0}
            total_json=${STAT_MEM_TOTAL_KB[$i]:-0}
            used_json=${STAT_MEM_USED_KB[$i]:-0}
        fi
        if [ -n "${STAT_DISK_LINES[$i]:-}" ]; then
            disk_json=${STAT_DISK_PCT[$i]:-0}
        fi
        local gpu_json="null"
        if [ "${STAT_GPU_COUNT[$i]:-0}" -gt 0 ] && [ -n "${STAT_GPU_UTIL[$i]:-}" ]; then
            gpu_json="${STAT_GPU_UTIL[$i]}"
        fi
        printf '{"name":"%s","target":"%s","status":"%s","health":%d,"state":"%s","error":"%s",' \
            "$(status_json_escape "$name")" \
            "$(status_json_escape "$target")" \
            "${STAT_STATUS[$i]:-offline}" \
            "$score" "$level" "$(status_json_escape "$error")"
        if [ "${STAT_STATUS[$i]:-offline}" = "online" ]; then
            printf '"cpu_percent":%s,"cores":%s,"memory_total_kb":%s,"memory_used_kb":%s,"memory_percent":%s,"disk_percent":%s,"gpu_max_percent":%s,"gpu_count":%d}' \
                "${cpu:-null}" "${STAT_CORES[$i]:-null}" "$total_json" "$used_json" \
                "$mem_json" "$disk_json" "$gpu_json" "${STAT_GPU_COUNT[$i]:-0}"
        else
            printf '"cpu_percent":null,"cores":null,"memory_total_kb":null,"memory_used_kb":null,"memory_percent":null,"disk_percent":null,"gpu_max_percent":null,"gpu_count":0}'
        fi
    done
    printf ']}\n'
}

status_history_command() {
    local json=$1 filter=$2
    local target_idx="" names=() name i
    load_script_names
    if [ "${#SCRIPT_NAMES[@]}" -eq 0 ]; then
        die "No SSH scripts found (directory: ${SCRIPTS_DIR})"
    fi
    if [ -n "$filter" ]; then
        resolve_script "$filter"
        if ! target_idx=$(status_find_index "$RESOLVED_NAME"); then
            die "Script not found: ssh-${RESOLVED_NAME}"
        fi
        names=("${SCRIPT_NAMES[$target_idx]}")
    else
        names=("${SCRIPT_NAMES[@]}")
    fi
    if [ "$json" -eq 1 ]; then
        printf '{"generated_at":"%s","history":{' "$(date -u +%Y-%m-%dT%H:%M:%SZ)"
        local first=1
        for name in "${names[@]}"; do
            if [ "$first" -eq 0 ]; then printf ','; fi
            first=0
            printf '"%s":%s' "$(status_json_escape "$name")" "$(status_history_json_rows "$name" 20)"
        done
        printf '}}\n'
        return 0
    fi
    printf '\n'
    for name in "${names[@]}"; do
        visual_section_heading "$VISUAL_DOT" "History · ${name}"
        status_history_print "$name" 20
    done
    printf '\n'
}

status_script() {
    local json=0 history=0 filter=""
    while [ $# -gt 0 ]; do
        case "$1" in
            -h | --help)
                show_status_help
                return 0
                ;;
            --json)
                json=1
                shift
                ;;
            --history)
                history=1
                shift
                ;;
            -*)
                die "Unknown option for status: $1 (run 'hop status --help')"
                ;;
            *)
                if [ -n "$filter" ]; then
                    die "Usage: hop status [--json] [name|index]"
                fi
                filter=$1
                shift
                ;;
        esac
    done

    load_script_names
    if [ "${#SCRIPT_NAMES[@]}" -eq 0 ]; then
        die "No SSH scripts found (directory: ${SCRIPTS_DIR})"
    fi
    if [ "$history" -eq 1 ]; then
        status_history_command "$json" "$filter"
        return 0
    fi

    local target_idx=""
    if [ -n "$filter" ]; then
        resolve_script "$filter"
        if ! target_idx=$(status_find_index "$RESOLVED_NAME"); then
            die "Script not found: ssh-${RESOLVED_NAME}"
        fi
    fi

    status_create_work
    status_collect_all "$STATUS_WORK" "$target_idx"

    if [ "$json" -eq 1 ]; then
        status_print_json "$target_idx"
        return 0
    fi

    local now
    now=$(date +%H:%M:%S)
    if [ -n "$target_idx" ]; then
        status_render_detail "$target_idx" "$now"
        status_print_footer "Run 'hop monitor' for live updates · values refresh on each run"
    else
        status_print_header "$now"
        printf '%s%s\n' "$HOP_CLEAR" "$(visual_rule)"
        status_render_overview_rows 0
        status_print_footer "hop monitor for live view · hop status <name> for details"
    fi
}
