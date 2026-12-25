#!/bin/bash
# hop - Session Log List Rendering
# Width-aware rows and list screen shared by plain record output and the
# interactive recording browser.

set -euo pipefail

RECORD_LIST_NOTICE=""
RECORD_LIST_NOTICE_COLOR=""
RECORD_LIST_SUBTITLE=""
RECORD_LIST_EMPTY_MESSAGE=""
RECORD_LIST_SEARCH_ACTIVE=0
RECORD_LIST_SEARCH_QUERY=""

# Render one recording row. idx is the zero-based index in the full RECORD_*
# arrays; selected is the 1-based visible row to highlight (0 for plain
# output), and row_pos is this row's 1-based position in the visible list.
_record_render_row() {
    local idx=$1 selected=$2 row_pos=$3
    local name=${RECORD_NAMES[$idx]} target=${RECORD_TARGETS[$idx]}
    local started=${RECORD_STARTED[$idx]} duration_secs=${RECORD_DURATIONS[$idx]}
    local exit_code=${RECORD_EXITS[$idx]}
    local term_width budget num_width name_width name_cap available
    local started_width=19 duration_width=10 state_width=10
    local show_times=1 show_state=1 target_width target_display
    local started_display duration_display state_text state_color status_icon
    local marker number_color name_color

    term_width=$(visual_term_width)
    budget=$((term_width - 1))
    if [ "$budget" -lt 1 ]; then
        budget=1
    fi
    num_width=${#RECORD_IDS[@]}
    if [ "$num_width" -lt 1 ]; then
        num_width=1
    fi
    name_cap=14
    if [ "$budget" -lt 60 ]; then
        name_cap=10
    fi
    if [ "$budget" -lt 40 ]; then
        name_cap=6
    fi
    name_width=$RECORD_NAME_WIDTH
    if [ "$name_width" -gt "$name_cap" ]; then
        name_width=$name_cap
    fi
    if [ "$name_width" -lt 1 ]; then
        name_width=1
    fi

    available=$((budget - 2 - num_width - 2 - name_width - 2 - 2))
    if [ "$available" -lt 1 ]; then
        available=1
    fi
    local fixed_times=$((2 + started_width + 2 + duration_width + 2 + state_width))
    if [ "$available" -lt $((8 + fixed_times)) ]; then
        show_times=0
    fi
    if [ "$show_times" -eq 1 ]; then
        target_width=$((available - fixed_times))
    elif [ "$available" -lt $((8 + 2 + state_width)) ]; then
        show_state=0
        target_width=$available
    else
        target_width=$((available - 2 - state_width))
    fi
    if [ "$target_width" -lt 1 ]; then
        target_width=1
    fi

    if [ -z "$exit_code" ]; then
        state_text="incomplete"
        state_color=$YELLOW
        status_icon=$VISUAL_WAIT
        duration_display="-"
    else
        state_text="exit ${exit_code}"
        if [ "$exit_code" = "0" ]; then
            state_color=$GREEN
            status_icon=$VISUAL_DOT
        else
            state_color=$RED
            status_icon=$VISUAL_CRIT
        fi
        duration_display="-"
        if [ -n "$duration_secs" ]; then
            duration_display=$(record_format_duration "$duration_secs")
        fi
    fi
    target_display=$(visual_fit_text "$target" "$target_width")
    started_display=$(visual_fit_text "$started" "$started_width")
    duration_display=$(visual_fit_text "$duration_display" "$duration_width")
    state_text=$(visual_fit_text "$state_text" "$state_width")

    if [ "$selected" -gt 0 ] && [ "$row_pos" -eq "$selected" ]; then
        marker="${CYAN}${VISUAL_CARET}${NC} "
        number_color=$CYAN
        name_color="${BOLD}${CYAN}"
    else
        marker="  "
        number_color=$GRAY
        name_color=$BOLD
    fi

    printf '%s%s%s%s%s %s%*d. %s%-*s%s' "$HOP_CLEAR" "$marker" \
        "$state_color" "$status_icon" "$NC" \
        "$number_color" "$num_width" "$((idx + 1))" \
        "$name_color" "$name_width" "$(visual_fit_text "$name" "$name_width")" "$NC"
    printf '  %s' "$target_display"
    if [ "$show_times" -eq 1 ]; then
        printf '  %s%s%s  %s%s%s' "$GRAY" "$started_display" "$NC" \
            "$GRAY" "$duration_display" "$NC"
    fi
    if [ "$show_state" -eq 1 ]; then
        printf '  %s%s%s' "$state_color" "$state_text" "$NC"
    fi
    printf '\n'
}

# Render the recording list. selected 0 prints every row for plain output;
# selected >= 1 windows rows for the interactive browser.
_record_render_list() {
    local selected=$1
    local total=${#RECORD_LIST_INDEXES[@]}
    local term_width term_height budget available max_visible start_row visible end_row pos idx
    local row_rule footer full_footer compact_footer right_text notice_display
    local search_display search_query query_max search_line=""
    local reserved=4

    term_width=$(visual_term_width)
    term_height=$(visual_term_height)
    budget=$((term_width - 1))
    if [ "$budget" -lt 1 ]; then
        budget=1
    fi
    row_rule=$(visual_dashed_rule)
    if [ -n "$RECORD_LIST_SUBTITLE" ]; then
        right_text=$RECORD_LIST_SUBTITLE
    elif [ "$total" -eq 1 ]; then
        right_text="1 log"
    else
        right_text="${total} logs"
    fi
    notice_display=""
    if [ -n "$RECORD_LIST_NOTICE" ]; then
        notice_display=$(visual_fit_text "$RECORD_LIST_NOTICE" "$((budget - 2))")
        reserved=$((reserved + 1))
    fi
    if [ "$selected" -gt 0 ]; then
        if [ "$RECORD_LIST_SEARCH_ACTIVE" = "1" ]; then
            search_query=$RECORD_LIST_SEARCH_QUERY
            query_max=$((budget - 14))
            if [ "$query_max" -lt 1 ]; then
                query_max=1
            fi
            if [ "${#search_query}" -gt "$query_max" ]; then
                if [ "$query_max" -eq 1 ]; then
                    search_query="…"
                else
                    search_query="…${search_query:$(( ${#search_query} - (query_max - 1) ))}"
                fi
            fi
            search_display=$search_query
            reserved=$((reserved + 1))
        elif [ "$RECORD_FILTER_GREP_ACTIVE" -eq 1 ] && [ -n "$RECORD_FILTER_GREP" ]; then
            search_query=$RECORD_FILTER_GREP
            query_max=$((budget - 20))
            if [ "$query_max" -lt 1 ]; then
                query_max=1
            fi
            search_display=$(visual_fit_text "$search_query" "$query_max")
            reserved=$((reserved + 1))
        fi
    fi

    if [ "$selected" -gt 0 ]; then
        printf '\033[H'
    fi
    printf '%s' "$HOP_CLEAR"
    visual_screen_title "Session Logs" "$right_text"
    printf '%s%s\n' "$HOP_CLEAR" "$(visual_rule)"
    if [ "$selected" -gt 0 ] && [ "$RECORD_LIST_SEARCH_ACTIVE" = "1" ]; then
        printf '%s  %sSearch%s  %s%s%s\n' "$HOP_CLEAR" "$CYAN" "$NC" "$search_display" "$CYAN" "$VISUAL_CURSOR$NC"
    elif [ "$selected" -gt 0 ] && [ -n "$search_display" ]; then
        printf '%s  %sContent%s  %s%s%s\n' "$HOP_CLEAR" "$CYAN" "$NC" "$search_display" "$GRAY" "  (/ to edit)$NC"
    fi
    if [ -n "$notice_display" ]; then
        printf '%s  %s%s%s\n' "$HOP_CLEAR" "$RECORD_LIST_NOTICE_COLOR" "$notice_display" "$NC"
    fi

    if [ "$total" -eq 0 ]; then
        if [ -n "$RECORD_LIST_EMPTY_MESSAGE" ]; then
            printf '%s  %s%s%s\n' "$HOP_CLEAR" "$GRAY" \
                "$(visual_fit_text "$RECORD_LIST_EMPTY_MESSAGE" "$((budget - 2))")" "$NC"
        else
            printf '%s  %sNo session logs yet%s\n' "$HOP_CLEAR" "$GRAY" "$NC"
            printf '%s  %sConnect from the Connect picker or Monitor C to create a session log.%s\n' \
                "$HOP_CLEAR" "$GRAY" "$NC"
        fi
    else
        available=$((term_height - reserved))
        if [ "$available" -lt 1 ]; then
            available=1
        fi
        max_visible=$(((available + 1) / 2))
        if [ "$max_visible" -lt 1 ]; then
            max_visible=1
        fi
        start_row=1
        visible=$total
        if [ "$selected" -gt 0 ] && [ "$total" -gt "$max_visible" ]; then
            visible=$max_visible
            start_row=$((selected - max_visible / 2))
            if [ "$start_row" -lt 1 ]; then
                start_row=1
            fi
            local max_start=$((total - visible + 1))
            if [ "$start_row" -gt "$max_start" ]; then
                start_row=$max_start
            fi
        fi
        end_row=$((start_row + visible - 1))
        pos=$start_row
        while [ "$pos" -le "$end_row" ]; do
            idx=${RECORD_LIST_INDEXES[$((pos - 1))]}
            _record_render_row "$idx" "$selected" "$pos"
            if [ "$pos" -lt "$end_row" ]; then
                printf '%s%s\n' "$HOP_CLEAR" "$row_rule"
            fi
            pos=$((pos + 1))
        done
    fi

    printf '%s%s\n' "$HOP_CLEAR" "$(visual_rule)"
    if [ "$selected" -gt 0 ] && [ "$RECORD_LIST_SEARCH_ACTIVE" = "1" ]; then
        full_footer="Type to search · Enter Apply · Esc Cancel"
        compact_footer="Type · Enter Apply · Esc Cancel"
        if [ "${#full_footer}" -le "$budget" ]; then
            footer=$full_footer
        elif [ "${#compact_footer}" -le "$budget" ]; then
            footer=$compact_footer
        else
            footer=$(visual_fit_text "Enter Apply · Esc Cancel" "$budget")
        fi
    elif [ "$selected" -gt 0 ] && [ "$total" -eq 0 ]; then
        footer="Esc Back"
    elif [ "$selected" -gt 0 ]; then
        full_footer="↑↓ Move · Enter View · / Search · A Explain · Esc Back"
        compact_footer="↑↓ · Enter View · / Search · A Explain · Esc"
        if [ "${#full_footer}" -le "$budget" ]; then
            footer=$full_footer
        elif [ "${#compact_footer}" -le "$budget" ]; then
            footer=$compact_footer
        else
            footer=$(visual_fit_text "↑↓ · Enter · / · A · Esc Back" "$budget")
        fi
    else
        footer=$(visual_fit_text "hop logs show <id|index> · hop logs remove <id|index>" "$budget")
    fi
    printf '%s%s%s%s\n' "$HOP_CLEAR" "$GRAY" "$footer" "$NC"
    if [ -t 1 ]; then
        printf '\033[J'
    fi
}
