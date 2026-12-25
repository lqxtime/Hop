#!/bin/bash
# hop - Interactive Script Picker
# Shared Mole-style picker used by Link and Edit: search, favorite pinning,
# recent-first ordering and direct original-index selection.

set -euo pipefail

PICKER_SELECTED_NAME=""
PICKER_ORDER_NAMES=()
PICKER_ROW_NAMES=()
PICKER_ROW_INDEXES=()
PICKER_HOSTS=()
PICKER_NOTES=()
PICKER_SEARCH_TEXTS=()
PICKER_QUERY=""
PICKER_SEARCH_ACTIVE=0
PICKER_NAME_WIDTH=0

# Print the 1-based original script index for a name, or return 1.
_picker_original_index() {
    local name=$1 i
    for i in "${!SCRIPT_NAMES[@]}"; do
        if [ "${SCRIPT_NAMES[$i]}" = "$name" ]; then
            printf '%s\n' "$((i + 1))"
            return 0
        fi
    done
    return 1
}

# Append a name to the candidate order once.
_picker_append_order() {
    local name=$1 item
    for item in ${PICKER_ORDER_NAMES[@]+"${PICKER_ORDER_NAMES[@]}"}; do
        if [ "$item" = "$name" ]; then
            return 0
        fi
    done
    PICKER_ORDER_NAMES+=("$name")
}

# Precompute hosts, notes and lowercase search text for every script. Indexed
# by original script position so display ordering never changes their meaning.
_picker_prepare_data() {
    local i name file
    PICKER_HOSTS=()
    PICKER_NOTES=()
    PICKER_SEARCH_TEXTS=()
    for i in "${!SCRIPT_NAMES[@]}"; do
        name=${SCRIPT_NAMES[$i]}
        file="${SCRIPTS_DIR}/ssh-${name}"
        load_script_metadata "$file"
        PICKER_HOSTS[$i]="$SCRIPT_HOST"
        PICKER_NOTES[$i]="$SCRIPT_NOTE"
        PICKER_SEARCH_TEXTS[$i]=$(printf '%s %s %s' "$name" "$SCRIPT_HOST" "$SCRIPT_NOTE" |
            tr '[:upper:]' '[:lower:]')
    done
}

# Build visible rows: favorites, then recent connections, then the rest.
_picker_build_rows() {
    local candidate name orig i query_lower
    PICKER_ORDER_NAMES=()
    PICKER_ROW_NAMES=()
    PICKER_ROW_INDEXES=()

    for candidate in ${PREFS_FAVORITES[@]+"${PREFS_FAVORITES[@]}"}; do
        if _picker_original_index "$candidate" > /dev/null; then
            _picker_append_order "$candidate"
        fi
    done
    for candidate in ${PREFS_RECENT[@]+"${PREFS_RECENT[@]}"}; do
        if _picker_original_index "$candidate" > /dev/null; then
            _picker_append_order "$candidate"
        fi
    done
    for candidate in ${SCRIPT_NAMES[@]+"${SCRIPT_NAMES[@]}"}; do
        _picker_append_order "$candidate"
    done

    query_lower=""
    if [ -n "$PICKER_QUERY" ]; then
        query_lower=$(printf '%s' "$PICKER_QUERY" | tr '[:upper:]' '[:lower:]')
    fi
    for name in ${PICKER_ORDER_NAMES[@]+"${PICKER_ORDER_NAMES[@]}"}; do
        orig=$(_picker_original_index "$name") || continue
        i=$((orig - 1))
        if [ -n "$query_lower" ]; then
            case "${PICKER_SEARCH_TEXTS[$i]}" in
                *"$query_lower"*) ;;
                *) continue ;;
            esac
        fi
        PICKER_ROW_NAMES+=("$name")
        PICKER_ROW_INDEXES+=("$orig")
    done
}

# Print the 1-based visible row for name, or return 1.
_picker_row_for_name() {
    local target=$1 i
    for i in "${!PICKER_ROW_NAMES[@]}"; do
        if [ "${PICKER_ROW_NAMES[$i]}" = "$target" ]; then
            printf '%s\n' "$((i + 1))"
            return 0
        fi
    done
    return 1
}

# Print the 1-based visible row whose original script index matches.
_picker_row_for_original_index() {
    local target=$1 i
    for i in "${!PICKER_ROW_INDEXES[@]}"; do
        if [ "${PICKER_ROW_INDEXES[$i]}" = "$target" ]; then
            printf '%s\n' "$((i + 1))"
            return 0
        fi
    done
    return 1
}

_picker_render() {
    local selected=$1 total=$2 action_label=$3 notice=$4 notice_color=$5 screen_title=$6
    local count=${#PICKER_ROW_NAMES[@]}
    local term_width term_height budget heading right_text footer marker star name_color summary
    local pos idx name orig name_width name_display host note host_display note_display number_color
    local num_width=2 query_display query_max notice_display empty_message
    local footer_full footer_compact row_rule

    term_width=$(visual_term_width)
    term_height=$(visual_term_height)
    budget=$((term_width - 1))
    if [ "$budget" -lt 1 ]; then
        budget=1
    fi
    if [ "${#total}" -gt 2 ]; then
        num_width=${#total}
    fi
    row_rule=$(visual_dashed_rule)

    if [ "$PICKER_SEARCH_ACTIVE" = "1" ] || [ -n "$PICKER_QUERY" ]; then
        right_text="${count}/${total} matches"
    else
        right_text="${total} scripts"
    fi
    notice_display=""
    if [ -n "$notice" ]; then
        notice_display=$(visual_fit_text "$notice" "$((budget - 2))")
    fi
    query_display="$PICKER_QUERY"
    query_max=$((budget - 12))
    if [ "$query_max" -lt 1 ]; then
        query_max=1
    fi
    if [ "${#query_display}" -gt "$query_max" ]; then
        if [ "$query_max" -eq 1 ]; then
            query_display="…"
        else
            query_display="…${query_display:$(( ${#query_display} - (query_max - 1) ))}"
        fi
    fi

    name_width=$PICKER_NAME_WIDTH
    local name_cap=16 width_cap=$((budget - 8 - num_width - 12))
    if [ "$width_cap" -lt "$name_cap" ]; then
        name_cap=$width_cap
    fi
    if [ "$name_cap" -lt 1 ]; then
        name_cap=1
    fi
    if [ "$name_width" -gt "$name_cap" ]; then
        name_width=$name_cap
    fi
    local summary_max=$((budget - 8 - num_width - name_width))
    if [ "$summary_max" -lt 0 ]; then
        summary_max=0
    fi

    printf '\033[H'
    visual_screen_title "$screen_title" "$right_text"
    printf '%s%s\n' "$HOP_CLEAR" "$(visual_rule)"

    if [ "$PICKER_SEARCH_ACTIVE" = "1" ] || [ -n "$PICKER_QUERY" ]; then
        printf '%s  %sSearch%s  %s%s%s\n' "$HOP_CLEAR" "$CYAN" "$NC" "$query_display" "$CYAN" "$VISUAL_CURSOR$NC"
    fi
    if [ -n "$notice_display" ]; then
        printf '%s  %s%s%s\n' "$HOP_CLEAR" "$notice_color" "$notice_display" "$NC"
    fi

    if [ "$count" -eq 0 ]; then
        empty_message="No scripts match \"${PICKER_QUERY}\""
        empty_message=$(visual_fit_text "$empty_message" "$((budget - 2))")
        printf '%s  %s%s%s\n' "$HOP_CLEAR" "$GRAY" "$empty_message" "$NC"
    else
        local reserved=4
        if [ "$PICKER_SEARCH_ACTIVE" = "1" ] || [ -n "$PICKER_QUERY" ]; then
            reserved=$((reserved + 1))
        fi
        if [ -n "$notice_display" ]; then
            reserved=$((reserved + 1))
        fi
        local available=$((term_height - reserved))
        if [ "$available" -lt 1 ]; then
            available=1
        fi
        local max_visible=$(((available + 1) / 2))
        if [ "$max_visible" -lt 1 ]; then
            max_visible=1
        fi
        local start_row=1 visible=$count
        if [ "$count" -gt "$max_visible" ]; then
            visible=$max_visible
            start_row=$((selected - max_visible / 2))
            if [ "$start_row" -lt 1 ]; then
                start_row=1
            fi
            local max_start=$((count - max_visible + 1))
            if [ "$start_row" -gt "$max_start" ]; then
                start_row=$max_start
            fi
        fi
        local end_row=$((start_row + visible - 1))

        pos=$start_row
        while [ "$pos" -le "$end_row" ]; do
            idx=$((pos - 1))
            name=${PICKER_ROW_NAMES[$idx]}
            orig=${PICKER_ROW_INDEXES[$idx]}
            host=${PICKER_HOSTS[$((orig - 1))]}
            note=${PICKER_NOTES[$((orig - 1))]}
            name_display=$(visual_fit_text "$name" "$name_width")
            host_display=""
            note_display=""
            if [ "$summary_max" -gt 0 ]; then
                if [ -n "$host" ]; then
                    host_display=$(visual_fit_text "$host" "$summary_max")
                    if [ -n "$note" ]; then
                        local note_max=$((summary_max - ${#host_display} - 3))
                        if [ "$note_max" -ge 6 ]; then
                            note_display=$(visual_fit_text "$note" "$note_max")
                        fi
                    fi
                elif [ -n "$note" ]; then
                    note_display=$(visual_fit_text "$note" "$summary_max")
                fi
            fi
            if prefs_is_favorite "$name"; then
                star="${YELLOW}${VISUAL_STAR}${NC} "
            else
                star="  "
            fi
            if [ "$pos" -eq "$selected" ]; then
                marker="${CYAN}${VISUAL_CARET}${NC} "
                name_color="${BOLD}${CYAN}"
            else
                marker="  "
                name_color="${BOLD}"
            fi
            if [ "$pos" -eq "$selected" ]; then
                number_color="$CYAN"
            else
                number_color="$GRAY"
            fi
            printf '%s%s%s%s%*d. %s%-*s%s' "$HOP_CLEAR" "$marker" "$star" \
                "$number_color" "$num_width" "$orig" \
                "$name_color" "$name_width" "$name_display" "$NC"
            if [ -n "$host_display" ]; then
                printf '  %s' "$host_display"
                if [ -n "$note_display" ]; then
                    printf ' %s- %s%s' "$GRAY" "$note_display" "$NC"
                fi
            elif [ -n "$note_display" ]; then
                printf '  %s%s%s' "$GRAY" "$note_display" "$NC"
            fi
            printf '\n'
            if [ "$pos" -lt "$end_row" ]; then
                printf '%s%s\n' "$HOP_CLEAR" "$row_rule"
            fi
            pos=$((pos + 1))
        done
    fi

    printf '%s%s\n' "$HOP_CLEAR" "$(visual_rule)"
    local footer_tiny
    if [ "$PICKER_SEARCH_ACTIVE" = "1" ] || [ -n "$PICKER_QUERY" ]; then
        footer_full="↑↓ Move · Enter ${action_label} · Tab Pin · Esc Back"
        footer_compact="↑↓ · Enter ${action_label} · Tab ★ · Esc Back"
        footer_tiny="↑↓ · Enter · ★ · Esc Back"
    else
        footer_full="↑↓ Move · Enter ${action_label} · Tab Pin · / Search · Esc Back"
        footer_compact="↑↓ · Enter ${action_label} · Tab ★ · / Search · Esc Back"
        footer_tiny="↑↓ · Enter · ★ · / · Esc Back"
    fi
    if [ "${#footer_full}" -le "$budget" ]; then
        footer=$footer_full
    elif [ "${#footer_compact}" -le "$budget" ]; then
        footer=$footer_compact
    else
        footer=$(visual_fit_text "$footer_tiny" "$budget")
    fi
    printf '%s%s%s%s\n' "$HOP_CLEAR" "$GRAY" "$footer" "$NC"
    printf '\033[J'
}

# Run the interactive picker. Expects SCRIPT_NAMES loaded and a terminal.
# Sets PICKER_SELECTED_NAME and returns 0 on selection, 1 on back/quit.
script_picker_run() {
    local action_label=${1:-Select}
    local screen_title="SSH Scripts"
    local total=${#SCRIPT_NAMES[@]}

    if [ "$total" -eq 0 ]; then
        return 1
    fi
    if [[ ! -t 0 || ! -t 1 ]]; then
        log_error "Picker requires an interactive terminal"
        return 1
    fi
    visual_scroll_past_prompt_marks
    if ! prefs_load_favorites; then
        die "$PREFS_ERROR"
    fi
    if ! prefs_load_recent; then
        die "$PREFS_ERROR"
    fi

    _picker_prepare_data
    PICKER_NAME_WIDTH=$(script_label_width)
    PICKER_QUERY=""
    PICKER_SEARCH_ACTIVE=0
    PICKER_SELECTED_NAME=""
    _picker_build_rows

    local selected=1 result=1 key choice row orig_key
    local notice="" notice_color="" name
    local original_stty=""
    original_stty=$(stty -g 2> /dev/null || true)

    _hop_picker_restore() {
        trap - WINCH
        if [ -n "$original_stty" ]; then
            stty "$original_stty" 2> /dev/null || true
        fi
        printf '\033[?25h'
    }
    _hop_picker_interrupt() {
        _hop_picker_restore
        printf '\033[H\033[J'
        exit 130
    }

    trap _hop_picker_interrupt INT TERM
    PICKER_RESIZE_PENDING=0
    trap 'PICKER_RESIZE_PENDING=1' WINCH
    printf '\033[?25l'

    local need_render=1 last_width last_height current_width current_height
    last_width=$(visual_term_width)
    last_height=$(visual_term_height)
    while true; do
        if [ "$selected" -gt "${#PICKER_ROW_NAMES[@]}" ]; then
            selected=${#PICKER_ROW_NAMES[@]}
        fi
        if [ "$selected" -lt 1 ]; then
            selected=1
        fi
        if [ "$need_render" -eq 1 ]; then
            _picker_render "$selected" "$total" "$action_label" "$notice" "$notice_color" "$screen_title"
            notice=""
            notice_color=""
            need_render=0
            last_width=$(visual_term_width)
            last_height=$(visual_term_height)
        fi

        key=$(read_key_raw 1)
        if [ "${PICKER_RESIZE_PENDING:-0}" -eq 1 ]; then
            PICKER_RESIZE_PENDING=0
            last_width=$(visual_term_width)
            last_height=$(visual_term_height)
            printf '\033[2J'
            need_render=1
            if [ "$key" = "TIMEOUT" ]; then
                continue
            fi
        fi
        if [ "$key" = "TIMEOUT" ]; then
            current_width=$(visual_term_width)
            current_height=$(visual_term_height)
            if [ "$current_width" != "$last_width" ] || [ "$current_height" != "$last_height" ]; then
                last_width=$current_width
                last_height=$current_height
                printf '\033[2J'
                need_render=1
            fi
            continue
        fi
        need_render=1
        case "$key" in
            UP)
                if [ "$selected" -gt 1 ]; then
                    selected=$((selected - 1))
                fi
                ;;
            DOWN)
                if [ "$selected" -lt "${#PICKER_ROW_NAMES[@]}" ]; then
                    selected=$((selected + 1))
                fi
                ;;
            TOP) selected=1 ;;
            BOTTOM)
                if [ "${#PICKER_ROW_NAMES[@]}" -gt 0 ]; then
                    selected=${#PICKER_ROW_NAMES[@]}
                fi
                ;;
            TAB)
                if [ "${#PICKER_ROW_NAMES[@]}" -gt 0 ]; then
                    name=${PICKER_ROW_NAMES[$((selected - 1))]}
                    if prefs_toggle_favorite "$name"; then
                        _picker_build_rows
                        if row=$(_picker_row_for_name "$name"); then
                            selected=$row
                        else
                            selected=1
                        fi
                        if prefs_is_favorite "$name"; then
                            notice="Pinned ${name}"
                            notice_color="$YELLOW"
                        else
                            notice="Unpinned ${name}"
                            notice_color="$GRAY"
                        fi
                    else
                        notice="Favorite update failed: ${PREFS_ERROR}"
                        notice_color="$RED"
                    fi
                fi
                ;;
            BACKSPACE)
                if [ -n "$PICKER_QUERY" ]; then
                    PICKER_QUERY=${PICKER_QUERY%?}
                    selected=1
                    _picker_build_rows
                fi
                ;;
            ESC)
                result=1
                break
                ;;
            ENTER)
                if [ "${#PICKER_ROW_NAMES[@]}" -gt 0 ]; then
                    PICKER_SELECTED_NAME=${PICKER_ROW_NAMES[$((selected - 1))]}
                    result=0
                    break
                fi
                ;;
            QUIT)
                result=1
                break
                ;;
            CHAR:*)
                choice=${key#CHAR:}
                if [ "$PICKER_SEARCH_ACTIVE" != "1" ] && [ -z "$PICKER_QUERY" ]; then
                    if [ "$choice" = "/" ]; then
                        PICKER_SEARCH_ACTIVE=1
                        continue
                    fi
                    if [[ "$choice" =~ ^[0-9]+$ ]]; then
                        orig_key=$choice
                        if row=$(_picker_row_for_original_index "$orig_key"); then
                            selected=$row
                            PICKER_SELECTED_NAME=${PICKER_ROW_NAMES[$((selected - 1))]}
                            result=0
                            break
                        fi
                        notice="No script ${orig_key}"
                        notice_color="$YELLOW"
                        continue
                    fi
                fi
                PICKER_SEARCH_ACTIVE=1
                PICKER_QUERY="${PICKER_QUERY}${choice}"
                selected=1
                _picker_build_rows
                ;;
        esac
    done

    _hop_picker_restore
    printf '\033[H\033[J'
    trap - INT TERM
    return "$result"
}
