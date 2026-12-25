#!/bin/bash
# hop - Status Overview Rendering
# Mole-style header and one-line host rows with flat bars.

set -euo pipefail

if [[ -n "${HOP_STATUS_RENDER_LOADED:-}" ]]; then
    return 0
fi
readonly HOP_STATUS_RENDER_LOADED=1

status_level_icon() {
    case "$1" in
        ok) printf '%s%s%s' "$GREEN" "$VISUAL_DOT" "$NC" ;;
        warning) printf '%s%s%s' "$YELLOW" "$VISUAL_WARN" "$NC" ;;
        critical) printf '%s%s%s' "$RED" "$VISUAL_CRIT" "$NC" ;;
        offline) printf '%s%s%s' "$GRAY" "$VISUAL_OFF" "$NC" ;;
        pending) printf '%s%s%s' "$CYAN" "$VISUAL_WAIT" "$NC" ;;
    esac
}

status_level_color() {
    case "$1" in
        ok) printf '%s' "$GREEN" ;;
        warning) printf '%s' "$YELLOW" ;;
        critical) printf '%s' "$RED" ;;
        offline) printf '%s' "$GRAY" ;;
        pending) printf '%s' "$CYAN" ;;
    esac
}

status_print_header() {
    local time=$1 interval=${2:-}
    local term_width budget
    term_width=$(visual_term_width)
    budget=$((term_width - 1))
    if [ "$budget" -lt 1 ]; then
        budget=1
    fi

    local total=${#SCRIPT_NAMES[@]} online=0 warnings=0 criticals=0 offline=0 pending=0 sum=0
    local i level score
    for i in "${!SCRIPT_NAMES[@]}"; do
        if [ "${STAT_STATUS[$i]:-offline}" = "pending" ]; then
            pending=$((pending + 1))
            continue
        fi
        level=$(status_host_level "$i")
        score=$(status_host_score "$i")
        case "$level" in
            ok) online=$((online + 1)); sum=$((sum + score)) ;;
            warning) online=$((online + 1)); warnings=$((warnings + 1)); sum=$((sum + score)) ;;
            critical) online=$((online + 1)); criticals=$((criticals + 1)); sum=$((sum + score)) ;;
            offline) offline=$((offline + 1)) ;;
        esac
    done
    local avg=0
    if [ "$online" -gt 0 ]; then
        avg=$((sum / online))
    fi

    local worst="ok"
    if [ "$criticals" -gt 0 ]; then
        worst="critical"
    elif [ "$warnings" -gt 0 ]; then
        worst="warning"
    elif [ "$offline" -gt 0 ]; then
        worst="offline"
    elif [ "$pending" -gt 0 ]; then
        worst="pending"
    fi
    local worst_color
    worst_color=$(status_level_color "$worst")
    local score_text="-"
    if [ "$online" -gt 0 ]; then
        score_text="${avg}/100"
    elif [ "$pending" -gt 0 ]; then
        score_text="pending"
    elif [ "$offline" -gt 0 ]; then
        score_text="offline"
    fi

    local -a comp_plain=() comp_compact=() comp_color=()
    comp_plain+=("${online} online")
    comp_compact+=("${online} on")
    comp_color+=("")
    if [ "$criticals" -gt 0 ]; then
        comp_plain+=("${criticals} critical")
        comp_compact+=("${criticals} crit")
        comp_color+=("$RED")
    fi
    if [ "$warnings" -gt 0 ]; then
        comp_plain+=("${warnings} warning")
        comp_compact+=("${warnings} warn")
        comp_color+=("$YELLOW")
    fi
    if [ "$offline" -gt 0 ]; then
        comp_plain+=("${offline} offline")
        comp_compact+=("${offline} off")
        comp_color+=("$GRAY")
    fi
    if [ "$pending" -gt 0 ]; then
        comp_plain+=("${pending} pending")
        comp_compact+=("${pending} pend")
        comp_color+=("$CYAN")
    fi

    local full_plain="${total} servers"
    local full_colored="${total} servers"
    local detail_full_plain="" detail_full_colored=""
    local detail_compact_plain="" detail_compact_colored=""
    local piece piece_colored
    for i in "${!comp_plain[@]}"; do
        piece=${comp_plain[$i]}
        piece_colored="${comp_color[$i]}${piece}${NC}"
        full_plain="${full_plain} · ${piece}"
        full_colored="${full_colored} · ${piece_colored}"
        detail_full_plain="${detail_full_plain:+${detail_full_plain} · }${piece}"
        detail_full_colored="${detail_full_colored:+${detail_full_colored} · }${piece_colored}"
    done
    for i in "${!comp_compact[@]}"; do
        piece=${comp_compact[$i]}
        piece_colored="${comp_color[$i]}${piece}${NC}"
        detail_compact_plain="${detail_compact_plain:+${detail_compact_plain} · }${piece}"
        detail_compact_colored="${detail_compact_colored:+${detail_compact_colored} · }${piece_colored}"
    done

    local suffix_plain="" first_len pad
    if [ -n "$time" ]; then
        suffix_plain=$time
        if [ -n "$interval" ]; then
            suffix_plain="${time} · live ${interval}s"
        fi
    fi

    local base_width=$((17 + ${#score_text}))
    if [ $((base_width + 2 + ${#full_plain})) -le "$budget" ]; then
        printf '%s%s%sStatus%s  %sHealth%s %s %s%s%s%s  %s' "$HOP_CLEAR" \
            "$BOLD" "$CYAN" "$NC" "$GRAY" "$NC" "$(status_level_icon "$worst")" \
            "$BOLD" "$worst_color" "$score_text" "$NC" "$full_colored"
        first_len=$((19 + ${#score_text} + ${#full_plain}))
        if [ -n "$suffix_plain" ] && [ $((first_len + 2 + ${#suffix_plain})) -le "$budget" ]; then
            pad=$((budget - first_len - ${#suffix_plain}))
            if [ "$pad" -lt 2 ]; then
                pad=2
            fi
            printf '%*s%s%s%s' "$pad" "" "$GRAY" "$suffix_plain" "$NC"
        fi
        printf '\n'
        return 0
    fi

    # Narrow terminal: keep the health line clean, then place the server
    # summary on its own line so counts never split mid-word.
    local total_text="${total} servers"
    if [ $((base_width + 2 + ${#total_text})) -le "$budget" ]; then
        printf '%s%s%sStatus%s  %sHealth%s %s %s%s%s%s  %s%s%s\n' "$HOP_CLEAR" \
            "$BOLD" "$CYAN" "$NC" "$GRAY" "$NC" "$(status_level_icon "$worst")" \
            "$BOLD" "$worst_color" "$score_text" "$NC" "$BOLD" "$total_text" "$NC"
    else
        printf '%s%s%sStatus%s  %sHealth%s %s %s%s%s%s\n' "$HOP_CLEAR" \
            "$BOLD" "$CYAN" "$NC" "$GRAY" "$NC" "$(status_level_icon "$worst")" \
            "$BOLD" "$worst_color" "$score_text" "$NC"
    fi

    if [ "${#detail_full_plain}" -le "$budget" ]; then
        printf '%s%s\n' "$HOP_CLEAR" "$detail_full_colored"
        return 0
    fi
    if [ "${#detail_compact_plain}" -le "$budget" ]; then
        printf '%s%s\n' "$HOP_CLEAR" "$detail_compact_colored"
        return 0
    fi

    local fitted_plain="" fitted_colored="" omitted=0
    for i in "${!comp_compact[@]}"; do
        piece=${comp_compact[$i]}
        piece_colored="${comp_color[$i]}${piece}${NC}"
        local add_width=${#piece}
        if [ -n "$fitted_plain" ]; then
            add_width=$((add_width + 3))
        fi
        if [ $((${#fitted_plain} + add_width + 2)) -le "$budget" ]; then
            if [ -n "$fitted_plain" ]; then
                fitted_plain="${fitted_plain} · ${piece}"
                fitted_colored="${fitted_colored} · ${piece_colored}"
            else
                fitted_plain=$piece
                fitted_colored=$piece_colored
            fi
        else
            omitted=1
            break
        fi
    done
    if [ "$omitted" -eq 1 ]; then
        fitted_plain="${fitted_plain} ~"
        fitted_colored="${fitted_colored} ~"
    fi
    if [ -n "$fitted_colored" ]; then
        printf '%s%s\n' "$HOP_CLEAR" "$fitted_colored"
    fi
}

status_metric_chip() {
    local label=$1 value=$2 width=$3 pct
    case "$value" in
        '' | *[!0-9-]*)
            printf '%s%s%s -' "$GRAY" "$label" "$NC"
            return 0
            ;;
    esac
    pct=$(visual_clamp_pct "$value")
    printf '%s%s%s %s %d%%' "$GRAY" "$label" "$NC" "$(visual_bar "$pct" "$width")" "$pct"
}

# One line per host: status, name, target, flat health bar, score, issues.
# Extra arguments after selected are marked script indices for batch inspect.
status_render_overview_rows() {
    local selected=${1:-0}
    shift || true
    local -a marked
    marked=()
    if [ $# -gt 0 ]; then
        marked=("$@")
    fi
    local term_width budget
    term_width=$(visual_term_width)
    budget=$((term_width - 1))
    if [ "$budget" -lt 1 ]; then
        budget=1
    fi

    local bar_width=12 max_name=12 max_host=24
    if [ "$term_width" -lt 100 ]; then
        bar_width=8
        max_name=10
        max_host=18
    fi
    if [ "$term_width" -lt 76 ]; then
        bar_width=6
        max_name=8
        max_host=12
    fi
    if [ "$term_width" -lt 56 ]; then
        bar_width=4
        max_name=6
        max_host=8
    fi
    if [ "$term_width" -lt 44 ]; then
        bar_width=3
        max_name=5
        max_host=7
    fi
    if [ "$term_width" -lt 36 ]; then
        bar_width=2
        max_name=4
        max_host=5
    fi

    local name_width=4 host_width=4 i name host_disp
    for i in "${!SCRIPT_NAMES[@]}"; do
        name=${SCRIPT_NAMES[$i]}
        if [ "${#name}" -gt "$name_width" ]; then
            name_width=${#name}
        fi
        host_disp="${STAT_TARGET[$i]:-}"
        if [ -z "$host_disp" ]; then
            host_disp="-"
        fi
        if [ "${#host_disp}" -gt "$host_width" ]; then
            host_width=${#host_disp}
        fi
    done
    if [ "$name_width" -gt "$max_name" ]; then
        name_width=$max_name
    fi
    if [ "$host_width" -gt "$max_host" ]; then
        host_width=$max_host
    fi

    # Keep a 6-character issue column when the window allows it, then reduce
    # host, name, and bar widths until the row fits inside the width budget.
    local target_width=$budget
    if [ "$term_width" -ge 36 ] && [ "$budget" -ge 41 ]; then
        target_width=$((budget - 8))
    fi
    local fixed=$((23 + name_width + host_width + bar_width))
    while [ "$fixed" -gt "$target_width" ]; do
        if [ "$host_width" -gt 4 ]; then
            host_width=$((host_width - 1))
        elif [ "$name_width" -gt 4 ]; then
            name_width=$((name_width - 1))
        elif [ "$bar_width" -gt 2 ]; then
            bar_width=$((bar_width - 1))
        elif [ "$fixed" -gt "$budget" ]; then
            if [ "$host_width" -gt 2 ]; then
                host_width=$((host_width - 1))
            elif [ "$name_width" -gt 2 ]; then
                name_width=$((name_width - 1))
            elif [ "$bar_width" -gt 1 ]; then
                bar_width=$((bar_width - 1))
            else
                break
            fi
        else
            break
        fi
        fixed=$((23 + name_width + host_width + bar_width))
    done
    local issue_max=$((budget - fixed))
    if [ "$issue_max" -lt 0 ]; then
        issue_max=0
    fi

    local rule_width=$((term_width - 2))
    if [ "$rule_width" -lt 1 ]; then
        rule_width=1
    fi
    local rule
    rule=$(visual_dashed_rule "$rule_width")
    local last_idx=$((${#SCRIPT_NAMES[@]} - 1))

    printf '%s' "$HOP_CLEAR"
    visual_section_bar "Servers" "$rule_width"

    for i in "${!SCRIPT_NAMES[@]}"; do
        local marker="  " mark="  " is_selected=0
        if [ "$selected" -gt 0 ] && [ "$((i + 1))" -eq "$selected" ]; then
            marker="${CYAN}${VISUAL_CARET}${NC} "
            is_selected=1
        fi
        local m
        for m in ${marked[@]+"${marked[@]}"}; do
            if [ "$m" = "$i" ]; then
                mark="${GREEN}${ICON_SUCCESS}${NC} "
            fi
        done
        local level score level_color
        if [ "${STAT_STATUS[$i]:-offline}" = "pending" ]; then
            level="pending"
            score=0
        else
            level=$(status_host_level "$i")
            score=$(status_host_score "$i")
        fi
        level_color=$(status_level_color "$level")
        name=${SCRIPT_NAMES[$i]}
        if [ "${#name}" -gt "$name_width" ]; then
            name="${name:0:$((name_width - 1))}~"
        fi
        local name_color="$BOLD"
        if [ "$is_selected" -eq 1 ]; then
            name_color="${BOLD}${CYAN}"
        fi
        host_disp="${STAT_TARGET[$i]:-}"
        if [ -z "$host_disp" ]; then
            host_disp="-"
        fi
        if [ "${#host_disp}" -gt "$host_width" ]; then
            host_disp="${host_disp:0:$((host_width - 1))}~"
        fi

        local bar_text state_text issues_text="" issue_color=""
        if [ "$level" = "pending" ]; then
            bar_text=$(visual_bar 0 "$bar_width" 0 "$GRAY")
            state_text="${GRAY}pending${NC}"
            issues_text="connecting..."
            issue_color=$CYAN
        elif [ "$level" = "offline" ]; then
            bar_text=$(visual_bar 0 "$bar_width" 0 "$GRAY")
            state_text="${GRAY}offline${NC}"
            issues_text=${STAT_ERROR[$i]:-Unavailable}
            issue_color=$RED
        else
            bar_text=$(visual_bar "$score" "$bar_width" 0 "$level_color")
            state_text="${level_color}$(printf '%3d/100' "$score")${NC}"
            if [ "$level" != "ok" ] && [ "$is_selected" -eq 0 ]; then
                issues_text=$(status_host_issues "$i")
                issue_color=$level_color
            fi
        fi
        if [ -n "$issues_text" ]; then
            if [ "$issue_max" -le 0 ]; then
                issues_text=""
            elif [ "${#issues_text}" -gt "$issue_max" ]; then
                if [ "$issue_max" -eq 1 ]; then
                    issues_text="~"
                else
                    issues_text="${issues_text:0:$((issue_max - 1))}"
                    while [ "${issues_text% }" != "$issues_text" ]; do
                        issues_text="${issues_text% }"
                    done
                    while [ "${issues_text% ·}" != "$issues_text" ]; do
                        issues_text="${issues_text% ·}"
                    done
                    issues_text="${issues_text}~"
                fi
            fi
        fi

        printf '%s%s%s%s %s%-*s%s  %s%s%s %-*s  %s  %s' \
            "$HOP_CLEAR" "$marker" "$mark" "$(status_level_icon "$level")" \
            "$name_color" "$name_width" "$name" "$NC" \
            "$GRAY" "$VISUAL_RIGHT" "$NC" "$host_width" "$host_disp" \
            "$bar_text" "$state_text"
        if [ -n "$issues_text" ]; then
            printf '  %s%s%s' "$issue_color" "$issues_text" "$NC"
        fi
        printf '\n'

        if [ "$is_selected" -eq 1 ] && [ "$level" != "offline" ] && [ "$level" != "pending" ]; then
            local cpu_int="" mem_value="" disk_value="" gpu_pct=""
            local chip_width=8
            if [ "$term_width" -lt 100 ]; then
                chip_width=6
            fi
            if [ "$term_width" -lt 76 ]; then
                chip_width=4
            fi
            if [ "$term_width" -le 60 ]; then
                chip_width=2
            fi
            if [ "$term_width" -le 44 ]; then
                chip_width=1
            fi
            cpu_int=$(status_cpu_int "${STAT_CPU[$i]:-}")
            if [ "${STAT_MEM_TOTAL_KB[$i]:-0}" -gt 0 ]; then
                mem_value=$(visual_clamp_pct "${STAT_MEM_PCT[$i]:-0}")
            fi
            if [ -n "${STAT_DISK_LINES[$i]:-}" ]; then
                disk_value=$(visual_clamp_pct "${STAT_DISK_PCT[$i]:-0}")
            fi
            gpu_pct="${STAT_GPU_UTIL[$i]:-}"

            local -a chip_labels=(cpu mem disk) chip_values=("$cpu_int" "$mem_value" "$disk_value")
            if [ "${STAT_GPU_COUNT[$i]:-0}" -gt 0 ]; then
                if [ -n "${STAT_GPU_UTIL_IDX[$i]:-}" ]; then
                    chip_labels+=("GPU${STAT_GPU_UTIL_IDX[$i]}")
                else
                    chip_labels+=(gpu)
                fi
                chip_values+=("$gpu_pct")
            fi
            local chip_idx chip_text chip_w chip_pct chip_line_width=0 chip_on_line=0
            for chip_idx in "${!chip_labels[@]}"; do
                chip_text=$(status_metric_chip "${chip_labels[$chip_idx]}" "${chip_values[$chip_idx]}" "$chip_width")
                case "${chip_values[$chip_idx]}" in
                    '' | *[!0-9-]*)
                        chip_w=$((${#chip_labels[$chip_idx]} + 2))
                        ;;
                    *)
                        chip_pct=$(visual_clamp_pct "${chip_values[$chip_idx]}")
                        chip_w=$((${#chip_labels[$chip_idx]} + chip_width + ${#chip_pct} + 3))
                        ;;
                esac
                if [ "$chip_on_line" -eq 0 ]; then
                    printf '%s      %s' "$HOP_CLEAR" "$chip_text"
                    chip_line_width=$((6 + chip_w))
                    chip_on_line=1
                elif [ $((chip_line_width + 2 + chip_w)) -gt "$budget" ]; then
                    printf '\n%s      %s' "$HOP_CLEAR" "$chip_text"
                    chip_line_width=$((6 + chip_w))
                else
                    printf '  %s' "$chip_text"
                    chip_line_width=$((chip_line_width + 2 + chip_w))
                fi
            done
            printf '\n'
        fi

        if [ "$i" -lt "$last_idx" ]; then
            printf '%s%s\n' "$HOP_CLEAR" "$rule"
        fi
    done
}
