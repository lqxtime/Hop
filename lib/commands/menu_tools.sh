#!/bin/bash
# hop - Quick Connect and Tunnel Manager Flows
# Interactive quick-connect prompt opened from the Connect action palette and
# the full-screen tunnel controls for profiles with saved forwards.

set -euo pipefail

menu_pause() {
    local _unused=""
    printf '\nPress Enter to return...'
    IFS= read -r _unused || true
    printf '\n'
}

menu_tunnel_manager() {
    local preselect=${1:-}
    if [[ ! -t 0 || ! -t 1 ]]; then
        log_error "Tunnel controls require an interactive terminal"
        return 1
    fi
    visual_scroll_past_prompt_marks
    local original_stty=""
    original_stty=$(stty -g 2> /dev/null || true)
    local selected=1 key notice="" need_render=1 last_width current_width
    local total=0 selected_name="$preselect"
    local -a names=() summaries=() forwards=()

    _hop_tunnel_restore() {
        trap - WINCH
        if [ -n "$original_stty" ]; then
            stty "$original_stty" 2> /dev/null || true
        fi
        printf '\033[?25h'
    }
    _hop_tunnel_interrupt() {
        _hop_tunnel_restore
        printf '\033[H\033[J'
        exit 130
    }

    _hop_tunnel_reload() {
        local i name summary first_forward
        load_script_names
        names=()
        summaries=()
        forwards=()
        for i in "${!SCRIPT_NAMES[@]}"; do
            name=${SCRIPT_NAMES[$i]}
            if tunnel_profile_has_forwards "$name"; then
                profile_load_from_script "${SCRIPTS_DIR}/ssh-${name}"
                first_forward=""
                if [ "${#PROFILE_FORWARD_LOCAL[@]}" -gt 0 ]; then
                    first_forward=${PROFILE_FORWARD_LOCAL[0]}
                elif [ "${#PROFILE_FORWARD_REMOTE[@]}" -gt 0 ]; then
                    first_forward=${PROFILE_FORWARD_REMOTE[0]}
                elif [ "${#PROFILE_FORWARD_DYNAMIC[@]}" -gt 0 ]; then
                    first_forward=${PROFILE_FORWARD_DYNAMIC[0]}
                fi
                names+=("$name")
                summaries+=("$(script_summary "${SCRIPTS_DIR}/ssh-${name}")")
                forwards+=("$first_forward")
            fi
        done
        total=${#names[@]}
        if [ -n "$selected_name" ]; then
            for i in "${!names[@]}"; do
                if [ "${names[$i]}" = "$selected_name" ]; then
                    selected=$((i + 1))
                fi
            done
        fi
        if [ "$selected" -gt "$total" ]; then
            selected=$total
        fi
        if [ "$selected" -lt 1 ]; then
            selected=1
        fi
    }

    _hop_tunnel_render() {
        local term_width term_height budget max_visible start_row end_row pos idx name
        local summary forward pid state_text state_color marker name_color running=0
        term_width=$(visual_term_width)
        term_height=$(visual_term_height)
        budget=$((term_width - 1))
        if [ "$budget" -lt 1 ]; then
            budget=1
        fi
        for name in ${names[@]+"${names[@]}"}; do
            if tunnel_running_pid "$name"; then
                running=$((running + 1))
            fi
        done

        printf '\033[H'
        visual_screen_title "Tunnel controls" "${running} running · ${total} profiles"
        printf '%s%s\n' "$HOP_CLEAR" "$(visual_rule)"
        if [ -n "$notice" ]; then
            printf '%s  %s%s%s\n' "$HOP_CLEAR" "$YELLOW" "$(visual_fit_text "$notice" "$((budget - 2))")" "$NC"
        else
            printf '%s  %sTunnels reuse each profile'\''s saved port forwards.%s\n' "$HOP_CLEAR" "$GRAY" "$NC"
        fi

        max_visible=$((term_height - 6))
        if [ "$max_visible" -lt 1 ]; then
            max_visible=1
        fi
        start_row=1
        if [ "$total" -gt "$max_visible" ]; then
            start_row=$((selected - max_visible / 2))
            if [ "$start_row" -lt 1 ]; then
                start_row=1
            fi
            local max_start=$((total - max_visible + 1))
            if [ "$start_row" -gt "$max_start" ]; then
                start_row=$max_start
            fi
        fi
        end_row=$((start_row + max_visible - 1))
        if [ "$end_row" -gt "$total" ]; then
            end_row=$total
        fi

        pos=$start_row
        while [ "$pos" -le "$end_row" ]; do
            idx=$((pos - 1))
            name=${names[$idx]}
            summary=${summaries[$idx]}
            forward=${forwards[$idx]}
            pid=""
            if tunnel_running_pid "$name"; then
                pid=$TUNNEL_RUNNING_PID
                state_text="running"
                state_color=$GREEN
            else
                state_text="stopped"
                state_color=$GRAY
            fi
            if [ "$pos" -eq "$selected" ]; then
                marker="${CYAN}${VISUAL_CARET}${NC} "
                name_color="${BOLD}${CYAN}"
            else
                marker="  "
                name_color="${BOLD}"
            fi
            printf '%s%s%*d. %s%-*s%s  %s%-7s%s' "$HOP_CLEAR" "$marker" \
                "${#total}" "$pos" "$name_color" 14 "$(visual_fit_text "$name" 14)" "$NC" \
                "$state_color" "$state_text" "$NC"
            if [ -n "$pid" ]; then
                printf '  %spid %s%s' "$GRAY" "$pid" "$NC"
            elif [ -n "$forward" ]; then
                local forward_width=$((budget - 38))
                if [ "$forward_width" -lt 1 ]; then
                    forward_width=1
                fi
                printf '  %s%s%s' "$GRAY" "$(visual_fit_text "$forward" "$forward_width")" "$NC"
            fi
            if [ -n "$summary" ] && [ "$budget" -ge 70 ]; then
                local summary_width=$((budget - 50))
                if [ "$summary_width" -lt 1 ]; then
                    summary_width=1
                fi
                printf '  %s%s%s' "$GRAY" "$(visual_fit_text "$summary" "$summary_width")" "$NC"
            fi
            printf '\n'
            pos=$((pos + 1))
        done

        printf '%s%s\n' "$HOP_CLEAR" "$(visual_rule)"
        local footer footer_full footer_compact
        footer_full="Enter Start/Stop · R Restart · I Status · L Logs · Esc Back"
        footer_compact="Enter Toggle · R Restart · I Status · L Logs · Esc"
        if [ "${#footer_full}" -le "$budget" ]; then
            footer=$footer_full
        elif [ "${#footer_compact}" -le "$budget" ]; then
            footer=$footer_compact
        else
            footer=$(visual_fit_text "Enter · R · I · L · Esc" "$budget")
        fi
        printf '%s%s%s%s\n' "$HOP_CLEAR" "$GRAY" "$footer" "$NC"
        printf '\033[J'
    }

    trap _hop_tunnel_interrupt INT TERM
    trap 'MENU_TUNNEL_RESIZE_PENDING=1' WINCH
    MENU_TUNNEL_RESIZE_PENDING=0
    _hop_tunnel_reload
    if [ "$total" -eq 0 ]; then
        _hop_tunnel_restore
        visual_screen_header "Tunnel controls" "0 profiles"
        log_info "No profiles have saved port forwards"
        printf '  Add one from the Connect picker (Ctrl+K Actions -> Port forwards) or:\n'
        printf '  hop forward <name> --add-local 8080:127.0.0.1:80\n'
        menu_pause
        trap - INT TERM
        return 2
    fi
    printf '\033[?25l'
    last_width=$(visual_term_width)

    while true; do
        if [ "$need_render" -eq 1 ]; then
            _hop_tunnel_render
            notice=""
            need_render=0
            last_width=$(visual_term_width)
        fi
        key=$(read_key 1)
        current_width=$(visual_term_width)
        if [ "${MENU_TUNNEL_RESIZE_PENDING:-0}" -eq 1 ] || [ "$current_width" != "$last_width" ]; then
            MENU_TUNNEL_RESIZE_PENDING=0
            last_width=$current_width
            printf '\033[2J\033[H'
            need_render=1
            if [ "$key" = "TIMEOUT" ]; then
                continue
            fi
        elif [ "$key" = "TIMEOUT" ]; then
            continue
        fi
        need_render=1
        local action=""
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
            BOTTOM) selected=$total ;;
            ENTER)
                selected_name=${names[$((selected - 1))]}
                if tunnel_running_pid "$selected_name"; then
                    action="stop"
                else
                    action="start"
                fi
                ;;
            CHAR:r | CHAR:R) action="restart" ;;
            CHAR:s | CHAR:S) action="start" ;;
            CHAR:x | CHAR:X) action="stop" ;;
            CHAR:i | CHAR:I) action="status" ;;
            CHAR:l | CHAR:L) action="logs" ;;
            ESC | QUIT)
                _hop_tunnel_restore
                printf '\033[H\033[J'
                trap - INT TERM
                return 0
                ;;
        esac
        if [ -n "$action" ]; then
            selected_name=${names[$((selected - 1))]}
            _hop_tunnel_restore
            trap - INT TERM
            printf '\033[H\033[J'
            visual_screen_header "Tunnel ${action}" "$selected_name"
            local rc=0
            ( tunnel_command "$action" "$selected_name" ) || rc=$?
            menu_pause
            trap _hop_tunnel_interrupt INT TERM
            trap 'MENU_TUNNEL_RESIZE_PENDING=1' WINCH
            MENU_TUNNEL_RESIZE_PENDING=0
            _hop_tunnel_reload
            if [ "$total" -eq 0 ]; then
                _hop_tunnel_restore
                printf '\033[H\033[J'
                trap - INT TERM
                return 0
            fi
            printf '\033[?25l'
            last_width=$(visual_term_width)
            need_render=1
        fi
    done
}

menu_quick_flow() {
    local input target idx name rc=0 i auth detail line
    local -a args=()
    if [[ ! -t 0 || ! -t 1 ]]; then
        log_error "Quick connect requires an interactive terminal"
        return 1
    fi
    if [ -e "$QUICK_HISTORY_FILE" ] && { [ ! -f "$QUICK_HISTORY_FILE" ] || [ ! -r "$QUICK_HISTORY_FILE" ]; }; then
        visual_screen_header "Quick connect" "history error"
        log_error "Cannot read quick history: ${QUICK_HISTORY_FILE}"
        return 1
    fi
    quick_history_load

    visual_screen_header "Quick connect" "one-off session"
    if [ "${#QUICK_HISTORY_TARGETS[@]}" -gt 0 ]; then
        visual_menu_section "Recent targets"
        local shown=0
        for i in "${!QUICK_HISTORY_TARGETS[@]}"; do
            if [ "$shown" -ge 10 ]; then
                printf '    %s… %d more (hop quick --history)%s\n' "$GRAY" "$(( ${#QUICK_HISTORY_TARGETS[@]} - shown ))" "$NC"
                break
            fi
            detail=${QUICK_HISTORY_AUTHS[$i]}
            if [ -n "${QUICK_HISTORY_IDENTITIES[$i]}" ]; then
                detail="${detail}, ${QUICK_HISTORY_IDENTITIES[$i]}"
            fi
            if [ -n "${QUICK_HISTORY_PROXIES[$i]}" ]; then
                detail="${detail}, jump ${QUICK_HISTORY_PROXIES[$i]}"
            fi
            line=$(visual_fit_text "${QUICK_HISTORY_TARGETS[$i]}" 34)
            printf '  %s%2d.%s %-34s  %s%s%s\n' "$CYAN" "$((i + 1))" "$NC" "$line" "$GRAY" "$detail" "$NC"
            shown=$((shown + 1))
        done
        printf '\n'
    fi
    printf 'Target (user@host[:port] or number), p NUMBER promote, blank cancel: '
    input=""
    IFS= read -r input || input=""
    input="${input#"${input%%[![:space:]]*}"}"
    input="${input%"${input##*[![:space:]]}"}"
    if [ -z "$input" ]; then
        return 2
    fi

    if [[ "$input" =~ ^[pP][[:space:]]+[0-9]+$ ]]; then
        idx=${input##*[[:space:]]}
        printf 'New profile name: '
        name=""
        IFS= read -r name || name=""
        if [ -z "$name" ]; then
            return 2
        fi
        ( quick_history_promote "$idx" "$name" ) || rc=$?
        menu_pause
        return 2
    fi

    if [[ "$input" =~ ^[0-9]+$ ]]; then
        idx=$((10#$input - 1))
        if [ "$idx" -lt 0 ] || [ "$idx" -ge "${#QUICK_HISTORY_TARGETS[@]}" ]; then
            log_error "Invalid history index: ${input}"
            menu_pause
            return 2
        fi
        target=${QUICK_HISTORY_TARGETS[$idx]}
        auth=${QUICK_HISTORY_AUTHS[$idx]}
        args=("$target" --auth "$auth")
        if [ -n "${QUICK_HISTORY_IDENTITIES[$idx]}" ]; then
            args+=(--identity "${QUICK_HISTORY_IDENTITIES[$idx]}")
        fi
        if [ -n "${QUICK_HISTORY_CERTS[$idx]}" ]; then
            args+=(--certificate "${QUICK_HISTORY_CERTS[$idx]}")
        fi
        if [ -n "${QUICK_HISTORY_PROXIES[$idx]}" ]; then
            args+=(--proxy-jump "${QUICK_HISTORY_PROXIES[$idx]}")
        fi
        if [ -n "${QUICK_HISTORY_TIMEOUTS[$idx]}" ]; then
            args+=(--connect-timeout "${QUICK_HISTORY_TIMEOUTS[$idx]}")
        fi
        if [ -n "${QUICK_HISTORY_KEEPALIVES[$idx]}" ]; then
            args+=(--keepalive "${QUICK_HISTORY_KEEPALIVES[$idx]}")
        fi
    else
        args=("$input")
    fi

    printf '\nConnecting: %s\n' "${args[0]}"
    rc=0
    ( quick_connect ${args[@]+"${args[@]}"} ) || rc=$?
    if [ "$rc" -ne 0 ]; then
        log_warning "Quick connection exited with status ${rc}"
        menu_pause
    fi
    return 2
}
