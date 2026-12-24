#!/bin/bash
# hop - list command
# Lists ssh-* scripts numbered in the same order show/edit/delete use.
# On a terminal the list is an interactive connect picker.

set -euo pipefail

show_list_help() {
    cat << 'EOF'
Usage: hop list

List SSH connection scripts. On a terminal, select a script with the arrow
keys and press Enter to connect; number keys connect directly. Piped output
prints a plain list. Indexes work with show / edit / delete.

Options:
  -h, --help       Show this help
EOF
}

# Full-screen picker: choose a script and replace this process with it so ssh
# gets the terminal directly. Expects SCRIPT_NAMES loaded.
interactive_connect_list() {
    local total=$1
    local selected=1 key i choice
    local name_width
    name_width=$(script_label_width)
    local original_stty=""
    original_stty=$(stty -g 2> /dev/null || true)

    _hop_connect_restore() {
        if [ -n "$original_stty" ]; then
            stty "$original_stty" 2> /dev/null || true
        fi
        printf '\033[?25h'
    }

    _hop_connect_interrupt() {
        _hop_connect_restore
        exit 130
    }

    trap _hop_connect_interrupt INT TERM
    printf '\033[?25l'

    while true; do
        printf '\033[H'
        printf '\r\033[2K\n'
        printf '\r\033[2K%s\n' "${BLUE}SSH Scripts (${total})${NC}"
        printf '\r\033[2K\n'
        for i in "${!SCRIPT_NAMES[@]}"; do
            show_script_picker_row "$((i + 1))" "${SCRIPT_NAMES[$i]}" "$selected" "$name_width"
        done
        printf '\r\033[2K\n'
        printf '\r\033[2K%s\n' "${GRAY}↑↓  |  Enter Connect  |  Q Quit${NC}"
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
            ENTER) break ;;
            CHAR:*)
                choice=${key#CHAR:}
                if [[ "$choice" =~ ^[0-9]+$ ]] && [ "$choice" -ge 1 ] && [ "$choice" -le "$total" ]; then
                    selected=$choice
                    break
                fi
                ;;
            QUIT)
                _hop_connect_restore
                printf '\033[H\033[J'
                return 0
                ;;
        esac
    done

    local name=${SCRIPT_NAMES[$((selected - 1))]}
    local script_file="${SCRIPTS_DIR}/ssh-${name}"

    _hop_connect_restore
    printf '\033[H\033[J'
    trap - INT TERM

    if [ ! -x "$script_file" ]; then
        log_error "Script is not executable: ${script_file}"
        return 1
    fi
    exec "$script_file"
}

list_scripts() {
    if [[ "${1:-}" == "-h" || "${1:-}" == "--help" ]]; then
        show_list_help
        return 0
    fi
    if [ $# -gt 0 ]; then
        die "list takes no arguments: $* (run 'hop list --help' for usage)"
    fi
    [ -d "$SCRIPTS_DIR" ] || die "Scripts directory not found: ${SCRIPTS_DIR}"

    load_script_names

    if [ "${#SCRIPT_NAMES[@]}" -eq 0 ]; then
        echo ""
        log_info "SSH Scripts (0)"
        echo ""
        echo -e "  ${GRAY}${ICON_EMPTY} No ssh-* scripts in ${SCRIPTS_DIR}${NC}"
        echo ""
        return 0
    fi

    if [[ -t 0 && -t 1 ]]; then
        interactive_connect_list "${#SCRIPT_NAMES[@]}"
        return 0
    fi

    echo ""
    log_info "SSH Scripts (${#SCRIPT_NAMES[@]})"
    echo ""

    local i
    local name_width
    name_width=$(script_label_width)
    for i in "${!SCRIPT_NAMES[@]}"; do
        local label="ssh-${SCRIPT_NAMES[$i]}"
        local summary
        summary=$(script_summary "${SCRIPTS_DIR}/${label}")
        printf '  %s%s%s %d. %-*s' "$CYAN" "$ICON_ARROW" "$NC" "$((i + 1))" "$name_width" "$label"
        if [ -n "$summary" ]; then
            printf '  %s' "$summary"
        fi
        printf '\n'
    done
    echo ""
    echo -e "  ${GRAY}${ICON_LIST} Total: ${#SCRIPT_NAMES[@]} script(s)${NC}"
}
