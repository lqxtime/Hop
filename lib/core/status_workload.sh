#!/bin/bash
# hop - Detail Workload Sections
# GPU grid, top processes and network rates for the detail dashboard.

set -euo pipefail

if [[ -n "${HOP_STATUS_WORKLOAD_LOADED:-}" ]]; then
    return 0
fi
readonly HOP_STATUS_WORKLOAD_LOADED=1

status_render_gpu_section() {
    local idx=$1 term_width=$2 wide=$3 content_width=$4
    local heading="${VISUAL_SQUARE} GPU"
    local count=${STAT_GPU_COUNT[$idx]:-0}
    local lines="${STAT_GPU_LINES[$idx]:-}"
    local budget=$((term_width - 1))
    if [ "$count" -le 0 ] || [ -z "$lines" ]; then
        if [ "$wide" -eq 1 ]; then
            status_detail_row "$heading" "" "no NVIDIA GPU"
        else
            status_detail_heading "$heading"
            status_detail_indented_row "Status" "no NVIDIA GPU"
        fi
        return 0
    fi
    local first_line model model_text
    IFS= read -r first_line <<< "$lines"
    model=$(printf '%s\n' "$first_line" | awk '{print $2}')
    model=${model//_/ }
    if [ -n "$model" ]; then
        model_text="${count}× ${model}"
    else
        model_text="${count}× GPU"
    fi
    if [ "$wide" -eq 1 ]; then
        status_detail_row "$heading" "" "$(visual_fit_text "$model_text" "$((budget - DETAIL_GUTTER))")"
    else
        status_detail_heading "$heading"
        status_detail_indented_row "Model" "$(visual_fit_text "$model_text" "$content_width")"
    fi

    local display_limit=8 cell_width entries_per_row indent gap
    if [ "$wide" -eq 0 ]; then
        display_limit=4
    fi
    if [ "$wide" -eq 1 ]; then
        cell_width=$(((budget - 4) / 2))
        entries_per_row=2
        indent=2
        gap=2
    else
        cell_width=$content_width
        entries_per_row=1
        indent=2
        gap=0
    fi
    if [ "$cell_width" -lt 1 ]; then
        cell_width=1
    fi

    local g_idx g_name g_util g_mused g_mtotal g_temp
    local shown=0 row_cells=0 row_plain=0
    local label pct pct_text pct_color mem_text temp_text bar_w bar fixed
    local cell_plain cell_colored plain_len pad comm
    while read -r g_idx g_name g_util g_mused g_mtotal g_temp; do
        [ -n "$g_idx" ] || continue
        case "$g_idx" in *[!0-9]*) continue ;; esac
        if [ "$shown" -ge "$display_limit" ]; then
            break
        fi
        shown=$((shown + 1))
        case "$g_util" in '' | *[!0-9]*) g_util=0 ;; esac
        case "$g_mused" in '' | *[!0-9]*) g_mused=0 ;; esac
        case "$g_mtotal" in '' | *[!0-9]*) g_mtotal=0 ;; esac
        pct=$(visual_clamp_pct "$g_util")
        pct_text=$(printf '%4s' "${pct}%")
        pct_color=$(visual_pct_color "$pct")
        label="GPU${g_idx}"
        mem_text="$((g_mused / 1024))/$((g_mtotal / 1024))G"
        temp_text=""
        case "$g_temp" in
            '' | *[!0-9]*) ;;
            *) temp_text="${g_temp}°C" ;;
        esac
        fixed=$(( ${#label} + 2 + 1 + ${#pct_text} + 2 + ${#mem_text} ))
        if [ -n "$temp_text" ]; then
            if [ $((fixed + 2 + ${#temp_text} + 4)) -gt "$cell_width" ]; then
                temp_text=""
            else
                fixed=$((fixed + 2 + ${#temp_text}))
            fi
        fi
        bar_w=8
        if [ $((fixed + bar_w)) -gt "$cell_width" ]; then
            bar_w=$((cell_width - fixed))
        fi
        if [ "$bar_w" -lt 2 ]; then
            cell_plain="${label}  ${pct_text}  ${mem_text}"
            if [ -n "$temp_text" ]; then
                cell_plain="${cell_plain}  ${temp_text}"
            fi
            cell_plain=$(visual_fit_text "$cell_plain" "$cell_width")
            cell_colored="$cell_plain"
            plain_len=${#cell_plain}
        else
            if [ "$bar_w" -gt 8 ]; then
                bar_w=8
            fi
            bar=$(visual_bar "$pct" "$bar_w" 0 "")
            cell_colored="${label}  ${bar} ${pct_color}${pct_text}${NC}  ${mem_text}"
            if [ -n "$temp_text" ]; then
                cell_colored="${cell_colored}  ${temp_text}"
            fi
            plain_len=$((fixed + bar_w))
        fi
        if [ "$entries_per_row" -eq 2 ]; then
            if [ "$row_cells" -eq 0 ]; then
                printf '%s%*s%s' "$HOP_CLEAR" "$indent" "" "$cell_colored"
                row_plain=$plain_len
                row_cells=1
            else
                pad=$((cell_width - row_plain + gap))
                while [ "$pad" -gt 0 ]; do
                    printf ' '
                    pad=$((pad - 1))
                done
                printf '%s\n' "$cell_colored"
                row_cells=0
            fi
        else
            printf '%s%*s%s\n' "$HOP_CLEAR" "$indent" "" "$cell_colored"
        fi
    done <<< "$lines"
    if [ "$row_cells" -eq 1 ]; then
        printf '\n'
    fi
    if [ "$shown" -lt "$count" ]; then
        printf '%s%*s%s+%d more GPUs%s\n' "$HOP_CLEAR" "$indent" "" "$GRAY" "$((count - shown))" "$NC"
    fi
}

status_render_processes_section() {
    local idx=$1 term_width=$2 wide=$3 content_width=$4
    local heading="* Processes"
    local lines="${STAT_PROC_LINES[$idx]:-}"
    local budget=$((term_width - 1))
    local full_content=$((budget - 2 - 3 - 1))
    if [ "$full_content" -lt 1 ]; then
        full_content=1
    fi
    if [ -z "$lines" ]; then
        if [ "$wide" -eq 1 ]; then
            status_detail_row "$heading" "Tasks" "no process data"
        else
            status_detail_heading "$heading"
            status_detail_indented_row "Tasks" "no process data"
        fi
        return 0
    fi
    status_detail_heading "$heading"
    local cpu rss comm rank=0 pct pct_color cpu_field rss_field rss_text bar_w=8 bar fixed avail content comm_disp
    if [ "$wide" -eq 0 ]; then
        bar_w=6
    fi
    while read -r cpu rss comm; do
        [ -n "$cpu" ] || continue
        rank=$((rank + 1))
        if [ "$rank" -gt 3 ]; then
            break
        fi
        case "$cpu" in '' | *[!0-9.]*) cpu=0 ;; esac
        case "$rss" in '' | *[!0-9]*) rss=0 ;; esac
        pct=$(visual_clamp_pct "${cpu%%.*}")
        pct_color=$(visual_pct_color "$pct")
        cpu_field=$(printf '%6s' "${cpu}%")
        rss_text=$(format_kb "$rss")
        rss_field=$(printf '%7s' "$rss_text")
        bar=$(visual_bar "$pct" "$bar_w" 0 "")
        fixed=$((bar_w + 1 + ${#cpu_field} + 2 + ${#rss_field}))
        if [ -n "$comm" ]; then
            fixed=$((fixed + 2))
        fi
        if [ "$fixed" -lt "$full_content" ]; then
            content="${bar} ${pct_color}${cpu_field}${NC}  ${rss_field}"
            if [ -n "$comm" ]; then
                avail=$((full_content - fixed))
                comm_disp=$(visual_fit_text "$comm" "$avail")
                content="${content}  ${comm_disp}"
            fi
        else
            content=$(visual_fit_text "${cpu}%  ${rss_text}  ${comm}" "$full_content")
        fi
        printf '%s  %-3s %s
' "$HOP_CLEAR" "#${rank}" "$content"
    done <<< "$lines"
    if [ "$rank" -eq 0 ]; then
        status_detail_indented_row "Tasks" "$(visual_fit_text "no process data" "$full_content")"
    fi
}

status_render_network_section() {
    local idx=$1 term_width=$2 wide=$3 content_width=$4
    local heading="${VISUAL_NET_ICON} Network"
    local down=${STAT_NET_RX_RATE[$idx]:-}
    local up=${STAT_NET_TX_RATE[$idx]:-}
    if [ -z "$down" ] && [ -z "$up" ]; then
        if [ "$wide" -eq 1 ]; then
            status_detail_row "$heading" "Rates" "sampling..."
        else
            status_detail_heading "$heading"
            status_detail_indented_row "Rates" "sampling..."
        fi
        return 0
    fi
    local down_num=${down:-0} up_num=${up:-0} max_rate down_pct=0 up_pct=0
    local down_text="-" up_text="-" bar_w pair_fixed rate_max plain
    max_rate=$down_num
    if [ "$up_num" -gt "$max_rate" ]; then
        max_rate=$up_num
    fi
    if [ "$max_rate" -gt 0 ]; then
        down_pct=$(((down_num * 100) / max_rate))
        up_pct=$(((up_num * 100) / max_rate))
    fi
    if [ -n "$down" ]; then
        down_text=$(format_rate "$down")
    fi
    if [ -n "$up" ]; then
        up_text=$(format_rate "$up")
    fi
    if [ "$wide" -eq 1 ]; then
        pair_fixed=$((5 + 1 + ${#down_text} + 3 + 5 + 1 + ${#up_text}))
        bar_w=8
        if [ $((pair_fixed + bar_w * 2)) -gt "$content_width" ]; then
            bar_w=$(((content_width - pair_fixed) / 2))
        fi
        if [ "$bar_w" -lt 1 ]; then
            plain="Down ${down_text}   Up ${up_text}"
            status_detail_row "$heading" "Rates" "$(visual_fit_text "$plain" "$content_width")"
        else
            local content
            content="${GRAY}Down${NC} $(visual_bar "$down_pct" "$bar_w" 0 "$GREEN") ${down_text}   ${GRAY}Up${NC}   $(visual_bar "$up_pct" "$bar_w" 0 "$BLUE") ${up_text}"
            status_detail_row "$heading" "Rates" "$content"
        fi
    else
        status_detail_heading "$heading"
        rate_max=${#down_text}
        if [ "${#up_text}" -gt "$rate_max" ]; then
            rate_max=${#up_text}
        fi
        bar_w=8
        if [ $((bar_w + 1 + rate_max)) -gt "$content_width" ]; then
            bar_w=$((content_width - rate_max - 1))
        fi
        if [ "$bar_w" -lt 1 ]; then
            status_detail_indented_row "Down" "$(visual_fit_text "$down_text" "$content_width")"
            status_detail_indented_row "Up" "$(visual_fit_text "$up_text" "$content_width")"
        else
            status_detail_indented_row "Down" "$(visual_bar "$down_pct" "$bar_w" 0 "$GREEN") ${down_text}"
            status_detail_indented_row "Up" "$(visual_bar "$up_pct" "$bar_w" 0 "$BLUE") ${up_text}"
        fi
    fi
}
