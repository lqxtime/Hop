#!/bin/bash
# hop - Tunnel Manager and Shared Menu Prompts
# Full-screen tunnel controls opened from the Link picker action palette, plus
# the prompt pause shared by interactive operation flows.

set -euo pipefail

menu_pause() {
    local _unused=""
    printf '\nPress Enter to return...'
    IFS= read -r _unused || true
    printf '\n'
}

MENU_TOOLS_SECTIONS=(
    "Execute" "Execute"
    "Server" "Server" "Server"
    "Network"
    "Data & diagnostics" "Data & diagnostics" "Data & diagnostics"
)
MENU_TOOLS_NAMES=(
    "Run" "Batch"
    "Key deploy" "Key check" "Clone"
    "Tunnels"
    "Bundles" "Doctor" "AI explain"
)
MENU_TOOLS_DESCS=(
    "Execute a shell command on a saved server"
    "Run one command across selected servers"
    "Install your public key on a server"
    "Verify public-key login"
    "Duplicate a profile and its credential"
    "Start, stop, and inspect background tunnels"
    "Export or import an encrypted profile archive"
    "Check environment and server profiles"
    "Explain a session log or failed test"
)

menu_tools_render() {
    local selected=$1
    local term_width budget footer footer_full footer_compact i section prev_section
    term_width=$(visual_term_width)
    budget=$((term_width - 1))
    if [ "$budget" -lt 1 ]; then
        budget=1
    fi

    printf '\033[H'
    visual_screen_title "Tools" "Operations"
    printf '%s%s\n' "$HOP_CLEAR" "$(visual_rule)"
    prev_section=""
    for i in "${!MENU_TOOLS_NAMES[@]}"; do
        section=${MENU_TOOLS_SECTIONS[$i]}
        if [ "$section" != "$prev_section" ]; then
            visual_menu_section "$section"
            prev_section=$section
        fi
        show_menu_row "$((i + 1))" "${MENU_TOOLS_NAMES[$i]}" "${MENU_TOOLS_DESCS[$i]}" "$selected"
    done
    printf '%s\n' "$HOP_CLEAR"
    footer_full="↑↓ Move · Enter Run · 1-9 Select · Esc Back"
    footer_compact="↑↓ · Enter Run · Esc Back"
    if [ "${#footer_full}" -le "$budget" ]; then
        footer=$footer_full
    elif [ "${#footer_compact}" -le "$budget" ]; then
        footer=$footer_compact
    else
        footer=$(visual_fit_text "↑↓ · Enter · Esc" "$budget")
    fi
    printf '%s%s%s%s\n' "$HOP_CLEAR" "$GRAY" "$footer" "$NC"
    printf '\033[J'
}

menu_tools_flow() {
    if [[ ! -t 0 || ! -t 1 ]]; then
        log_error "Tools menu requires an interactive terminal"
        return 1
    fi
    visual_scroll_past_prompt_marks
    local original_stty=""
    original_stty=$(stty -g 2> /dev/null || true)
    local selected=1 key need_render=1 last_width current_width menu_rc=0 action_rc=0

    _hop_menu_tools_restore() {
        trap - WINCH
        if [ -n "$original_stty" ]; then
            stty "$original_stty" 2> /dev/null || true
        fi
        printf '\033[?25h'
    }
    _hop_menu_tools_interrupt() {
        _hop_menu_tools_restore
        printf '\033[H\033[J'
        exit 130
    }
    trap _hop_menu_tools_interrupt INT TERM
    trap 'MENU_TOOLS_RESIZE_PENDING=1' WINCH
    MENU_TOOLS_RESIZE_PENDING=0
    printf '\033[?25l'
    last_width=$(visual_term_width)

    while true; do
        if [ "$need_render" -eq 1 ]; then
            menu_tools_render "$selected"
            need_render=0
            last_width=$(visual_term_width)
        fi
        key=$(read_key 1)
        current_width=$(visual_term_width)
        if [ "${MENU_TOOLS_RESIZE_PENDING:-0}" -eq 1 ] || [ "$current_width" != "$last_width" ]; then
            MENU_TOOLS_RESIZE_PENDING=0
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
        local launch=0
        case "$key" in
            UP)
                if [ "$selected" -gt 1 ]; then
                    selected=$((selected - 1))
                fi
                ;;
            DOWN)
                if [ "$selected" -lt "${#MENU_TOOLS_NAMES[@]}" ]; then
                    selected=$((selected + 1))
                fi
                ;;
            TOP) selected=1 ;;
            BOTTOM) selected=${#MENU_TOOLS_NAMES[@]} ;;
            ENTER) launch=1 ;;
            CHAR:1 | CHAR:2 | CHAR:3 | CHAR:4 | CHAR:5 | CHAR:6 | CHAR:7 | CHAR:8 | CHAR:9)
                selected=$((10#${key#CHAR:}))
                launch=1
                ;;
            ESC | QUIT)
                menu_rc=0
                break
                ;;
        esac
        if [ "$launch" -eq 1 ]; then
            _hop_menu_tools_restore
            trap - INT TERM
            printf '\033[H\033[J'
            action_rc=0
            menu_tools_dispatch "$selected" || action_rc=$?
            if [ "$action_rc" -ne 2 ]; then
                menu_pause
            fi
            trap _hop_menu_tools_interrupt INT TERM
            trap 'MENU_TOOLS_RESIZE_PENDING=1' WINCH
            MENU_TOOLS_RESIZE_PENDING=0
            printf '\033[?25l'
            last_width=$(visual_term_width)
            need_render=1
        fi
    done

    _hop_menu_tools_restore
    printf '\033[H\033[J'
    trap - INT TERM
    return "$menu_rc"
}

menu_tools_dispatch() {
    case "$1" in
        1) menu_tools_run_flow ;;
        2) menu_tools_batch_flow ;;
        3) menu_tools_key_flow deploy ;;
        4) menu_tools_key_flow check ;;
        5) menu_tools_clone_flow ;;
        6) menu_tunnel_manager ;;
        7) menu_tools_bundles_flow ;;
        8) menu_tools_doctor_flow ;;
        9) menu_tools_ai_explain_flow ;;
        *) return 2 ;;
    esac
}

menu_tools_run_flow() {
    local name command rc=0
    if ! menu_select_script; then
        return 2
    fi
    name=$MENU_SELECTED_NAME
    visual_screen_header "Run command" "$name"
    printf 'Command to run on %s: ' "$name"
    command=""
    IFS= read -r command || command=""
    if [ -z "$command" ]; then
        return 2
    fi
    ( run_command "$name" -- "$command" ) || rc=$?
    return 0
}

menu_tools_key_flow() {
    local action=$1 name identity rc=0
    if ! menu_select_script; then
        return 2
    fi
    name=$MENU_SELECTED_NAME
    if [ "$action" = "deploy" ]; then
        visual_screen_header "Key deploy" "$name"
        printf 'Public key path (blank to use the profile key .pub): '
    else
        visual_screen_header "Key check" "$name"
        printf 'Private key path (blank to use profile or agent): '
    fi
    identity=""
    IFS= read -r identity || identity=""
    if [ "$action" = "deploy" ]; then
        if [ -n "$identity" ]; then
            ( key_command deploy "$name" --identity "$identity" ) || rc=$?
        else
            ( key_command deploy "$name" ) || rc=$?
        fi
    else
        if [ -n "$identity" ]; then
            ( key_command check "$name" --identity "$identity" ) || rc=$?
        else
            ( key_command check "$name" ) || rc=$?
        fi
    fi
    return 0
}

menu_tools_clone_flow() {
    local name new_name rc=0
    if ! menu_select_script; then
        return 2
    fi
    name=$MENU_SELECTED_NAME
    visual_screen_header "Clone profile" "$name"
    printf 'New profile name: '
    new_name=""
    IFS= read -r new_name || new_name=""
    if [ -z "$new_name" ]; then
        return 2
    fi
    ( clone_command "$name" "$new_name" ) || rc=$?
    return 0
}

menu_batch_is_marked() {
    local name=$1 item
    for item in ${MENU_BATCH_MARKED[@]+"${MENU_BATCH_MARKED[@]}"}; do
        if [ "$item" = "$name" ]; then
            return 0
        fi
    done
    return 1
}

menu_batch_render() {
    local selected=$1 notice=$2
    local term_width term_height budget total=$(( ${#MENU_BATCH_NAMES[@]} ))
    local max_visible start_row end_row pos idx name summary marked_text marker checked mark_color
    local name_color footer footer_full footer_compact notice_line right_text
    term_width=$(visual_term_width)
    term_height=$(visual_term_height)
    budget=$((term_width - 1))
    if [ "$budget" -lt 1 ]; then
        budget=1
    fi

    printf '\033[H'
    right_text="${#MENU_BATCH_MARKED[@]} marked · ${total} scripts"
    visual_screen_title "Batch command" "$right_text"
    printf '%s%s\n' "$HOP_CLEAR" "$(visual_rule)"
    if [ -n "$notice" ]; then
        notice_line=$(visual_fit_text "$notice" "$((budget - 2))")
        printf '%s  %s%s%s\n' "$HOP_CLEAR" "$YELLOW" "$notice_line" "$NC"
    else
        printf '%s  %sSelect hosts with Space, then press Enter to run a command.%s\n' \
            "$HOP_CLEAR" "$GRAY" "$NC"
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
        name=${MENU_BATCH_NAMES[$idx]}
        summary=${MENU_BATCH_SUMMARIES[$idx]}
        if menu_batch_is_marked "$name"; then
            checked="[x]"
            mark_color=$GREEN
        else
            checked="[ ]"
            mark_color=$GRAY
        fi
        if [ "$pos" -eq "$selected" ]; then
            marker="${CYAN}${VISUAL_CARET}${NC} "
            name_color="${BOLD}${CYAN}"
        else
            marker="  "
            name_color="${BOLD}"
        fi
        local desc_width=$((budget - 16 - ${#name}))
        if [ "$desc_width" -lt 1 ]; then
            desc_width=1
        fi
        marked_text=$(visual_fit_text "$summary" "$desc_width")
        printf '%s%s%s%s%s %s%-*s%s  %s%s%s\n' "$HOP_CLEAR" "$marker" "$mark_color" "$checked" "$NC" \
            "$name_color" "${#name}" "$name" "$NC" "$GRAY" "$marked_text" "$NC"
        pos=$((pos + 1))
    done

    printf '%s%s\n' "$HOP_CLEAR" "$(visual_rule)"
    footer_full="↑↓ Move · Space Mark · A All · N None · Enter Run · Esc Back"
    footer_compact="↑↓ · Space Mark · A All · Enter Run · Esc Back"
    if [ "${#footer_full}" -le "$budget" ]; then
        footer=$footer_full
    elif [ "${#footer_compact}" -le "$budget" ]; then
        footer=$footer_compact
    else
        footer=$(visual_fit_text "Space Mark · Enter Run · Esc" "$budget")
    fi
    printf '%s%s%s%s\n' "$HOP_CLEAR" "$GRAY" "$footer" "$NC"
    printf '\033[J'
}

menu_batch_select() {
    load_script_names
    if [ "${#SCRIPT_NAMES[@]}" -eq 0 ]; then
        visual_screen_header "Batch command" "0 scripts"
        log_warning "No SSH scripts found (directory: ${SCRIPTS_DIR})"
        return 2
    fi
    if [[ ! -t 0 || ! -t 1 ]]; then
        log_error "Batch host selection requires an interactive terminal"
        return 2
    fi
    visual_scroll_past_prompt_marks
    MENU_BATCH_NAMES=(${SCRIPT_NAMES[@]+"${SCRIPT_NAMES[@]}"})
    MENU_BATCH_SUMMARIES=()
    local i name
    for i in "${!MENU_BATCH_NAMES[@]}"; do
        name=${MENU_BATCH_NAMES[$i]}
        MENU_BATCH_SUMMARIES+=("$(script_summary "${SCRIPTS_DIR}/ssh-${name}")")
    done
    MENU_BATCH_MARKED=()

    local original_stty=""
    original_stty=$(stty -g 2> /dev/null || true)
    local selected=1 key notice="" need_render=1 last_width current_width result=1
    local total=${#MENU_BATCH_NAMES[@]}

    _hop_batch_restore() {
        trap - WINCH
        if [ -n "$original_stty" ]; then
            stty "$original_stty" 2> /dev/null || true
        fi
        printf '\033[?25h'
    }
    _hop_batch_interrupt() {
        _hop_batch_restore
        printf '\033[H\033[J'
        exit 130
    }
    trap _hop_batch_interrupt INT TERM
    trap 'MENU_BATCH_RESIZE_PENDING=1' WINCH
    MENU_BATCH_RESIZE_PENDING=0
    printf '\033[?25l'
    last_width=$(visual_term_width)

    while true; do
        if [ "$need_render" -eq 1 ]; then
            menu_batch_render "$selected" "$notice"
            notice=""
            need_render=0
            last_width=$(visual_term_width)
        fi
        key=$(read_key 1)
        current_width=$(visual_term_width)
        if [ "${MENU_BATCH_RESIZE_PENDING:-0}" -eq 1 ] || [ "$current_width" != "$last_width" ]; then
            MENU_BATCH_RESIZE_PENDING=0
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
            'CHAR: ')
                name=${MENU_BATCH_NAMES[$((selected - 1))]}
                local -a next=()
                local item
                if menu_batch_is_marked "$name"; then
                    for item in ${MENU_BATCH_MARKED[@]+"${MENU_BATCH_MARKED[@]}"}; do
                        if [ "$item" != "$name" ]; then
                            next+=("$item")
                        fi
                    done
                else
                    for item in ${MENU_BATCH_MARKED[@]+"${MENU_BATCH_MARKED[@]}"}; do
                        next+=("$item")
                    done
                    next+=("$name")
                fi
                MENU_BATCH_MARKED=(${next[@]+"${next[@]}"})
                ;;
            CHAR:a | CHAR:A)
                MENU_BATCH_MARKED=(${MENU_BATCH_NAMES[@]+"${MENU_BATCH_NAMES[@]}"})
                ;;
            CHAR:n | CHAR:N)
                MENU_BATCH_MARKED=()
                ;;
            ENTER)
                if [ "${#MENU_BATCH_MARKED[@]}" -eq 0 ]; then
                    notice="Mark at least one host with Space (or press A for all)"
                else
                    result=0
                    break
                fi
                ;;
            ESC)
                result=1
                break
                ;;
            QUIT)
                result=130
                break
                ;;
        esac
    done

    _hop_batch_restore
    printf '\033[H\033[J'
    trap - INT TERM
    return "$result"
}

menu_tools_batch_flow() {
    local rc=0 command timeout hosts="" name
    menu_batch_select || rc=$?
    if [ "$rc" -eq 2 ]; then
        return 0
    fi
    if [ "$rc" -ne 0 ]; then
        return 2
    fi
    for name in ${MENU_BATCH_MARKED[@]+"${MENU_BATCH_MARKED[@]}"}; do
        hosts="${hosts:+${hosts},}${name}"
    done
    visual_screen_header "Batch command" "${#MENU_BATCH_MARKED[@]} hosts"
    printf 'Hosts: %s\n\n' "$hosts"
    printf 'Command: '
    command=""
    IFS= read -r command || command=""
    if [ -z "$command" ]; then
        return 2
    fi
    printf 'Timeout seconds [30]: '
    timeout=""
    IFS= read -r timeout || timeout=""
    if [ -z "$timeout" ]; then
        timeout=30
    fi
    ( batch_command --hosts "$hosts" --timeout "$timeout" -- "$command" ) || rc=$?
    return 0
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
        printf '  Add one from the Link picker (Ctrl+K Actions -> Port forwards) or:\n'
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

menu_tools_bundles_flow() {
    local choice output selection import_confirm rc=0
    local -a export_args=()
    visual_screen_header "Bundles" "encrypted profiles"
    printf '  1. Export encrypted bundle\n'
    printf '  2. Import encrypted bundle\n\n'
    printf 'Choice (1-2, blank to cancel): '
    choice=""
    IFS= read -r choice || choice=""
    case "$choice" in
        1)
            printf 'Output file: '
            output=""
            IFS= read -r output || output=""
            if [ -z "$output" ]; then
                return 2
            fi
            printf 'Profiles (names/indices separated by commas, or all): '
            selection=""
            IFS= read -r selection || selection=""
            if [ -z "$selection" ]; then
                return 2
            fi
            if [ "$selection" = "all" ] || [ "$selection" = "ALL" ]; then
                export_args=(--all)
            else
                local -a parts=()
                local part
                IFS=',' read -r -a parts <<< "$selection"
                for part in "${parts[@]}"; do
                    part="${part#"${part%%[![:space:]]*}"}"
                    part="${part%"${part##*[![:space:]]}"}"
                    if [ -z "$part" ]; then
                        log_error "Profile list contains an empty entry"
                        return 0
                    fi
                    export_args+=("$part")
                done
            fi
            if [ -e "$output" ]; then
                printf 'Output file exists. Overwrite? (y/N): '
                local overwrite=""
                IFS= read -r overwrite || overwrite=""
                if [ "$overwrite" = "y" ] || [ "$overwrite" = "Y" ]; then
                    ( bundle_command export "$output" ${export_args[@]+"${export_args[@]}"} --force ) || rc=$?
                else
                    return 2
                fi
            else
                ( bundle_command export "$output" ${export_args[@]+"${export_args[@]}"} ) || rc=$?
            fi
            ;;
        2)
            printf 'Bundle file: '
            output=""
            IFS= read -r output || output=""
            if [ -z "$output" ]; then
                return 2
            fi
            printf 'Overwrite existing profiles if needed? (y/N): '
            import_confirm=""
            IFS= read -r import_confirm || import_confirm=""
            if [ "$import_confirm" = "y" ] || [ "$import_confirm" = "Y" ]; then
                ( bundle_command import "$output" --force ) || rc=$?
            else
                ( bundle_command import "$output" ) || rc=$?
            fi
            ;;
        *)
            return 2
            ;;
    esac
    return 0
}

menu_tools_doctor_flow() {
    local target rc=0
    visual_screen_header "Doctor" "environment & profiles"
    printf 'Profile name or index (blank for the full environment): '
    target=""
    IFS= read -r target || target=""
    if [ -n "$target" ]; then
        ( doctor_script "$target" ) || rc=$?
    else
        ( doctor_script ) || rc=$?
    fi
    return 0
}

menu_tools_ai_explain_flow() {
    local choice target rc=0
    visual_screen_header "AI explain" "logs & failed tests"
    printf '  1. Explain a session log\n'
    printf '  2. Explain a failed connection test\n\n'
    printf 'Choice (1-2, blank to cancel): '
    choice=""
    IFS= read -r choice || choice=""
    case "$choice" in
        1)
            printf 'Log id or index: '
            target=""
            IFS= read -r target || target=""
            if [ -z "$target" ]; then
                return 2
            fi
            ( ai_explain_command --log "$target" ) || rc=$?
            ;;
        2)
            printf 'Server name or index: '
            target=""
            IFS= read -r target || target=""
            if [ -z "$target" ]; then
                return 2
            fi
            ( ai_explain_command --test "$target" ) || rc=$?
            ;;
        *)
            return 2
            ;;
    esac
    return 0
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
