#!/bin/bash
# hop - Session Log Viewer
# Builds safe plain-text viewer lines from a recording and renders the
# scrollable full-screen transcript view.

set -euo pipefail

RECORD_VIEW_LINES=()
RECORD_VIEW_ERROR=""
RECORD_VIEW_MAX_SCROLL=0
RECORD_VIEW_SUMMARY_COUNT=0
RECORD_VIEW_READY=0
RECORD_VIEW_ID=""
RECORD_VIEW_NAME=""
RECORD_VIEW_TARGET=""
RECORD_VIEW_POSITION=0
RECORD_VIEW_WIDTH=-1

# Build viewer lines from one recording. width 0 disables wrapping for piped
# output; positive widths fit summary lines and wrap transcript content.
record_prepare_viewer() {
    local id=$1 width=$2
    local dir="${HOP_RECORDS_DIR}/${id}"
    local terminal="${dir}/terminal.log"
    local summary_count=0
    local detail target_line started_line ended_line exit_line duration_line files_line
    local ended_text duration_text exit_text tmp="" err="" python_bin=""

    RECORD_VIEW_LINES=()
    RECORD_VIEW_ERROR=""
    RECORD_VIEW_SUMMARY_COUNT=0
    RECORD_VIEW_READY=0
    if ! record_load_entry "$dir"; then
        RECORD_VIEW_ERROR=$RECORD_ERROR
        return 1
    fi
    RECORD_VIEW_NAME=$RECORD_ENTRY_NAME
    RECORD_VIEW_TARGET=$RECORD_ENTRY_TARGET

    if [ ! -f "$terminal" ]; then
        RECORD_VIEW_ERROR="Session log is missing terminal.log: ${terminal}"
        return 1
    fi
    if [ ! -r "$terminal" ]; then
        RECORD_VIEW_ERROR="Cannot read terminal transcript: ${terminal}"
        return 1
    fi
    if ! command -v python3 > /dev/null 2>&1; then
        RECORD_VIEW_ERROR="python3 is required to render session log terminal content"
        return 1
    fi
    python_bin=$(command -v python3)

    ended_text="incomplete (no end record)"
    if [ -n "$RECORD_ENTRY_ENDED" ]; then
        ended_text=$RECORD_ENTRY_ENDED
    fi
    duration_text="-"
    if [ -n "$RECORD_ENTRY_DURATION" ]; then
        duration_text=$(record_format_duration "$RECORD_ENTRY_DURATION")
    fi
    exit_text="no exit code"
    if [ -n "$RECORD_ENTRY_EXIT" ]; then
        exit_text=$RECORD_ENTRY_EXIT
    fi

    detail="Log      ${RECORD_ENTRY_ID}"
    if [ "$width" -gt 0 ]; then
        detail=$(visual_fit_text "$detail" "$width")
    fi
    RECORD_VIEW_LINES+=("$detail")
    detail="Server   ${RECORD_ENTRY_NAME}"
    if [ "$width" -gt 0 ]; then
        detail=$(visual_fit_text "$detail" "$width")
    fi
    RECORD_VIEW_LINES+=("$detail")
    target_line="Target   ${RECORD_ENTRY_TARGET}"
    if [ "$width" -gt 0 ]; then
        target_line=$(visual_fit_text "$target_line" "$width")
    fi
    RECORD_VIEW_LINES+=("$target_line")
    started_line="Started  ${RECORD_ENTRY_STARTED}"
    if [ "$width" -gt 0 ]; then
        started_line=$(visual_fit_text "$started_line" "$width")
    fi
    RECORD_VIEW_LINES+=("$started_line")
    ended_line="Ended    ${ended_text}"
    if [ "$width" -gt 0 ]; then
        ended_line=$(visual_fit_text "$ended_line" "$width")
    fi
    RECORD_VIEW_LINES+=("$ended_line")
    exit_line="Exit     ${exit_text}"
    duration_line="Duration ${duration_text}"
    if [ "$width" -gt 0 ]; then
        exit_line=$(visual_fit_text "$exit_line" "$width")
        duration_line=$(visual_fit_text "$duration_line" "$width")
    fi
    RECORD_VIEW_LINES+=("$exit_line")
    RECORD_VIEW_LINES+=("$duration_line")
    files_line="Files    ${dir}"
    if [ "$width" -gt 0 ]; then
        files_line=$(visual_fit_text "$files_line" "$width")
    fi
    RECORD_VIEW_LINES+=("$files_line")
    RECORD_VIEW_LINES+=("")
    RECORD_VIEW_LINES+=("Terminal content:")
    summary_count=${#RECORD_VIEW_LINES[@]}

    tmp=$(mktemp "${TMPDIR:-/tmp}/hop-record-view.XXXXXX") || {
        RECORD_VIEW_ERROR="Failed to create temporary transcript file"
        return 1
    }
    err=$(mktemp "${TMPDIR:-/tmp}/hop-record-err.XXXXXX") || {
        rm -f -- "$tmp"
        RECORD_VIEW_ERROR="Failed to create temporary error file"
        return 1
    }
    if ! "$python_bin" "$HOP_LIB_DIR/core/record_text.py" "$terminal" "$width" > "$tmp" 2> "$err"; then
        RECORD_VIEW_ERROR=$(tr '\n' ' ' < "$err")
        if [ -z "$RECORD_VIEW_ERROR" ]; then
            RECORD_VIEW_ERROR="Failed to render terminal transcript"
        fi
        rm -f -- "$tmp" "$err"
        return 1
    fi
    rm -f -- "$err"

    local line
    while IFS= read -r line || [ -n "$line" ]; do
        RECORD_VIEW_LINES+=("$line")
    done < "$tmp"
    rm -f -- "$tmp"
    if [ "${#RECORD_VIEW_LINES[@]}" -eq "$summary_count" ]; then
        RECORD_VIEW_LINES+=("(terminal transcript is empty)")
    fi
    RECORD_VIEW_SUMMARY_COUNT=$summary_count
    RECORD_VIEW_READY=1
    RECORD_VIEW_WIDTH=$width
    return 0
}

record_render_viewer() {
    local scroll=$1
    local total=${#RECORD_LIST_INDEXES[@]}
    if [ "$total" -lt 1 ]; then
        total=${#RECORD_IDS[@]}
    fi
    local term_width term_height budget content_width page lines_count base_index max_scroll pos end footer
    local right_text exit_text exit_color exit_icon duration_text name_display target_display
    local meta_line meta2 avail name_max target_max start_line end_line line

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

    if [ "$RECORD_VIEW_WIDTH" -ne "$content_width" ]; then
        if ! record_prepare_viewer "$RECORD_VIEW_ID" "$content_width"; then
            RECORD_VIEW_READY=0
        fi
    fi

    if [ "$RECORD_VIEW_READY" = "1" ]; then
        base_index=$RECORD_VIEW_SUMMARY_COUNT
        lines_count=$(( ${#RECORD_VIEW_LINES[@]} - base_index ))
        if [ "$lines_count" -lt 1 ]; then
            lines_count=1
        fi
    else
        base_index=0
        lines_count=1
    fi
    page=$((term_height - 7))
    if [ "$page" -lt 1 ]; then
        page=1
    fi
    max_scroll=$((lines_count - page))
    if [ "$max_scroll" -lt 0 ]; then
        max_scroll=0
    fi
    RECORD_VIEW_MAX_SCROLL=$max_scroll
    if [ "$scroll" -gt "$max_scroll" ]; then
        scroll=$max_scroll
    fi
    if [ "$scroll" -lt 0 ]; then
        scroll=0
    fi
    start_line=$((scroll + 1))
    end=$((scroll + page))
    if [ "$end" -gt "$lines_count" ]; then
        end=$lines_count
    fi
    right_text="${RECORD_VIEW_POSITION}/${total} · ${start_line}-${end}/${lines_count}"

    printf '\033[H'
    visual_screen_title "Session Log" "$right_text"
    if [ "$RECORD_VIEW_READY" = "1" ]; then
        exit_text="incomplete"
        exit_color=$YELLOW
        exit_icon=$VISUAL_WAIT
        if [ -n "${RECORD_ENTRY_EXIT:-}" ]; then
            exit_text="exit ${RECORD_ENTRY_EXIT}"
            if [ "$RECORD_ENTRY_EXIT" = "0" ]; then
                exit_color=$GREEN
                exit_icon=$VISUAL_DOT
            else
                exit_color=$RED
                exit_icon=$VISUAL_CRIT
            fi
        fi
        duration_text="-"
        if [ -n "${RECORD_ENTRY_DURATION:-}" ]; then
            duration_text=$(record_format_duration "$RECORD_ENTRY_DURATION")
        fi
        avail=$((budget - 10 - ${#exit_text}))
        if [ "$avail" -lt 5 ]; then
            avail=5
        fi
        name_max=24
        if [ "$avail" -lt 32 ]; then
            name_max=$((avail - 8))
        fi
        if [ "$name_max" -lt 1 ]; then
            name_max=1
        fi
        name_display=$(visual_fit_text "${RECORD_VIEW_NAME:-$RECORD_VIEW_ID}" "$name_max")
        target_max=$((avail - ${#name_display} - 4))
        if [ "$target_max" -lt 1 ]; then
            target_max=1
        fi
        target_display=$(visual_fit_text "${RECORD_VIEW_TARGET:-}" "$target_max")
        meta_line="${exit_color}${exit_icon} ${exit_text}${NC}  ${BOLD}${name_display}${NC}  ${GRAY}${VISUAL_RIGHT}${NC} ${target_display}"
        printf '%s  %s\n' "$HOP_CLEAR" "$meta_line"
        meta2="Started ${RECORD_ENTRY_STARTED:-?} · Duration ${duration_text} · Log ${RECORD_VIEW_ID}"
        meta2=$(visual_fit_text "$meta2" "$((budget - 2))")
        printf '%s  %s%s%s\n' "$HOP_CLEAR" "$GRAY" "$meta2" "$NC"
    else
        meta_line="${RED}${VISUAL_OFF} Cannot open log${NC}  ${GRAY}${RECORD_VIEW_ID}${NC}"
        printf '%s  %s\n' "$HOP_CLEAR" "$meta_line"
        printf '%s  %s%s%s\n' "$HOP_CLEAR" "$GRAY" "Transcript unavailable" "$NC"
    fi
    printf '%s%s\n' "$HOP_CLEAR" "$(visual_rule)"
    printf '%s' "$HOP_CLEAR"
    visual_section_bar "Terminal content" "$((term_width - 2))"

    pos=$scroll
    while [ "$pos" -lt "$end" ]; do
        if [ "$RECORD_VIEW_READY" = "1" ]; then
            line=${RECORD_VIEW_LINES[$((base_index + pos))]}
        else
            line="Error: ${RECORD_VIEW_ERROR}"
        fi
        printf '%s  %s\n' "$HOP_CLEAR" "$line"
        pos=$((pos + 1))
    done
    printf '%s%s\n' "$HOP_CLEAR" "$(visual_rule)"
    local footer_full="↑↓ Scroll · A Explain · Esc Back"
    local footer_compact="↑↓ · A Explain · Esc Back"
    if [ "${#footer_full}" -le "$budget" ]; then
        footer=$footer_full
    elif [ "${#footer_compact}" -le "$budget" ]; then
        footer=$footer_compact
    else
        footer=$(visual_fit_text "↑↓ · A · Esc Back" "$budget")
    fi
    printf '%s%s%s%s\n' "$HOP_CLEAR" "$GRAY" "$footer" "$NC"
    printf '\033[J'
}
