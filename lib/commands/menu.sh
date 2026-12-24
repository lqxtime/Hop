#!/bin/bash
# hop - interactive main menu
# Mole-style TUI shown when `hop` runs without arguments on a terminal.

set -euo pipefail

show_menu_banner() {
    cat << EOF
${GREEN} _${NC}
${GREEN}| |__   ___  _ __${NC}
${GREEN}| '_ \ / _ \| '_ \\${NC}    ${BLUE}github.com/lqxtime/hop${NC}
${GREEN}| | | | (_) | |_) |${NC}
${GREEN}|_| |_|\___/| .__/${NC}    ${GREEN}${HOP_TAGLINE}${NC}
${GREEN}            |_|${NC}

EOF
}

# Read one key press and print a token: UP, DOWN, TOP, BOTTOM, ENTER, MORE,
# VERSION, QUIT, CHAR:<c> or OTHER. Bash 3.2 rejects fractional read timeouts,
# so the escape-sequence tail waits a full second.
read_key() {
    local key="" rest="" sequence="" read_status=0

    if IFS= read -r -s -n 1 key; then
        read_status=0
    else
        read_status=$?
    fi
    [[ $read_status -ne 0 ]] && {
        echo "QUIT"
        return 0
    }

    if [[ "$key" == $'\x1b' ]]; then
        if ! IFS= read -r -s -n 1 -t 1 rest 2> /dev/null; then
            echo "QUIT"
            return 0
        fi
        if [[ "$rest" == "[" || "$rest" == "O" ]]; then
            if ! IFS= read -r -s -n 1 -t 1 sequence 2> /dev/null; then
                echo "OTHER"
                return 0
            fi
            case "$sequence" in
                A) echo "UP" ;;
                B) echo "DOWN" ;;
                H) echo "TOP" ;;
                F) echo "BOTTOM" ;;
                *) echo "OTHER" ;;
            esac
        else
            echo "OTHER"
        fi
        return 0
    fi

    case "$key" in
        $'\n' | $'\r' | '') echo "ENTER" ;;
        j | J) echo "DOWN" ;;
        k | K) echo "UP" ;;
        m | M) echo "MORE" ;;
        v | V) echo "VERSION" ;;
        q | Q | $'\x03') echo "QUIT" ;;
        [[:print:]]) echo "CHAR:$key" ;;
        *) echo "OTHER" ;;
    esac
}

# Format one numbered menu row: selected rows get a cyan arrow prefix.
show_menu_row() {
    local number=$1
    local name=$2
    local description=$3
    local selected=$4

    if [[ "$selected" == "$number" ]]; then
        printf '\r\033[2K%s%s %d. %-10s%s  %s\n' "$CYAN" "$ICON_ARROW" "$number" "$name" "$NC" "$description"
    else
        printf '\r\033[2K  %d. %-10s  %s\n' "$number" "$name" "$description"
    fi
}

# Print one script picker row with host and comment metadata.
# Usage: show_script_picker_row <number> <name> <selected> <name_width>
show_script_picker_row() {
    local number=$1
    local name=$2
    local selected=$3
    local name_width=$4
    local label="ssh-${name}"
    local summary
    summary=$(script_summary "${SCRIPTS_DIR}/${label}")

    if [ "$selected" = "$number" ]; then
        printf '\r\033[2K%s%s %d. %-*s%s  %s\n' "$CYAN" "$ICON_ARROW" "$number" "$name_width" "$label" "$NC" "$summary"
    else
        printf '\r\033[2K  %d. %-*s  %s\n' "$number" "$name_width" "$label" "$summary"
    fi
}

show_main_menu() {
    local selected=$1
    local line

    printf '\033[H'
    show_menu_banner | while IFS= read -r line || [[ -n "$line" ]]; do
        printf '\r\033[2K%s\n' "$line"
    done

    printf '\r\033[2K\n'
    show_menu_row 1 "Create" "Create a new connection script" "$selected"
    show_menu_row 2 "List" "List scripts and connect" "$selected"
    show_menu_row 3 "Show" "Show script content" "$selected"
    show_menu_row 4 "Edit" "Edit a script" "$selected"
    show_menu_row 5 "Delete" "Delete a script and its stored credential" "$selected"
    printf '\r\033[2K\n'
    if [[ -t 0 ]]; then
        printf '\r\033[2K%s\n' "${GRAY}↑↓  |  Enter  |  M More  |  V Version  |  Q Quit${NC}"
        printf '\r\033[2K\n'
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

    local selected=1 key i choice
    local name_width
    name_width=$(script_label_width)
    while true; do
        printf '\033[H'
        printf '\r\033[2K\n'
        printf '\r\033[2K%s\n' "${BLUE}SSH Scripts (${total})${NC}"
        printf '\r\033[2K\n'
        for i in "${!SCRIPT_NAMES[@]}"; do
            show_script_picker_row "$((i + 1))" "${SCRIPT_NAMES[$i]}" "$selected" "$name_width"
        done
        printf '\r\033[2K\n'
        printf '\r\033[2K%s\n' "${GRAY}↑↓  |  Enter  |  Q Back${NC}"
        printf '\033[J'

        key=$(read_key)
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
                MENU_SELECTED_NAME=${SCRIPT_NAMES[$((selected - 1))]}
                return 0
                ;;
            CHAR:*)
                choice=${key#CHAR:}
                if [[ "$choice" =~ ^[0-9]+$ ]] && [ "$choice" -ge 1 ] && [ "$choice" -le "$total" ]; then
                    MENU_SELECTED_NAME=${SCRIPT_NAMES[$((choice - 1))]}
                    return 0
                fi
                ;;
            QUIT) return 1 ;;
        esac
    done
}

# Prompt for the create fields, then hand off to create_script.
menu_create_flow() {
    local name="" user="" server="" comment=""

    printf '\n'
    log_info "Create SSH Script"
    printf '\n'

    if ! read -r -p "Script name: " name; then
        return 1
    fi
    is_valid_name "$name" || {
        log_error "Invalid script name: ${name} (must start with a letter or digit; only letters, digits, . _ - allowed)"
        return 1
    }

    if ! read -r -p "User: " user; then
        return 1
    fi
    is_valid_user "$user" || {
        log_error "Invalid user name: ${user} (only letters, digits, . _ - allowed)"
        return 1
    }

    if ! read -r -p "Host: " server; then
        return 1
    fi
    is_valid_host "$server" || {
        log_error "Invalid host: ${server} (hostname or IPv4 only, must not start with -)"
        return 1
    }

    if ! read -r -p "Comment (optional): " comment; then
        return 1
    fi

    create_script "$name" "$user" "$server" "$comment"
}

interactive_main_menu() {
    local original_stty=""
    if [[ -t 0 ]]; then
        original_stty=$(stty -g 2> /dev/null || true)
    fi
    local current_option=1
    local first_draw=true

    _hop_menu_restore_terminal() {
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
                menu_create_flow || rc=$?
                _hop_menu_exit "$rc"
                ;;
            2)
                _hop_menu_begin_command
                list_scripts
                _hop_menu_exit 0
                ;;
            3)
                if menu_select_script; then
                    _hop_menu_begin_command
                    show_script "$MENU_SELECTED_NAME" || rc=$?
                    _hop_menu_exit "$rc"
                fi
                ;;
            4)
                if menu_select_script; then
                    _hop_menu_begin_command
                    edit_script "$MENU_SELECTED_NAME" || rc=$?
                    _hop_menu_exit "$rc"
                fi
                ;;
            5)
                if menu_select_script; then
                    _hop_menu_begin_command
                    delete_script "$MENU_SELECTED_NAME" || rc=$?
                    _hop_menu_exit "$rc"
                fi
                ;;
        esac
    }

    trap _hop_menu_interrupt INT TERM
    if [[ -t 1 ]]; then
        printf '\033[?25l'
    fi

    while true; do
        if [[ "$first_draw" == "true" ]]; then
            show_main_menu "$current_option"
            first_draw=false
        fi

        local key
        key=$(read_key)
        first_draw=true

        case "$key" in
            UP)
                if [ "$current_option" -gt 1 ]; then
                    current_option=$((current_option - 1))
                fi
                ;;
            DOWN)
                if [ "$current_option" -lt 5 ]; then
                    current_option=$((current_option + 1))
                fi
                ;;
            TOP) current_option=1 ;;
            BOTTOM) current_option=5 ;;
            ENTER) _hop_menu_launch "$current_option" ;;
            CHAR:1 | CHAR:2 | CHAR:3 | CHAR:4 | CHAR:5)
                _hop_menu_launch "${key#CHAR:}"
                ;;
            MORE)
                _hop_menu_begin_command
                show_help
                _hop_menu_exit 0
                ;;
            VERSION)
                _hop_menu_begin_command
                show_version
                _hop_menu_exit 0
                ;;
            QUIT) _hop_menu_exit 0 ;;
        esac
    done
}
