#!/bin/bash
# hop - Live Monitor
# Interactive dashboard over the status data: overview of every server and a
# two-column detail view. Probes run in the background so the screen and keys
# stay responsive while results stream in.

set -euo pipefail

show_monitor_help() {
    cat << 'EOF'
Usage: hop monitor [--interval N] [name|index]

Open the live status dashboard. The overview lists every connection script;
Space marks servers for batch read-only inspection, and I runs the inspection
on all marked servers. Enter opens the selected server's detail view. Pass a
script name or index to open that server directly. Press C to connect with
the existing ssh script; interactive connections are recorded when
record_sessions is on. Probes run in the background and update the screen as
each server replies.

Options:
  --interval N     Refresh interval in seconds (default: 5, from hop settings)
  -h, --help       Show this help

Keys:
  Up/Down or k/j   Move selection (scroll in inspection)
  Space            Mark/unmark server for batch inspection (overview)
  I                Inspect marked servers (read-only)
  Enter or Tab     Open detail / back to overview
  Left/Right       Switch server in detail view
  C                Connect to the selected server
  A                Diagnose the selected server with AI (detail view; probe snapshot only)
  H                View probe history for the selected server (overview/detail)
  P                Pause or resume automatic refresh
  R                Refresh immediately (re-run inspection or reload history)
  Esc              Go back; quits from the overview
EOF
}

MONITOR_MARKED=()
MONITOR_INSPECT_LINES=()
MONITOR_INSPECT_MAX_SCROLL=0
MONITOR_HISTORY_LINES=()
MONITOR_HISTORY_MAX_SCROLL=0
MONITOR_RESIZE_PENDING=0

monitor_is_marked() {
    local idx=$1 item
    for item in ${MONITOR_MARKED[@]+"${MONITOR_MARKED[@]}"}; do
        if [ "$item" = "$idx" ]; then
            return 0
        fi
    done
    return 1
}

monitor_toggle_marked() {
    local idx=$1 item
    local -a next
    next=()
    if monitor_is_marked "$idx"; then
        for item in ${MONITOR_MARKED[@]+"${MONITOR_MARKED[@]}"}; do
            if [ "$item" != "$idx" ]; then
                next+=("$item")
            fi
        done
    else
        for item in ${MONITOR_MARKED[@]+"${MONITOR_MARKED[@]}"}; do
            next+=("$item")
        done
        next+=("$idx")
    fi
    MONITOR_MARKED=(${next[@]+"${next[@]}"})
}

monitor_build_inspect_lines() {
    local term_width max_len idx name target title heading rc error line filename
    local -a raw_lines
    MONITOR_INSPECT_LINES=()
    term_width=$(visual_term_width)
    max_len=$((term_width - 5))
    if [ "$max_len" -lt 1 ]; then
        max_len=1
    fi
    local max_title=$((term_width - 3))
    if [ "$max_title" -lt 1 ]; then
        max_title=1
    fi

    for idx in ${DIAG_TARGETS[@]+"${DIAG_TARGETS[@]}"}; do
        name=${SCRIPT_NAMES[$idx]}
        target=${STAT_TARGET[$idx]:-}
        if [ -n "$target" ]; then
            title="${name} · ${target}"
        else
            title="$name"
        fi
        if [ "${#title}" -gt "$max_title" ]; then
            if [ "$max_title" -gt 1 ]; then
                title="${title:0:$((max_title - 1))}~"
            else
                title="~"
            fi
        fi
        heading=$(visual_section_heading "$VISUAL_DOT" "$title")
        MONITOR_INSPECT_LINES+=("$heading")

        if [ ! -f "${DIAG_WORK}/${name}.done" ]; then
            MONITOR_INSPECT_LINES+=("    ${CYAN}${VISUAL_WAIT} pending${NC}")
            MONITOR_INSPECT_LINES+=("")
            continue
        fi
        rc=""
        if [ -f "${DIAG_WORK}/${name}.rc" ]; then
            IFS= read -r rc < "${DIAG_WORK}/${name}.rc" || true
        fi
        if [ "$rc" != "0" ]; then
            error=$(status_error_message "${rc:-1}" "$name" "$DIAG_WORK")
            local max_error=$((term_width - 7))
            if [ "$max_error" -lt 1 ]; then
                max_error=1
            fi
            if [ "${#error}" -gt "$max_error" ]; then
                if [ "$max_error" -gt 1 ]; then
                    error="${error:0:$((max_error - 1))}~"
                else
                    error="~"
                fi
            fi
            MONITOR_INSPECT_LINES+=("    ${RED}${VISUAL_OFF} ${error}${NC}")
            MONITOR_INSPECT_LINES+=("")
            continue
        fi

        raw_lines=()
        filename="${DIAG_WORK}/${name}.raw"
        if [ -f "$filename" ]; then
            while IFS= read -r line || [ -n "$line" ]; do
                line=${line%$'\r'}
                if [ "${#line}" -gt "$max_len" ]; then
                    line="${line:0:$((max_len - 1))}~"
                fi
                raw_lines+=("$line")
            done < "$filename"
        fi
        if [ "${#raw_lines[@]}" -eq 0 ]; then
            MONITOR_INSPECT_LINES+=("    ${GRAY}(no output)${NC}")
        else
            for line in "${raw_lines[@]}"; do
                MONITOR_INSPECT_LINES+=("    ${line}")
            done
        fi
        MONITOR_INSPECT_LINES+=("")
    done
}

monitor_render_inspect() {
    local scroll=$1
    local term_width term_height page lines_count max_scroll pos end footer
    term_width=$(visual_term_width)
    term_height=$(visual_term_height)
    monitor_build_inspect_lines
    lines_count=${#MONITOR_INSPECT_LINES[@]}
    page=$((term_height - 5))
    if [ "$page" -lt 1 ]; then
        page=1
    fi
    max_scroll=$((lines_count - page))
    if [ "$max_scroll" -lt 0 ]; then
        max_scroll=0
    fi
    MONITOR_INSPECT_MAX_SCROLL=$max_scroll
    if [ "$scroll" -gt "$max_scroll" ]; then
        scroll=$max_scroll
    fi
    if [ "$scroll" -lt 0 ]; then
        scroll=0
    fi

    printf '\033[H'
    visual_screen_title "Inspect" "${DIAG_DONE_COUNT}/${DIAG_TOTAL} hosts"
    printf '%s%s\n' "$HOP_CLEAR" "$(visual_rule)"
    pos=$scroll
    end=$((scroll + page))
    while [ "$pos" -lt "$end" ] && [ "$pos" -lt "$lines_count" ]; do
        printf '%s%s\n' "$HOP_CLEAR" "${MONITOR_INSPECT_LINES[$pos]}"
        pos=$((pos + 1))
    done
    printf '%s%s\n' "$HOP_CLEAR" "$(visual_rule)"
    local footer_full="↑↓ Scroll · R Re-run · Esc Overview"
    local footer_progress="$footer_full"
    if [ "$DIAG_DONE_COUNT" -lt "$DIAG_TOTAL" ]; then
        footer_progress="${footer_progress} · ${DIAG_DONE_COUNT}/${DIAG_TOTAL} done"
    fi
    local footer_small="↑↓ · R Re-run · Esc Back"
    local footer_max=$((term_width - 2))
    if [ "$footer_max" -lt 1 ]; then
        footer_max=1
    fi
    if [ "${#footer_progress}" -le "$footer_max" ]; then
        footer=$footer_progress
    elif [ "${#footer_full}" -le "$footer_max" ]; then
        footer=$footer_full
    elif [ "${#footer_small}" -le "$footer_max" ]; then
        footer=$footer_small
    else
        footer=$(visual_fit_text "↑↓ · R · Esc Back" "$footer_max")
    fi
    printf '%s%s%s%s\n' "$HOP_CLEAR" "$GRAY" "$footer" "$NC"
    printf '\033[J'
}

monitor_render_history() {
    local scroll=$1
    local idx=$2
    local name=${SCRIPT_NAMES[$idx]}
    local term_width term_height page lines_count max_scroll pos end footer history_row
    MONITOR_HISTORY_LINES=()
    while IFS= read -r history_row; do
        MONITOR_HISTORY_LINES+=("$history_row")
    done < <(status_history_print "$name" 50)
    term_width=$(visual_term_width)
    term_height=$(visual_term_height)
    lines_count=${#MONITOR_HISTORY_LINES[@]}
    page=$((term_height - 5))
    if [ "$page" -lt 1 ]; then
        page=1
    fi
    max_scroll=$((lines_count - page))
    if [ "$max_scroll" -lt 0 ]; then
        max_scroll=0
    fi
    MONITOR_HISTORY_MAX_SCROLL=$max_scroll
    if [ "$scroll" -gt "$max_scroll" ]; then
        scroll=$max_scroll
    fi
    if [ "$scroll" -lt 0 ]; then
        scroll=0
    fi

    printf '\033[H'
    printf '%s' "$HOP_CLEAR"
    visual_screen_title "History" "${name} · latest 50 samples"
    printf '%s%s\n' "$HOP_CLEAR" "$(visual_rule)"
    pos=$scroll
    end=$((scroll + page))
    while [ "$pos" -lt "$end" ] && [ "$pos" -lt "$lines_count" ]; do
        printf '%s%s\n' "$HOP_CLEAR" "${MONITOR_HISTORY_LINES[$pos]}"
        pos=$((pos + 1))
    done
    printf '%s%s\n' "$HOP_CLEAR" "$(visual_rule)"
    local footer_full="↑↓ Scroll · R Reload · Esc Back"
    local footer_small="↑↓ · R Reload · Esc Back"
    local footer_max=$((term_width - 2))
    if [ "$footer_max" -lt 1 ]; then
        footer_max=1
    fi
    if [ "${#footer_full}" -le "$footer_max" ]; then
        footer=$footer_full
    elif [ "${#footer_small}" -le "$footer_max" ]; then
        footer=$footer_small
    else
        footer=$(visual_fit_text "↑↓ · R · Esc Back" "$footer_max")
    fi
    printf '%s%s%s%s\n' "$HOP_CLEAR" "$GRAY" "$footer" "$NC"
    printf '\033[J'
}

monitor_render_screen() {
    local view=$1 selected=$2 interval=$3 total=$4 notice=${5:-} notice_color=${6:-} paused=${7:-0}
    local idx=$((selected - 1))
    local mark_count=${#MONITOR_MARKED[@]}
    local term_width notice_max footer
    term_width=$(visual_term_width)
    notice_max=$((term_width - 2))
    if [ "$notice_max" -lt 1 ]; then
        notice_max=1
    fi
    if [ -n "$notice" ] && [ "${#notice}" -gt "$notice_max" ]; then
        if [ "$notice_max" -gt 1 ]; then
            notice="${notice:0:$((notice_max - 1))}~"
        else
            notice="~"
        fi
    fi
    printf '\033[H'
    if [ "$view" = "overview" ]; then
        status_print_header "$(date +%H:%M:%S)" "$interval"
        printf '%s%s\n' "$HOP_CLEAR" "$(visual_rule)"
        status_render_overview_rows "$selected" ${MONITOR_MARKED[@]+"${MONITOR_MARKED[@]}"}
        if [ -n "$notice" ]; then
            printf '%s%s%s%s\n' "$HOP_CLEAR" "$notice_color" "$notice" "$NC"
        fi
        printf '%s%s\n' "$HOP_CLEAR" "$(visual_rule)"
        local pause_label="P Pause"
        if [ "$paused" -eq 1 ]; then
            pause_label="P Resume"
        fi
        local footer_full="↑↓ Move · Space Mark · I Inspect(${mark_count}) · Enter Details · H History · ${pause_label} · C Connect · R Refresh · Esc Quit"
        local footer_mid="↑↓ · Space · I Inspect(${mark_count}) · Enter Details · H History · ${pause_label} · C · R · Esc Quit"
        local footer_small="Space · I Inspect(${mark_count}) · Enter Details · H · ${pause_label} · C · R · Esc Quit"
        if [ "${#footer_full}" -le "$notice_max" ]; then
            footer=$footer_full
        elif [ "${#footer_mid}" -le "$notice_max" ]; then
            footer=$footer_mid
        elif [ "${#footer_small}" -le "$notice_max" ]; then
            footer=$footer_small
        else
            footer=$(visual_fit_text "Space · I Inspect · Enter Details · Esc Quit" "$notice_max")
        fi
        printf '%s%s%s%s\n' "$HOP_CLEAR" "$GRAY" "$footer" "$NC"
    else
        status_render_detail "$idx" "$(date +%H:%M:%S)" "$interval"
        if [ -n "$notice" ]; then
            printf '%s%s%s%s\n' "$HOP_CLEAR" "$notice_color" "$notice" "$NC"
        fi
        printf '%s%s\n' "$HOP_CLEAR" "$(visual_rule)"
        local pause_label="P Pause"
        if [ "$paused" -eq 1 ]; then
            pause_label="P Resume"
        fi
        local footer_full="←→ Switch · H History · ${pause_label} · C Connect · R Refresh · A Diagnose · Esc Overview"
        local footer_mid="←→ Switch · H History · ${pause_label} · C · R · A Diagnose · Esc Overview"
        local footer_small="H History · ${pause_label} · C · R · A Diagnose · Esc Overview"
        if [ "${#footer_full}" -le "$notice_max" ]; then
            footer=$footer_full
        elif [ "${#footer_mid}" -le "$notice_max" ]; then
            footer=$footer_mid
        elif [ "${#footer_small}" -le "$notice_max" ]; then
            footer=$footer_small
        else
            footer=$(visual_fit_text "←→ · C · R · A · Esc Back" "$notice_max")
        fi
        printf '%s%s%s%s\n' "$HOP_CLEAR" "$GRAY" "$footer" "$NC"
    fi
    printf '\033[J'
}

monitor_move_selection() {
    local direction=$1 selected=$2 total=$3
    case "$direction" in
        UP)
            if [ "$selected" -gt 1 ]; then
                printf '%s' "$((selected - 1))"
            else
                printf '%s' "$total"
            fi
            ;;
        DOWN)
            if [ "$selected" -lt "$total" ]; then
                printf '%s' "$((selected + 1))"
            else
                printf '1'
            fi
            ;;
        TOP) printf '1' ;;
        BOTTOM) printf '%s' "$total" ;;
    esac
}

monitor_scripts() {
    local interval="${HOP_MONITOR_INTERVAL}" filter="" arg
    while [ $# -gt 0 ]; do
        arg=$1
        case "$arg" in
            -h | --help)
                show_monitor_help
                return 0
                ;;
            --interval)
                if [ $# -lt 2 ]; then
                    die "--interval requires a value (run 'hop monitor --help')"
                fi
                interval=$2
                shift
                ;;
            --interval=*)
                interval=${arg#--interval=}
                ;;
            -*)
                die "Unknown option for monitor: ${arg} (run 'hop monitor --help')"
                ;;
            *)
                if [ -n "$filter" ]; then
                    die "Usage: hop monitor [--interval N] [name|index]"
                fi
                filter=$arg
                ;;
        esac
        shift
    done
    case "$interval" in
        '' | *[!0-9]*) die "Invalid interval: ${interval} (expected positive integer seconds)" ;;
    esac
    if [ "$interval" -lt 1 ] || [ "$interval" -gt 3600 ]; then
        die "Invalid interval: ${interval} (valid range: 1-3600 seconds)"
    fi

    load_script_names
    local total=${#SCRIPT_NAMES[@]}
    if [ "$total" -eq 0 ]; then
        die "No SSH scripts found (directory: ${SCRIPTS_DIR})"
    fi

    local selected=1
    local view="overview"
    if [ -n "$filter" ]; then
        resolve_script "$filter"
        local idx
        if ! idx=$(status_find_index "$RESOLVED_NAME"); then
            die "Script not found: ssh-${RESOLVED_NAME}"
        fi
        selected=$((idx + 1))
        view="detail"
    fi

    if [ ! -t 0 ] || [ ! -t 1 ]; then
        die "hop monitor requires an interactive terminal (use 'hop status' for one-shot output)"
    fi

    visual_scroll_past_prompt_marks
    status_create_work
    local original_stty=""
    original_stty=$(stty -g 2> /dev/null || true)

    _hop_monitor_restore_terminal() {
        trap - WINCH
        status_async_cancel
        diag_cancel
        if [ -n "$original_stty" ]; then
            stty "$original_stty" 2> /dev/null || true
        fi
        if [ -t 1 ]; then
            printf '\033[?25h'
        fi
    }

    _hop_monitor_interrupt() {
        _hop_monitor_restore_terminal
        printf '\033[H\033[J'
        exit 130
    }

    _hop_monitor_connect() {
        local connect_idx=$1
        local name=${SCRIPT_NAMES[$connect_idx]}
        local script_file="${SCRIPTS_DIR}/ssh-${name}"
        local recent_error=""
        if [ ! -x "$script_file" ]; then
            log_error "Script is not executable: ${script_file}"
            return 1
        fi
        if ! prefs_record_recent "$name"; then
            recent_error=$PREFS_ERROR
        fi
        _hop_monitor_restore_terminal
        printf '\033[H\033[J'
        trap - INT TERM
        rm -rf -- "$STATUS_WORK"
        if [ -n "$recent_error" ]; then
            log_warning "Could not save recent connection: ${recent_error}"
        fi
        local rc=0
        connect_session "$name" || rc=$?
        exit "$rc"
    }

    trap _hop_monitor_interrupt INT TERM
    MONITOR_RESIZE_PENDING=0
    trap 'MONITOR_RESIZE_PENDING=1' WINCH
    printf '\033[?25l'
    printf '\033[H\033[J'
    status_async_start "$STATUS_WORK" "" 1

    MONITOR_MARKED=()
    local need_redraw=1 key choice inspect_scroll=0 ai_scroll=0 history_scroll=0 history_return_view="overview"
    local notice="" notice_color="" ai_idx=0 paused=0
    local refresh_ticks=0 last_term_width
    last_term_width=$(visual_term_width)
    while true; do
        local current_term_width
        current_term_width=$(visual_term_width)
        if [ "$MONITOR_RESIZE_PENDING" -eq 1 ] || [ "$current_term_width" != "$last_term_width" ]; then
            MONITOR_RESIZE_PENDING=0
            last_term_width=$current_term_width
            printf '\033[2J\033[H'
            need_redraw=1
        fi
        if [ "$view" = "inspect" ]; then
            if diag_is_running; then
                diag_poll
                if [ "$DIAG_CHANGED" -gt 0 ]; then
                    need_redraw=1
                fi
            fi
        elif status_async_is_running; then
            status_async_poll "$STATUS_WORK"
            if [ "$STATUS_ASYNC_CHANGED" -gt 0 ]; then
                need_redraw=1
            fi
        fi

        if [ "$need_redraw" -eq 1 ]; then
            if [ "$view" = "inspect" ]; then
                monitor_render_inspect "$inspect_scroll"
            elif [ "$view" = "history" ]; then
                monitor_render_history "$history_scroll" "$((selected - 1))"
            elif [ "$view" = "ai" ]; then
                ai_diagnose_render "$ai_scroll"
            else
                monitor_render_screen "$view" "$selected" "$interval" "$total" "$notice" "$notice_color" "$paused"
            fi
            need_redraw=0
            notice=""
            notice_color=""
        fi

        # Read in one-second slices so terminal resizes are noticed promptly
        # even when the terminal does not deliver SIGWINCH during read.
        key=$(read_key 1)

        if [ "$view" = "ai" ]; then
            case "$key" in
                TIMEOUT) ;;
                UP)
                    if [ "$ai_scroll" -gt 0 ]; then
                        ai_scroll=$((ai_scroll - 1))
                        need_redraw=1
                    fi
                    ;;
                DOWN)
                    if [ "$ai_scroll" -lt "$AI_DIAG_MAX_SCROLL" ]; then
                        ai_scroll=$((ai_scroll + 1))
                        need_redraw=1
                    fi
                    ;;
                TOP)
                    ai_scroll=0
                    need_redraw=1
                    ;;
                BOTTOM)
                    ai_scroll=$AI_DIAG_MAX_SCROLL
                    need_redraw=1
                    ;;
                CHAR:r | CHAR:R)
                    ai_idx=$((selected - 1))
                    ai_scroll=0
                    ai_diagnose_begin "$ai_idx"
                    ai_diagnose_render 0
                    if ai_diagnose_fetch "$ai_idx"; then
                        AI_DIAG_STATE="done"
                    else
                        AI_DIAG_STATE="error"
                    fi
                    need_redraw=1
                    ;;
                ESC)
                    view="detail"
                    status_async_start "$STATUS_WORK" "" 0
                    need_redraw=1
                    ;;
                QUIT)
                    _hop_monitor_restore_terminal
                    printf '\033[H\033[J'
                    trap - INT TERM
                    return 0
                    ;;
            esac
            continue
        fi

        if [ "$view" = "history" ]; then
            case "$key" in
                TIMEOUT) ;;
                UP)
                    if [ "$history_scroll" -gt 0 ]; then
                        history_scroll=$((history_scroll - 1))
                        need_redraw=1
                    fi
                    ;;
                DOWN)
                    if [ "$history_scroll" -lt "$MONITOR_HISTORY_MAX_SCROLL" ]; then
                        history_scroll=$((history_scroll + 1))
                        need_redraw=1
                    fi
                    ;;
                TOP)
                    history_scroll=0
                    need_redraw=1
                    ;;
                BOTTOM)
                    history_scroll=$MONITOR_HISTORY_MAX_SCROLL
                    need_redraw=1
                    ;;
                CHAR:r | CHAR:R)
                    need_redraw=1
                    ;;
                ESC | CHAR:h | CHAR:H)
                    view=$history_return_view
                    history_scroll=0
                    status_async_start "$STATUS_WORK" "" 0
                    need_redraw=1
                    ;;
                QUIT)
                    _hop_monitor_restore_terminal
                    printf '\033[H\033[J'
                    trap - INT TERM
                    return 0
                    ;;
            esac
            continue
        fi

        if [ "$view" = "inspect" ]; then
            case "$key" in
                TIMEOUT) ;;
                UP)
                    if [ "$inspect_scroll" -gt 0 ]; then
                        inspect_scroll=$((inspect_scroll - 1))
                        need_redraw=1
                    fi
                    ;;
                DOWN)
                    if [ "$inspect_scroll" -lt "$MONITOR_INSPECT_MAX_SCROLL" ]; then
                        inspect_scroll=$((inspect_scroll + 1))
                        need_redraw=1
                    fi
                    ;;
                TOP)
                    inspect_scroll=0
                    need_redraw=1
                    ;;
                BOTTOM)
                    inspect_scroll=$MONITOR_INSPECT_MAX_SCROLL
                    need_redraw=1
                    ;;
                CHAR:r | CHAR:R)
                    diag_cancel
                    if diag_start "${STATUS_WORK}/diag" ${MONITOR_MARKED[@]+"${MONITOR_MARKED[@]}"}; then
                        inspect_scroll=0
                    else
                        view="overview"
                        notice="Inspect failed: ${DIAG_ERROR}"
                        notice_color="$RED"
                        status_async_start "$STATUS_WORK" "" 0
                    fi
                    need_redraw=1
                    ;;
                ESC)
                    diag_cancel
                    view="overview"
                    inspect_scroll=0
                    status_async_start "$STATUS_WORK" "" 0
                    need_redraw=1
                    ;;
                QUIT)
                    _hop_monitor_restore_terminal
                    printf '\033[H\033[J'
                    trap - INT TERM
                    return 0
                    ;;
            esac
            continue
        fi

        case "$key" in
            TIMEOUT)
                if [ "$paused" -eq 0 ] && ! status_async_is_running; then
                    refresh_ticks=$((refresh_ticks + 1))
                    if [ "$refresh_ticks" -ge "$interval" ]; then
                        refresh_ticks=0
                        status_async_start "$STATUS_WORK" "" 0
                    fi
                fi
                ;;
            CHAR:p | CHAR:P)
                if [ "$paused" -eq 1 ]; then
                    paused=0
                    refresh_ticks=0
                    notice="Automatic refresh resumed"
                    notice_color="$CYAN"
                else
                    paused=1
                    notice="Automatic refresh paused · press R to refresh now"
                    notice_color="$YELLOW"
                fi
                need_redraw=1
                ;;
            CHAR:h | CHAR:H)
                history_return_view=$view
                history_scroll=0
                status_async_cancel
                view="history"
                need_redraw=1
                ;;
            CHAR:r | CHAR:R)
                status_async_cancel
                refresh_ticks=0
                status_async_start "$STATUS_WORK" "" 0
                ;;
            'CHAR: ')
                if [ "$view" = "overview" ]; then
                    monitor_toggle_marked "$((selected - 1))"
                    need_redraw=1
                fi
                ;;
            CHAR:i | CHAR:I)
                if [ "$view" = "overview" ]; then
                    if [ "${#MONITOR_MARKED[@]}" -eq 0 ]; then
                        notice="Mark hosts with Space before inspecting"
                        notice_color="$YELLOW"
                    else
                        status_async_cancel
                        if diag_start "${STATUS_WORK}/diag" ${MONITOR_MARKED[@]+"${MONITOR_MARKED[@]}"}; then
                            view="inspect"
                            inspect_scroll=0
                        else
                            notice="Inspect failed: ${DIAG_ERROR}"
                            notice_color="$RED"
                            status_async_start "$STATUS_WORK" "" 0
                        fi
                    fi
                    need_redraw=1
                fi
                ;;
            UP)
                selected=$(monitor_move_selection UP "$selected" "$total")
                need_redraw=1
                ;;
            DOWN)
                selected=$(monitor_move_selection DOWN "$selected" "$total")
                need_redraw=1
                ;;
            LEFT)
                if [ "$view" = "detail" ]; then
                    selected=$(monitor_move_selection UP "$selected" "$total")
                    need_redraw=1
                fi
                ;;
            RIGHT)
                if [ "$view" = "detail" ]; then
                    selected=$(monitor_move_selection DOWN "$selected" "$total")
                    need_redraw=1
                fi
                ;;
            TOP)
                selected=1
                need_redraw=1
                ;;
            BOTTOM)
                selected=$total
                need_redraw=1
                ;;
            ENTER | TAB | CHAR:l | CHAR:L)
                if [ "$view" = "overview" ]; then
                    view="detail"
                else
                    view="overview"
                fi
                need_redraw=1
                ;;
            ESC)
                if [ "$view" = "detail" ]; then
                    view="overview"
                    need_redraw=1
                else
                    _hop_monitor_restore_terminal
                    printf '\033[H\033[J'
                    trap - INT TERM
                    return 0
                fi
                ;;
            QUIT)
                _hop_monitor_restore_terminal
                printf '\033[H\033[J'
                trap - INT TERM
                return 0
                ;;
            CHAR:c | CHAR:C)
                _hop_monitor_connect "$((selected - 1))" || true
                ;;
            CHAR:a | CHAR:A)
                if [ "$view" = "detail" ]; then
                    ai_idx=$((selected - 1))
                    if [ "${STAT_STATUS[$ai_idx]:-offline}" = "pending" ]; then
                        notice="Server status is still loading; try again"
                        notice_color="$YELLOW"
                        need_redraw=1
                    else
                        status_async_cancel
                        ai_scroll=0
                        view="ai"
                        ai_diagnose_begin "$ai_idx"
                        ai_diagnose_render 0
                        if ai_diagnose_fetch "$ai_idx"; then
                            AI_DIAG_STATE="done"
                        else
                            AI_DIAG_STATE="error"
                        fi
                        need_redraw=1
                    fi
                fi
                ;;
            CHAR:*)
                choice=${key#CHAR:}
                if [[ "$choice" =~ ^[0-9]+$ ]] && [ "$choice" -ge 1 ] && [ "$choice" -le "$total" ]; then
                    selected=$choice
                    view="detail"
                    need_redraw=1
                fi
                ;;
        esac
    done
}
