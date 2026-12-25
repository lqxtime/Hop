#!/bin/bash
# hop - Status Detail Rendering
# Responsive single-server dashboard: hero status line, meta line, hairline
# rule, then full-width metric sections.

set -euo pipefail

if [[ -n "${HOP_STATUS_DETAIL_LOADED:-}" ]]; then
    return 0
fi
readonly HOP_STATUS_DETAIL_LOADED=1

status_render_detail() {
    local idx=$1 time=${2:-} interval=${3:-}
    if [ -z "$time" ]; then
        time=$(date +%H:%M:%S)
    fi
    local term_width budget wide
    term_width=$(visual_term_width)
    budget=$((term_width - 1))
    if [ "$budget" -lt 1 ]; then
        budget=1
    fi
    wide=0
    if [ "$term_width" -ge 60 ]; then
        wide=1
    fi
    local content_width
    if [ "$wide" -eq 1 ]; then
        content_width=$((budget - DETAIL_GUTTER - DETAIL_LABEL_WIDTH - 1))
    else
        content_width=$((budget - 2 - DETAIL_LABEL_WIDTH - 1))
    fi
    if [ "$content_width" -lt 1 ]; then
        content_width=1
    fi

    local level score name target level_color icon
    name=${SCRIPT_NAMES[$idx]}
    target=${STAT_TARGET[$idx]:-unknown}

    if [ "${STAT_STATUS[$idx]:-offline}" = "pending" ]; then
        local pending_plain="Status  Health ${VISUAL_WAIT} pending  "
        local pending_colored="${BOLD}${CYAN}Status${NC}  ${GRAY}Health${NC} $(status_level_icon pending) ${CYAN}pending${NC}  "
        status_detail_print_status_line "$pending_plain" "$pending_colored" "connecting..." "$CYAN" "$time" "$interval"
        status_detail_print_meta "$target"
        printf '%s%s\n' "$HOP_CLEAR" "$(visual_rule)"
        if [ "$wide" -eq 1 ]; then
            status_detail_row "${VISUAL_WAIT} Collecting" "Status" "connecting..."
        else
            status_detail_heading "${VISUAL_WAIT} Collecting"
            status_detail_indented_row "Status" "connecting..."
        fi
        return 0
    fi

    if [ "$(status_host_level "$idx")" = "offline" ]; then
        local error_text=${STAT_ERROR[$idx]:-Connection failed}
        local offline_plain="Status  Health ${VISUAL_OFF} offline  "
        local offline_colored="${BOLD}${CYAN}Status${NC}  ${GRAY}Health${NC} $(status_level_icon offline) ${GRAY}offline${NC}  "
        status_detail_print_status_line "$offline_plain" "$offline_colored" "$error_text" "$RED" "$time" "$interval"
        status_detail_print_meta "$target"
        printf '%s%s\n' "$HOP_CLEAR" "$(visual_rule)"
        local last_text="never seen"
        if [ -n "${STAT_LAST_OK[$idx]:-}" ]; then
            last_text="last seen ${STAT_LAST_OK[$idx]}"
        fi
        local fix_text="hop edit ${name}"
        local fix_disp
        fix_disp=$(visual_fit_text "$fix_text" "$content_width")
        if [ "$wide" -eq 1 ]; then
            status_detail_row "${VISUAL_WARN} Offline" "Reason" "$(visual_fit_text "$error_text" "$content_width")"
            status_detail_row "" "Last" "$(visual_fit_text "$last_text" "$content_width")"
            status_detail_row "" "Fix" "${CYAN}${fix_disp}${NC}"
        else
            status_detail_heading "${VISUAL_WARN} Offline"
            status_detail_indented_row "Reason" "$(visual_fit_text "$error_text" "$content_width")"
            status_detail_indented_row "Last" "$(visual_fit_text "$last_text" "$content_width")"
            status_detail_indented_row "Fix" "${CYAN}${fix_disp}${NC}"
        fi
        return 0
    fi

    level=$(status_host_level "$idx")
    score=$(status_host_score "$idx")
    level_color=$(status_level_color "$level")
    icon=$(status_level_icon "$level")
    local icon_plain
    case "$level" in
        ok) icon_plain=$VISUAL_DOT ;;
        warning) icon_plain=$VISUAL_WARN ;;
        critical) icon_plain=$VISUAL_CRIT ;;
        *) icon_plain=$VISUAL_DOT ;;
    esac
    local issues focus_text focus_color
    issues=$(status_host_issues "$idx")
    if [ "$level" = "ok" ]; then
        focus_text="all clear"
        focus_color=$GREEN
    else
        focus_text=$issues
        focus_color=$level_color
    fi
    local base_plain="Status  Health ${icon_plain} ${score}/100  "
    local base_colored="${BOLD}${CYAN}Status${NC}  ${GRAY}Health${NC} ${icon} ${BOLD}${level_color}${score}/100${NC}  "
    status_detail_print_status_line "$base_plain" "$base_colored" "$focus_text" "$focus_color" "$time" "$interval"

    local -a meta_parts=()
    local hostname=${STAT_HOSTNAME[$idx]:-}
    if [ -n "$hostname" ]; then
        meta_parts+=("$hostname")
    fi
    if [ -n "$target" ] && { [ -z "$hostname" ] || [ "$target" != "$hostname" ]; }; then
        meta_parts+=("$target")
    fi
    if [ -n "${STAT_CORES[$idx]:-}" ]; then
        meta_parts+=("${STAT_CORES[$idx]} cores")
    fi
    if [ -n "${STAT_UPTIME[$idx]:-}" ]; then
        meta_parts+=("up $(format_uptime "${STAT_UPTIME[$idx]}")")
    fi
    if [ "${STAT_MEM_TOTAL_KB[$idx]:-0}" -gt 0 ]; then
        meta_parts+=("RAM $(format_kb "${STAT_MEM_TOTAL_KB[$idx]}")")
    fi
    if [ "${STAT_GPU_COUNT[$idx]:-0}" -gt 0 ]; then
        meta_parts+=("${STAT_GPU_COUNT[$idx]}× GPU")
    fi
    if [ -n "${STAT_KERNEL[$idx]:-}" ] && [ "$term_width" -ge 124 ]; then
        meta_parts+=("kernel ${STAT_KERNEL[$idx]}")
    fi
    status_detail_print_meta ${meta_parts[@]+"${meta_parts[@]}"}
    printf '%s%s\n' "$HOP_CLEAR" "$(visual_rule)"

    local gaps=0
    if [ "$wide" -eq 1 ]; then
        if [ ! -t 1 ]; then
            gaps=1
        else
            local term_height meta_lines header_lines cpu_lines mem_lines disk_lines
            local gpu_count shown_gpus gpu_lines proc_lines total_lines
            term_height=$(visual_term_height)
            meta_lines=${STATUS_DETAIL_META_LINES:-1}
            if [ "$meta_lines" -lt 1 ]; then
                meta_lines=1
            fi
            header_lines=$((2 + meta_lines))
            cpu_lines=1
            mem_lines=3
            if [ "${STAT_MEM_TOTAL_KB[$idx]:-0}" -le 0 ]; then
                mem_lines=1
            fi
            disk_lines=2
            if [ "${STAT_DISK_COUNT[$idx]:-0}" -le 0 ]; then
                disk_lines=1
            fi
            gpu_count=${STAT_GPU_COUNT[$idx]:-0}
            shown_gpus=$gpu_count
            if [ "$shown_gpus" -gt 8 ]; then
                shown_gpus=8
            fi
            gpu_lines=1
            if [ "$gpu_count" -gt 0 ] && [ -n "${STAT_GPU_LINES[$idx]:-}" ]; then
                gpu_lines=$((1 + (shown_gpus + 1) / 2))
                if [ "$gpu_count" -gt "$shown_gpus" ]; then
                    gpu_lines=$((gpu_lines + 1))
                fi
            fi
            proc_lines=1
            if [ -n "${STAT_PROC_LINES[$idx]:-}" ]; then
                proc_lines=4
            fi
            total_lines=$((header_lines + cpu_lines + mem_lines + disk_lines + 2 + gpu_lines + proc_lines + 1 + 2))
            if [ "$total_lines" -le $((term_height - 1)) ]; then
                gaps=1
            fi
        fi
    fi

    status_render_cpu_section "$idx" "$term_width" "$wide" "$content_width"
    status_render_mem_section "$idx" "$term_width" "$wide" "$content_width"
    status_render_disk_section "$idx" "$term_width" "$wide" "$content_width"
    if [ "$gaps" -eq 1 ]; then
        printf '%s%s\n' "$HOP_CLEAR" "$(visual_dashed_rule "$((term_width - 2))")"
    fi
    status_render_gpu_section "$idx" "$term_width" "$wide" "$content_width"
    if [ "$gaps" -eq 1 ]; then
        printf '%s%s\n' "$HOP_CLEAR" "$(visual_dashed_rule "$((term_width - 2))")"
    fi
    status_render_processes_section "$idx" "$term_width" "$wide" "$content_width"
    status_render_network_section "$idx" "$term_width" "$wide" "$content_width"
}

status_print_footer() {
    local text=$1 term_width budget display
    term_width=$(visual_term_width)
    budget=$((term_width - 1))
    if [ "$budget" -lt 1 ]; then
        budget=1
    fi
    display=$(visual_fit_text "$text" "$budget")
    printf '%s\n' "$HOP_CLEAR"
    printf '%s%s%s%s\n' "$HOP_CLEAR" "$GRAY" "$display" "$NC"
}
