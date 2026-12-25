#!/bin/bash
# hop - Detail Metric Sections
# Full-width responsive sections for the single-server detail dashboard:
# heading/metric rows, two-column GPU grid, process list and network rates.

set -euo pipefail

if [[ -n "${HOP_STATUS_LANES_LOADED:-}" ]]; then
    return 0
fi
readonly HOP_STATUS_LANES_LOADED=1

DETAIL_GUTTER=12
DETAIL_LABEL_WIDTH=7

# Print one section row with the heading in the left gutter (wide layout).
status_detail_row() {
    local heading=$1 label=$2 content=$3
    printf '%s' "$HOP_CLEAR"
    if [ -n "$heading" ]; then
        printf '%s%s%s%s' "$BOLD" "$CYAN" "$heading" "$NC"
        local pad=$((DETAIL_GUTTER - ${#heading}))
        if [ "$pad" -lt 0 ]; then
            pad=0
        fi
        while [ "$pad" -gt 0 ]; do
            printf ' '
            pad=$((pad - 1))
        done
    else
        printf '%*s' "$DETAIL_GUTTER" ''
    fi
    if [ -n "$label" ]; then
        printf '%s%-*s%s ' "$GRAY" "$DETAIL_LABEL_WIDTH" "$label" "$NC"
    fi
    printf '%s\n' "$content"
}

status_detail_heading() {
    local heading=$1
    printf '%s%s%s%s%s\n' "$HOP_CLEAR" "$BOLD" "$CYAN" "$heading" "$NC"
}

# Print an indented label/content row used by narrow layouts and full-width
# GPU/process blocks.
status_detail_indented_row() {
    local label=$1 content=$2
    printf '%s  %s%-*s%s %s\n' "$HOP_CLEAR" "$GRAY" "$DETAIL_LABEL_WIDTH" "$label" "$NC" "$content"
}

status_render_cpu_section() {
    local idx=$1 term_width=$2 wide=$3 content_width=$4
    local heading="${VISUAL_DOT} CPU"
    local cpu cpu_text pct pct_color bar_w=8 bar load_text=""
    cpu=$(status_cpu_value "${STAT_CPU[$idx]:-}")
    if [ -n "${STAT_LOAD1[$idx]:-}" ]; then
        load_text="${STAT_LOAD1[$idx]} / ${STAT_LOAD5[$idx]:--} / ${STAT_LOAD15[$idx]:--}"
    fi
    if [ -z "$cpu" ]; then
        if [ "$wide" -eq 1 ]; then
            status_detail_row "$heading" "Total" "no data"
        else
            status_detail_heading "$heading"
            status_detail_indented_row "Total" "no data"
        fi
        return 0
    fi
    pct=$(visual_clamp_pct "${cpu%%.*}")
    pct_color=$(visual_pct_color "$pct")
    cpu_text="${cpu}%"
    bar=$(visual_bar "$pct" "$bar_w" 0 "")
    if [ "$wide" -eq 1 ]; then
        local content="${bar} ${pct_color}${cpu_text}${NC}"
        if [ -n "$load_text" ]; then
            local load_max=$((content_width - bar_w - 1 - ${#cpu_text} - 3 - 7))
            if [ "$load_max" -gt 0 ]; then
                content="${content}   ${GRAY}Load${NC}   $(visual_fit_text "$load_text" "$load_max")"
            fi
        fi
        status_detail_row "$heading" "Total" "$content"
    else
        status_detail_heading "$heading"
        status_detail_indented_row "Total" "${bar} ${pct_color}${cpu_text}${NC}"
        if [ -n "$load_text" ]; then
            status_detail_indented_row "Load" "$(visual_fit_text "$load_text" "$content_width")"
        fi
    fi
}

status_render_mem_section() {
    local idx=$1 term_width=$2 wide=$3 content_width=$4
    local heading="${VISUAL_SQUARE} Memory"
    local total=${STAT_MEM_TOTAL_KB[$idx]:-0}
    if [ "$total" -le 0 ]; then
        if [ "$wide" -eq 1 ]; then
            status_detail_row "$heading" "Total" "no data"
        else
            status_detail_heading "$heading"
            status_detail_indented_row "Total" "no data"
        fi
        return 0
    fi
    local pct free_pct pct_color bar_w=8 bar_used bar_free
    pct=$(visual_clamp_pct "${STAT_MEM_PCT[$idx]:-0}")
    free_pct=$((100 - pct))
    pct_color=$(visual_pct_color "$pct")
    bar_used=$(visual_bar "$pct" "$bar_w" 0 "")
    bar_free=$(visual_bar "$free_pct" "$bar_w" 1 "")
    local pct_field free_field
    pct_field=$(printf '%4s' "${pct}%")
    free_field=$(printf '%4s' "${free_pct}%")

    local total_plain total_full cache_kb cache_suffix swap_total swap_pct10 swap_pct swap_pct_text swap_used swap_color
    local bar_swap swap_line amounts avail
    total_plain="$(format_kb "$total") · avail $(format_kb "${STAT_MEM_AVAIL_KB[$idx]:-0}")"
    cache_kb=$((${STAT_MEM_CACHED_KB[$idx]:-0} + ${STAT_MEM_BUFFERS_KB[$idx]:-0}))
    cache_suffix=""
    if [ "$cache_kb" -gt 0 ]; then
        cache_suffix=" · cache $(format_kb "$cache_kb")"
    fi
    total_full="${total_plain}${cache_suffix}"
    if [ "${#total_full}" -gt "$content_width" ]; then
        total_full=$(visual_fit_text "$total_plain" "$content_width")
    fi

    swap_total=${STAT_SWAP_TOTAL_KB[$idx]:-0}
    swap_line="none"
    if [ "$swap_total" -gt 0 ]; then
        swap_pct10=${STAT_SWAP_PCT10[$idx]:-0}
        swap_pct=$(((swap_pct10 + 5) / 10))
        swap_pct=$(visual_clamp_pct "$swap_pct")
        swap_pct_text="$(format_pct10 "$swap_pct10")"
        swap_used=$((swap_total - ${STAT_SWAP_FREE_KB[$idx]:-0}))
        if [ "$swap_used" -lt 0 ]; then
            swap_used=0
        fi
        swap_color=$(visual_pct_color "$swap_pct")
        bar_swap=$(visual_bar "$swap_pct" "$bar_w" 0 "")
        swap_line="${bar_swap} ${swap_color}${swap_pct_text}${NC}"
        amounts="$(format_kb "$swap_used") / $(format_kb "$swap_total")"
        avail=$((content_width - bar_w - 1 - ${#swap_pct_text} - 1 - 3))
        if [ "$avail" -gt 0 ]; then
            swap_line="${swap_line} · $(visual_fit_text "$amounts" "$avail")"
        fi
    fi

    if [ "$wide" -eq 1 ]; then
        local used_free
        used_free="${bar_used} ${pct_color}${pct_field}${NC}   ${GRAY}Free${NC}   ${bar_free} ${pct_color}${free_field}${NC}"
        status_detail_row "$heading" "Used" "$used_free"
        status_detail_row "" "Total" "$total_full"
        status_detail_row "" "Swap" "$swap_line"
    else
        status_detail_heading "$heading"
        status_detail_indented_row "Used" "${bar_used} ${pct_color}${pct_field}${NC}"
        status_detail_indented_row "Free" "${bar_free} ${pct_color}${free_field}${NC}"
        if [ "${#total_full}" -le "$content_width" ]; then
            status_detail_indented_row "Total" "$total_full"
        else
            status_detail_indented_row "Total" "$(visual_fit_text "$total_plain" "$content_width")"
            if [ "$cache_kb" -gt 0 ]; then
                status_detail_indented_row "Cache" "$(format_kb "$cache_kb")"
            fi
        fi
        status_detail_indented_row "Swap" "$swap_line"
    fi
}

status_render_disk_section() {
    local idx=$1 term_width=$2 wide=$3 content_width=$4
    local heading="${VISUAL_DISK_ICON} Disk"
    local count=${STAT_DISK_COUNT[$idx]:-0}
    if [ "$count" -le 0 ]; then
        if [ "$wide" -eq 1 ]; then
            status_detail_row "$heading" "Usage" "no mount data"
        else
            status_detail_heading "$heading"
            status_detail_indented_row "Usage" "no mount data"
        fi
        return 0
    fi
    local pct pct_color pct_text bar_w=8 bar mount_info io_text avail content
    pct=$(visual_clamp_pct "${STAT_DISK_PCT[$idx]:-0}")
    pct_color=$(visual_pct_color "$pct")
    pct_text="${pct}%"
    bar=$(visual_bar "$pct" "$bar_w" 0 "")
    mount_info="${STAT_DISK_MOUNT[$idx]:--} $(format_kb "${STAT_DISK_USED_KB[$idx]:-0}") / $(format_kb "${STAT_DISK_TOTAL_KB[$idx]:-0}")"
    if [ "$count" -gt 1 ]; then
        mount_info="${mount_info} · ${count} mounts"
    fi
    if [ -n "${STAT_DISKIO_R_RATE[$idx]:-}" ] || [ -n "${STAT_DISKIO_W_RATE[$idx]:-}" ]; then
        io_text="R $(format_rate "${STAT_DISKIO_R_RATE[$idx]:-0}") · W $(format_rate "${STAT_DISKIO_W_RATE[$idx]:-0}")"
    else
        io_text="sampling..."
    fi
    content="${bar} ${pct_color}${pct_text}${NC}"
    if [ "$wide" -eq 1 ]; then
        avail=$((content_width - bar_w - 1 - ${#pct_text} - 3))
        if [ "$avail" -gt 0 ]; then
            content="${content}   $(visual_fit_text "$mount_info" "$avail")"
        fi
        status_detail_row "$heading" "Usage" "$content"
        status_detail_row "" "I/O" "$(visual_fit_text "$io_text" "$content_width")"
    else
        status_detail_heading "$heading"
        status_detail_indented_row "Usage" "$content"
        status_detail_indented_row "Mount" "$(visual_fit_text "$mount_info" "$content_width")"
        status_detail_indented_row "I/O" "$(visual_fit_text "$io_text" "$content_width")"
    fi
}
