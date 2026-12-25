#!/bin/bash
# hop - interactive main menu
# Mole-style TUI shown when `hop` runs without arguments on a terminal.

set -euo pipefail

show_menu_banner() {
    local term_width budget
    term_width=$(visual_term_width)
    budget=$((term_width - 1))
    if [ "$budget" -lt 1 ]; then
        budget=1
    fi

    local -a logo_plain=(
        " _"
        "| |__   ___  _ __"
        "| '_ \\ / _ \\| '_ \\"
        "| | | | (_) | |_) |"
        "|_| |_|\\___/| .__/"
        "            |_|"
    )
    local github="github.com/lqxtime/hop"
    local tagline="$HOP_TAGLINE"
    local version="v${HOP_VERSION}"
    local -a right_plain=("" "" "$github" "$tagline" "$version" "")
    local -a right_colored=("" "" "${BLUE}${github}${NC}" "$tagline" "${GRAY}${version}${NC}" "")

    local logo_width=0 line i right_width=0
    for line in "${logo_plain[@]}"; do
        if [ "${#line}" -gt "$logo_width" ]; then
            logo_width=${#line}
        fi
    done
    for line in "${right_plain[@]}"; do
        if [ "${#line}" -gt "$right_width" ]; then
            right_width=${#line}
        fi
    done

    local show_right=0
    if [ $((logo_width + 6 + right_width)) -le "$budget" ]; then
        show_right=1
    fi
    i=0
    for line in "${logo_plain[@]}"; do
        if [ "$show_right" -eq 1 ]; then
            printf '%s%s%s' "$HOP_CLEAR" "$GREEN" "$line"
            printf '%s%s' "$NC" "$(printf '%*s' $((logo_width - ${#line} + 3)) '')"
            printf '%s%s%s' "$GRAY" "│" "$NC"
            if [ -n "${right_plain[$i]}" ]; then
                printf '  %s%s%s' "${right_colored[$i]}" "" "$NC"
            fi
            printf '\n'
        else
            local fitted
            fitted=$(visual_fit_text "$line" "$budget")
            printf '%s%s%s%s\n' "$HOP_CLEAR" "$GREEN" "$fitted" "$NC"
        fi
        i=$((i + 1))
    done
    printf '%s\n' "$HOP_CLEAR"
}

# Format one numbered menu row: selected rows get a cyan caret and accent.
show_menu_row() {
    local number=$1
    local name=$2
    local description=$3
    local selected=$4
    local term_width budget desc_display marker number_text name_color desc_color name_display
    term_width=$(visual_term_width)
    budget=$((term_width - 1))
    if [ "$budget" -lt 1 ]; then
        budget=1
    fi
    desc_display=$(visual_fit_text "$description" "$((budget - 17))")
    name_display=$(printf '%-10s' "$name")

    if [[ "$selected" == "$number" ]]; then
        marker="${CYAN}${VISUAL_CARET}${NC} "
        number_text="${CYAN}${number}.${NC}"
        name_color="${BOLD}${CYAN}"
        desc_color=""
    else
        marker="  "
        number_text="${GRAY}${number}.${NC}"
        name_color="${BOLD}"
        desc_color="$GRAY"
    fi
    printf '%s%s%s %s%s  %s%s%s\n' "$HOP_CLEAR" "$marker" "$number_text" \
        "$name_color" "$name_display" "$desc_color" "$desc_display" "$NC"
}

show_main_menu() {
    local selected=$1
    local line term_width budget footer

    term_width=$(visual_term_width)
    budget=$((term_width - 1))
    if [ "$budget" -lt 1 ]; then
        budget=1
    fi

    printf '\033[H'
    show_menu_banner

    show_menu_row 1 "Link" "Connect to a saved server" "$selected"
    show_menu_row 2 "Quick" "One-off connection without saving a profile" "$selected"
    show_menu_row 3 "Add" "Add a server with SSH settings" "$selected"
    show_menu_row 4 "Monitor" "Live server status dashboard" "$selected"
    show_menu_row 5 "Logs" "Browse session logs" "$selected"
    show_menu_row 6 "Edit" "Edit or remove a saved server" "$selected"
    show_menu_row 7 "Tools" "Keys, tunnels, bundles, doctor, and AI explain" "$selected"
    show_menu_row 8 "Settings" "Configure monitoring, recording, AI, and thresholds" "$selected"
    printf '%s\n' "$HOP_CLEAR"
    if [[ -t 0 ]]; then
        footer="↑↓ Move · Enter Select · M Help · Esc Quit"
        if [ "${#footer}" -gt "$budget" ]; then
            footer="↑↓ · Enter · M · Esc Quit"
        fi
        footer=$(visual_fit_text "$footer" "$budget")
        printf '%s%s%s%s\n' "$HOP_CLEAR" "$GRAY" "$footer" "$NC"
    fi
    printf '\033[J'
}

# Arrow-key picker over SCRIPT_NAMES / ssh-* files; sets MENU_SELECTED_NAME.
menu_select_script() {
    load_script_names
    local total=${#SCRIPT_NAMES[@]}
    if [ "$total" -eq 0 ]; then
        printf '\r\033[2K\n'
        log_warning "No SSH scripts found (directory: ${SCRIPTS_DIR})"
        return 1
    fi
    PICKER_ACTIONS_ENABLED=0
    PICKER_SORT_MODE=""
    if ! script_picker_run "Select"; then
        return 1
    fi
    MENU_SELECTED_NAME=$PICKER_SELECTED_NAME
    return 0
}

interactive_main_menu() {
    local original_stty=""
    if [[ -t 0 ]]; then
        original_stty=$(stty -g 2> /dev/null || true)
    fi
    local current_option=1
    local first_draw=true

    if [[ -t 1 ]]; then
        visual_scroll_past_prompt_marks
    fi

    _hop_menu_restore_terminal() {
        trap - WINCH
        if [[ -n "$original_stty" ]]; then
            stty "$original_stty" 2> /dev/null || true
        fi
        if [[ -t 1 ]]; then
            printf '\033[?25h'
        fi
    }

    _hop_menu_exit() {
        _hop_menu_restore_terminal
        exit "${1:-0}"
    }

    _hop_menu_interrupt() {
        _hop_menu_restore_terminal
        exit 130
    }

    _hop_menu_begin_command() {
        _hop_menu_restore_terminal
        trap - INT TERM
        printf '\033[H\033[J'
    }

    _hop_menu_launch() {
        local choice=$1
        local rc=0
        case "$choice" in
            1)
                _hop_menu_begin_command
                list_scripts || rc=$?
                if [ "$rc" -ne 0 ]; then
                    _hop_menu_exit "$rc"
                fi
                return 0
                ;;
            2)
                _hop_menu_begin_command
                menu_quick_flow || rc=$?
                if [ "$rc" -ne 2 ]; then
                    _hop_menu_exit "$rc"
                fi
                return 0
                ;;
            3)
                _hop_menu_begin_command
                menu_add_flow || rc=$?
                if [ "$rc" -eq 2 ]; then
                    return 0
                fi
                _hop_menu_exit "$rc"
                ;;
            4)
                _hop_menu_begin_command
                monitor_scripts || rc=$?
                if [ "$rc" -ne 0 ]; then
                    _hop_menu_exit "$rc"
                fi
                return 0
                ;;
            5)
                _hop_menu_begin_command
                logs_scripts || rc=$?
                if [ "$rc" -ne 0 ]; then
                    _hop_menu_exit "$rc"
                fi
                return 0
                ;;
            6)
                if menu_select_script; then
                    _hop_menu_begin_command
                    menu_edit_flow "$MENU_SELECTED_NAME" || rc=$?
                    if [ "$rc" -eq 2 ]; then
                        return 0
                    fi
                    _hop_menu_exit "$rc"
                fi
                return 0
                ;;
            7)
                _hop_menu_begin_command
                menu_tools_flow || rc=$?
                if [ "$rc" -ne 0 ]; then
                    _hop_menu_exit "$rc"
                fi
                return 0
                ;;
            8)
                _hop_menu_begin_command
                menu_settings_flow || rc=$?
                if [ "$rc" -eq 2 ]; then
                    return 0
                fi
                if [ "$rc" -ne 0 ]; then
                    _hop_menu_exit "$rc"
                fi
                return 0
                ;;
        esac
    }

    local last_term_width current_term_width
    last_term_width=$(visual_term_width)
    HOP_MENU_RESIZE_PENDING=0
    while true; do
        trap _hop_menu_interrupt INT TERM
        trap 'HOP_MENU_RESIZE_PENDING=1' WINCH
        if [[ "$first_draw" == "true" ]]; then
            if [[ -t 1 ]]; then
                printf '\033[?25l'
            fi
            show_main_menu "$current_option"
            first_draw=false
            last_term_width=$(visual_term_width)
        fi

        local key
        key=$(read_key 1)
        current_term_width=$(visual_term_width)
        if [ "${HOP_MENU_RESIZE_PENDING:-0}" -eq 1 ] || [ "$current_term_width" != "$last_term_width" ]; then
            HOP_MENU_RESIZE_PENDING=0
            last_term_width=$current_term_width
            printf '\033[2J\033[H'
            show_main_menu "$current_option"
            if [ "$key" = "TIMEOUT" ]; then
                continue
            fi
        elif [ "$key" = "TIMEOUT" ]; then
            continue
        fi
        first_draw=true

        case "$key" in
            UP)
                if [ "$current_option" -gt 1 ]; then
                    current_option=$((current_option - 1))
                fi
                ;;
            DOWN)
                if [ "$current_option" -lt 8 ]; then
                    current_option=$((current_option + 1))
                fi
                ;;
            TOP) current_option=1 ;;
            BOTTOM) current_option=8 ;;
            ENTER) _hop_menu_launch "$current_option" ;;
            CHAR:1 | CHAR:2 | CHAR:3 | CHAR:4 | CHAR:5 | CHAR:6 | CHAR:7 | CHAR:8)
                _hop_menu_launch "${key#CHAR:}"
                ;;
            MORE)
                _hop_menu_begin_command
                show_help
                _hop_menu_exit 0
                ;;
            ESC | QUIT) _hop_menu_exit 0 ;;
        esac
    done
}
