#!/bin/bash
# hop - AI Server Diagnosis
# Builds a read-only probe snapshot for one host, sends it to the configured
# AI provider only on explicit request, and renders the response in the
# monitor or through `hop ai diagnose`.

set -euo pipefail

AI_DIAG_INDEX=""
AI_DIAG_NAME=""
AI_DIAG_TARGET=""
AI_DIAG_STATE=""
AI_DIAG_TEXT=""
AI_DIAG_ERROR=""
AI_DIAG_LINES=()
AI_DIAG_MAX_SCROLL=0

# Print a concise, secret-free snapshot of one host for the diagnosis prompt.
ai_diagnose_context() {
    local idx=$1
    local name=${SCRIPT_NAMES[$idx]}
    local target=${STAT_TARGET[$idx]:-unknown}
    local status=${STAT_STATUS[$idx]:-offline}
    local level score issues
    level=$(status_host_level "$idx")
    score=$(status_host_score "$idx")
    issues=$(status_host_issues "$idx")

    printf 'Server name: %s\n' "$name"
    printf 'SSH target: %s\n' "$target"
    printf 'Probe status: %s\n' "$status"
    printf 'Health: %s (%s/100)\n' "$level" "$score"
    if [ -n "$issues" ]; then
        printf 'Issues: %s\n' "$issues"
    else
        printf 'Issues: none\n'
    fi

    if [ "$status" != "online" ]; then
        printf 'Failure reason: %s\n' "${STAT_ERROR[$idx]:-Connection failed}"
        if [ -n "${STAT_LAST_OK[$idx]:-}" ]; then
            printf 'Last successful probe: %s\n' "${STAT_LAST_OK[$idx]}"
        else
            printf 'Last successful probe: never\n'
        fi
        return 0
    fi

    printf 'Hostname: %s\n' "${STAT_HOSTNAME[$idx]:-unknown}"
    printf 'Kernel: %s\n' "${STAT_KERNEL[$idx]:-unknown}"
    printf 'Uptime: %s\n' "$(format_uptime "${STAT_UPTIME[$idx]:-}")"
    printf 'CPU: cores=%s usage=%s%% load=%s/%s/%s\n' \
        "${STAT_CORES[$idx]:-?}" "${STAT_CPU[$idx]:-?}" \
        "${STAT_LOAD1[$idx]:-?}" "${STAT_LOAD5[$idx]:-?}" "${STAT_LOAD15[$idx]:-?}"
    if [ "${STAT_MEM_TOTAL_KB[$idx]:-0}" -gt 0 ]; then
        printf 'Memory: used=%s total=%s percent=%s%% available=%s cache=%s\n' \
            "$(format_kb "${STAT_MEM_USED_KB[$idx]:-0}")" \
            "$(format_kb "${STAT_MEM_TOTAL_KB[$idx]:-0}")" \
            "${STAT_MEM_PCT[$idx]:-0}" \
            "$(format_kb "${STAT_MEM_AVAIL_KB[$idx]:-0}")" \
            "$(format_kb "${STAT_MEM_CACHED_KB[$idx]:-0}")"
    fi
    if [ "${STAT_SWAP_TOTAL_KB[$idx]:-0}" -gt 0 ]; then
        local swap_used=$((STAT_SWAP_TOTAL_KB[$idx] - STAT_SWAP_FREE_KB[$idx]))
        printf 'Swap: used=%s total=%s percent=%s\n' \
            "$(format_kb "$swap_used")" "$(format_kb "${STAT_SWAP_TOTAL_KB[$idx]}")" \
            "$(format_pct10 "${STAT_SWAP_PCT10[$idx]:-0}")"
    fi

    if [ -n "${STAT_DISK_LINES[$idx]:-}" ]; then
        local mount total used avail pct disk_shown=0
        printf 'Disks:\n'
        while read -r mount total used avail pct; do
            [ -n "$mount" ] || continue
            if [ "$disk_shown" -ge 6 ]; then
                break
            fi
            disk_shown=$((disk_shown + 1))
            printf '  %s used=%s total=%s percent=%s%%\n' \
                "$mount" "$(format_kb "$used")" "$(format_kb "$total")" "$pct"
        done <<< "${STAT_DISK_LINES[$idx]}"
    fi
    if [ -n "${STAT_DISKIO_R_RATE[$idx]:-}" ] || [ -n "${STAT_DISKIO_W_RATE[$idx]:-}" ]; then
        printf 'Disk I/O: read=%s write=%s\n' \
            "$(format_rate "${STAT_DISKIO_R_RATE[$idx]:-}")" \
            "$(format_rate "${STAT_DISKIO_W_RATE[$idx]:-}")"
    fi

    local gpu_count=${STAT_GPU_COUNT[$idx]:-0}
    if [ "$gpu_count" -gt 0 ] && [ -n "${STAT_GPU_LINES[$idx]:-}" ]; then
        local g_idx g_name g_util g_mused g_mtotal g_temp shown=0 pretty_name
        printf 'GPUs: count=%s\n' "$gpu_count"
        while read -r g_idx g_name g_util g_mused g_mtotal g_temp; do
            [ -n "$g_idx" ] || continue
            if [ "$shown" -ge 8 ]; then
                break
            fi
            shown=$((shown + 1))
            pretty_name=${g_name//_/ }
            printf '  GPU%s %s util=%s%% mem=%s/%sMB temp=%sC\n' \
                "$g_idx" "$pretty_name" "$g_util" "$g_mused" "$g_mtotal" "${g_temp:-?}"
        done <<< "${STAT_GPU_LINES[$idx]}"
        if [ "$gpu_count" -gt "$shown" ]; then
            printf '  (+%d more GPUs)\n' "$((gpu_count - shown))"
        fi
    else
        printf 'GPUs: none\n'
    fi

    if [ -n "${STAT_PROC_LINES[$idx]:-}" ]; then
        local cpu rss comm pretty_comm
        printf 'Top processes:\n'
        while read -r cpu rss comm; do
            [ -n "$cpu" ] || continue
            pretty_comm=${comm//_/ }
            printf '  %s cpu=%s%% rss=%s\n' "$pretty_comm" "$cpu" "$(format_kb "$rss")"
        done <<< "${STAT_PROC_LINES[$idx]}"
    fi
    if [ -n "${STAT_NET_RX_RATE[$idx]:-}" ] || [ -n "${STAT_NET_TX_RATE[$idx]:-}" ]; then
        printf 'Network: down=%s up=%s\n' \
            "$(format_rate "${STAT_NET_RX_RATE[$idx]:-}")" \
            "$(format_rate "${STAT_NET_TX_RATE[$idx]:-}")"
    fi
    return 0
}

# Wrap plain text into AI_DIAG_LINES at the requested visible width.
ai_diagnose_wrap_lines() {
    local text=$1 width=$2
    local raw_line line word current candidate remaining
    local -a words=()

    AI_DIAG_LINES=()
    if [ "$width" -lt 1 ]; then
        width=1
    fi
    while IFS= read -r raw_line || [ -n "$raw_line" ]; do
        raw_line=${raw_line%$'\r'}
        line="${raw_line#"${raw_line%%[![:space:]]*}"}"
        line="${line%"${line##*[![:space:]]}"}"
        if [ -z "$line" ]; then
            continue
        fi
        words=()
        read -r -a words <<< "$line"
        current=""
        for word in ${words[@]+"${words[@]}"}; do
            if [ -z "$current" ]; then
                candidate=$word
            else
                candidate="${current} ${word}"
            fi
            if [ "${#candidate}" -le "$width" ]; then
                current=$candidate
                continue
            fi
            if [ -n "$current" ]; then
                AI_DIAG_LINES+=("$current")
                current=""
            fi
            remaining=$word
            while [ "${#remaining}" -gt "$width" ]; do
                AI_DIAG_LINES+=("${remaining:0:$width}")
                remaining="${remaining:$width}"
            done
            current=$remaining
        done
        if [ -n "$current" ]; then
            AI_DIAG_LINES+=("$current")
        fi
    done <<< "$text"
}

ai_diagnose_build_lines() {
    local width=$1
    if [ "$AI_DIAG_STATE" = "error" ]; then
        ai_diagnose_wrap_lines "$AI_DIAG_ERROR" "$width"
    elif [ "$AI_DIAG_STATE" = "done" ]; then
        ai_diagnose_wrap_lines "$AI_DIAG_TEXT" "$width"
    else
        AI_DIAG_LINES=()
    fi
}

ai_diagnose_begin() {
    local idx=$1
    AI_DIAG_INDEX=$idx
    AI_DIAG_NAME=${SCRIPT_NAMES[$idx]}
    AI_DIAG_TARGET=${STAT_TARGET[$idx]:-unknown}
    AI_DIAG_STATE="loading"
    AI_DIAG_TEXT=""
    AI_DIAG_ERROR=""
    AI_DIAG_LINES=()
    AI_DIAG_MAX_SCROLL=0
}

# Request a diagnosis for the host prepared by ai_diagnose_begin. Returns 1
# with AI_DIAG_ERROR set on failure.
ai_diagnose_fetch() {
    local idx=$1
    local context output_file

    AI_DIAG_ERROR=""
    AI_DIAG_TEXT=""
    context=$(ai_diagnose_context "$idx")
    if [ -z "$context" ]; then
        AI_DIAG_ERROR="No monitoring data available"
        return 1
    fi
    output_file=$(mktemp "${TMPDIR:-/tmp}/hop-ai.XXXXXX") || {
        AI_DIAG_ERROR="Failed to create a temporary AI output file"
        return 1
    }
    if ! ai_call_helper diagnose "$context" "$output_file"; then
        AI_DIAG_ERROR=$AI_ERROR
        rm -f -- "$output_file"
        return 1
    fi
    if [ ! -s "$output_file" ]; then
        AI_DIAG_ERROR="AI helper did not write a diagnosis"
        rm -f -- "$output_file"
        return 1
    fi
    AI_DIAG_TEXT=$(cat -- "$output_file")
    rm -f -- "$output_file"
    if [ -z "$AI_DIAG_TEXT" ]; then
        AI_DIAG_ERROR="AI returned an empty diagnosis"
        return 1
    fi
    return 0
}

ai_diagnose_render() {
    local scroll=$1
    local term_width term_height budget content_width page lines_count max_scroll pos end footer meta
    term_width=$(visual_term_width)
    term_height=$(visual_term_height)
    budget=$((term_width - 1))
    if [ "$budget" -lt 1 ]; then
        budget=1
    fi
    content_width=$((term_width - 4))
    if [ "$content_width" -lt 1 ]; then
        content_width=1
    fi

    printf '\033[H'
    visual_screen_title "AI Diagnosis"
    meta=$(visual_fit_text "${AI_DIAG_NAME} · ${AI_DIAG_TARGET}" "$((budget - 2))")
    printf '%s  %s%s%s\n' "$HOP_CLEAR" "$GRAY" "$meta" "$NC"
    printf '%s%s\n' "$HOP_CLEAR" "$(visual_rule)"

    if [ "$AI_DIAG_STATE" = "loading" ]; then
        local loading_text note_text
        loading_text=$(visual_fit_text "Analyzing with AI..." "$content_width")
        note_text=$(visual_fit_text "Sending only this host's probe snapshot to the configured provider" "$content_width")
        printf '%s  %s%s%s\n' "$HOP_CLEAR" "$CYAN" "$loading_text" "$NC"
        printf '%s  %s%s%s\n' "$HOP_CLEAR" "$GRAY" "$note_text" "$NC"
        AI_DIAG_MAX_SCROLL=0
        printf '%s%s\n' "$HOP_CLEAR" "$(visual_rule)"
        footer="Request timeout 45s · Ctrl+C Quit"
        if [ "${#footer}" -gt "$budget" ]; then
            footer="45s timeout · Ctrl+C Quit"
        fi
        footer=$(visual_fit_text "$footer" "$budget")
        printf '%s%s%s%s\n' "$HOP_CLEAR" "$GRAY" "$footer" "$NC"
        printf '\033[J'
        return 0
    fi

    ai_diagnose_build_lines "$content_width"
    lines_count=${#AI_DIAG_LINES[@]}
    page=$((term_height - 6))
    if [ "$page" -lt 1 ]; then
        page=1
    fi
    max_scroll=$((lines_count - page))
    if [ "$max_scroll" -lt 0 ]; then
        max_scroll=0
    fi
    AI_DIAG_MAX_SCROLL=$max_scroll
    if [ "$scroll" -gt "$max_scroll" ]; then
        scroll=$max_scroll
    fi
    if [ "$scroll" -lt 0 ]; then
        scroll=0
    fi
    pos=$scroll
    end=$((scroll + page))
    while [ "$pos" -lt "$end" ] && [ "$pos" -lt "$lines_count" ]; do
        if [ "$AI_DIAG_STATE" = "error" ]; then
            printf '%s  %s%s%s\n' "$HOP_CLEAR" "$RED" "${AI_DIAG_LINES[$pos]}" "$NC"
        else
            printf '%s  %s\n' "$HOP_CLEAR" "${AI_DIAG_LINES[$pos]}"
        fi
        pos=$((pos + 1))
    done
    printf '%s%s\n' "$HOP_CLEAR" "$(visual_rule)"
    footer="↑↓ Scroll · R Re-run · Esc Back"
    if [ "${#footer}" -gt "$budget" ]; then
        footer="↑↓ · R Re-run · Esc Back"
    fi
    footer=$(visual_fit_text "$footer" "$budget")
    printf '%s%s%s%s\n' "$HOP_CLEAR" "$GRAY" "$footer" "$NC"
    printf '\033[J'
}

# CLI entry: probe one host, request a diagnosis, and print it.
ai_diagnose_command() {
    local input=$1
    local idx term_width budget content_width title line

    load_script_names
    if [ "${#SCRIPT_NAMES[@]}" -eq 0 ]; then
        log_error "No SSH scripts found (directory: ${SCRIPTS_DIR})"
        return 1
    fi
    resolve_script "$input"
    if ! idx=$(status_find_index "$RESOLVED_NAME"); then
        log_error "Script not found: ssh-${RESOLVED_NAME}"
        return 1
    fi
    status_create_work
    status_collect_all "$STATUS_WORK" "$idx"

    ai_diagnose_begin "$idx"
    if ! ai_diagnose_fetch "$idx"; then
        AI_DIAG_STATE="error"
        log_error "$AI_DIAG_ERROR"
        return 1
    fi
    AI_DIAG_STATE="done"

    term_width=$(visual_term_width)
    budget=$((term_width - 1))
    if [ "$budget" -lt 1 ]; then
        budget=1
    fi
    content_width=$((term_width - 4))
    if [ "$content_width" -lt 1 ]; then
        content_width=1
    fi
    ai_diagnose_build_lines "$content_width"

    title=$(visual_fit_text "${AI_DIAG_NAME} · ${AI_DIAG_TARGET}" "$((budget - 2))")
    printf '\n'
    visual_screen_title "AI Diagnosis"
    printf '  %s%s%s\n' "$GRAY" "$title" "$NC"
    printf '%s\n' "$(visual_rule)"
    for line in ${AI_DIAG_LINES[@]+"${AI_DIAG_LINES[@]}"}; do
        printf '  %s\n' "$line"
    done
    printf '\n'
    return 0
}
