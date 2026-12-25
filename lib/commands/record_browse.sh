#!/bin/bash
# hop - Session Logs Browser
# Full-screen session log list and viewer key loop used by `hop logs` and
# the main menu.

set -euo pipefail

# Interactive recording browser. Returns 0 on Esc and 130 on interrupt.
record_browse() {
    if [[ ! -t 0 || ! -t 1 ]]; then
        log_error "Logs browser requires an interactive terminal"
        return 1
    fi
    visual_scroll_past_prompt_marks
    local original_stty=""
    original_stty=$(stty -g 2> /dev/null || true)
    local result=0 key selected=1 view="list" scroll=0
    local need_render=1 last_width last_height current_width current_height
    local total=${#RECORD_LIST_INDEXES[@]} idx id content_width
    local search_choice search_query
    RECORD_LIST_SEARCH_ACTIVE=0
    RECORD_LIST_SEARCH_QUERY=""

    _hop_record_restore() {
        trap - WINCH
        if [ -n "$original_stty" ]; then
            stty "$original_stty" 2> /dev/null || true
        fi
        printf '\033[?25h'
    }
    _hop_record_interrupt() {
        _hop_record_restore
        printf '\033[H\033[J'
        exit 130
    }
    trap _hop_record_interrupt INT TERM
    trap 'HOP_RECORD_RESIZE_PENDING=1' WINCH
    HOP_RECORD_RESIZE_PENDING=0
    printf '\033[?25l'

    _hop_record_explain() {
        local explain_id=$1 rc=0
        _hop_record_restore
        printf '\033[H\033[J'
        trap - INT TERM
        ( ai_explain_command --log "$explain_id" ) || rc=$?
        printf '\nPress Enter to return to logs...'
        IFS= read -r _unused || true
        printf '\n'
        trap _hop_record_interrupt INT TERM
        trap 'HOP_RECORD_RESIZE_PENDING=1' WINCH
        HOP_RECORD_RESIZE_PENDING=0
        printf '\033[?25l\033[2J'
        need_render=1
    }

    last_width=$(visual_term_width)
    last_height=$(visual_term_height)
    while true; do
        if [ "$selected" -gt "$total" ]; then
            selected=$total
        fi
        if [ "$selected" -lt 1 ]; then
            selected=1
        fi
        if [ "$need_render" -eq 1 ]; then
            if [ "$view" = "viewer" ]; then
                record_render_viewer "$scroll"
            else
                _record_render_list "$selected"
            fi
            need_render=0
            RECORD_LIST_NOTICE=""
            last_width=$(visual_term_width)
            last_height=$(visual_term_height)
        fi

        if [ "$view" = "list" ] && [ "$RECORD_LIST_SEARCH_ACTIVE" -eq 1 ]; then
            key=$(read_key_raw 1)
        else
            key=$(read_key 1)
        fi
        if [ "${HOP_RECORD_RESIZE_PENDING:-0}" -eq 1 ]; then
            HOP_RECORD_RESIZE_PENDING=0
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
                printf '\033[2J'
                need_render=1
            fi
            continue
        fi
        need_render=1

        if [ "$view" = "viewer" ]; then
            case "$key" in
                UP)
                    if [ "$scroll" -gt 0 ]; then
                        scroll=$((scroll - 1))
                    fi
                    ;;
                DOWN)
                    if [ "$scroll" -lt "$RECORD_VIEW_MAX_SCROLL" ]; then
                        scroll=$((scroll + 1))
                    fi
                    ;;
                TOP) scroll=0 ;;
                BOTTOM) scroll=$RECORD_VIEW_MAX_SCROLL ;;
                CHAR:a | CHAR:A)
                    _hop_record_explain "$RECORD_VIEW_ID"
                    ;;
                ESC | QUIT)
                    view="list"
                    scroll=0
                    need_render=1
                    ;;
            esac
            continue
        fi

        if [ "$RECORD_LIST_SEARCH_ACTIVE" -eq 1 ]; then
            case "$key" in
                BACKSPACE)
                    if [ -n "$RECORD_LIST_SEARCH_QUERY" ]; then
                        RECORD_LIST_SEARCH_QUERY=${RECORD_LIST_SEARCH_QUERY%?}
                    fi
                    ;;
                CHAR:*)
                    search_choice=${key#CHAR:}
                    RECORD_LIST_SEARCH_QUERY="${RECORD_LIST_SEARCH_QUERY}${search_choice}"
                    ;;
                ENTER)
                    search_query=$RECORD_LIST_SEARCH_QUERY
                    search_query="${search_query#"${search_query%%[![:space:]]*}"}"
                    search_query="${search_query%"${search_query##*[![:space:]]}"}"
                    if [ -n "$search_query" ]; then
                        RECORD_FILTER_GREP=$search_query
                        RECORD_FILTER_GREP_ACTIVE=1
                    else
                        RECORD_FILTER_GREP=""
                        RECORD_FILTER_GREP_ACTIVE=0
                    fi
                    if [ -n "$RECORD_FILTER_NAME" ] || [ "$RECORD_FILTER_GREP_ACTIVE" -eq 1 ] ||
                        [ "$RECORD_FILTER_EXIT_ACTIVE" -eq 1 ] || [ "$RECORD_FILTER_FAILED" -eq 1 ] ||
                        [ -n "$RECORD_FILTER_SINCE" ] || [ -n "$RECORD_FILTER_UNTIL" ] ||
                        [ -n "$RECORD_FILTER_LIMIT" ]; then
                        RECORD_FILTER_ACTIVE=1
                    else
                        RECORD_FILTER_ACTIVE=0
                    fi
                    record_build_filtered_indexes
                    total=${#RECORD_LIST_INDEXES[@]}
                    if [ "$RECORD_FILTER_ACTIVE" -eq 1 ]; then
                        RECORD_LIST_SUBTITLE="${#RECORD_LIST_INDEXES[@]} of ${#RECORD_IDS[@]} logs"
                    else
                        RECORD_LIST_SUBTITLE=""
                    fi
                    if [ "${#RECORD_IDS[@]}" -eq 0 ]; then
                        RECORD_LIST_EMPTY_MESSAGE="No session logs yet"
                    else
                        RECORD_LIST_EMPTY_MESSAGE="No logs match the filter"
                    fi
                    RECORD_LIST_SEARCH_ACTIVE=0
                    selected=1
                    ;;
                ESC | QUIT)
                    RECORD_LIST_SEARCH_ACTIVE=0
                    ;;
            esac
            continue
        fi

        case "$key" in
            UP)
                if [ "$selected" -gt 1 ]; then
                    selected=$((selected - 1))
                fi
                ;;
            DOWN)
                if [ "$selected" -lt "$total" ]; then
                    selected=$((selected + 1))
                fi
                ;;
            TOP) selected=1 ;;
            BOTTOM)
                if [ "$total" -gt 0 ]; then
                    selected=$total
                fi
                ;;
            ENTER)
                if [ "$total" -gt 0 ]; then
                    idx=${RECORD_LIST_INDEXES[$((selected - 1))]}
                    id=${RECORD_IDS[$idx]}
                    content_width=$(( $(visual_term_width) - 4 ))
                    if [ "$content_width" -lt 1 ]; then
                        content_width=1
                    fi
                    if record_prepare_viewer "$id" "$content_width"; then
                        RECORD_VIEW_ID=$id
                        RECORD_VIEW_POSITION=$selected
                        view="viewer"
                        scroll=0
                    else
                        RECORD_LIST_NOTICE="Cannot open log: ${RECORD_VIEW_ERROR}"
                        RECORD_LIST_NOTICE_COLOR=$RED
                    fi
                fi
                ;;
            CHAR:/)
                RECORD_LIST_SEARCH_ACTIVE=1
                RECORD_LIST_SEARCH_QUERY=$RECORD_FILTER_GREP
                ;;
            CHAR:a | CHAR:A)
                if [ "$total" -gt 0 ]; then
                    idx=${RECORD_LIST_INDEXES[$((selected - 1))]}
                    id=${RECORD_IDS[$idx]}
                    _hop_record_explain "$id"
                fi
                ;;
            ESC)
                result=0
                break
                ;;
            QUIT)
                result=130
                break
                ;;
        esac
    done

    _hop_record_restore
    printf '\033[H\033[J'
    trap - INT TERM
    return "$result"
}
