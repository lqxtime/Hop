#!/bin/bash
# hop - list command
# Lists ssh-* scripts numbered in the same order edit/delete use.
# On a terminal the list is an interactive connect picker.

set -euo pipefail

show_list_help() {
    cat << 'EOF'
Usage: hop list

List SSH connection scripts. On a terminal, select a script with the arrow
keys and press Enter to connect; type to filter by name, host or note, press
Tab to pin/unpin favorites, or press / to search including numeric text.
Number keys connect directly by original index when not searching, and Esc
returns. Piped output prints a plain list. Indexes work with edit / delete.

Options:
  -h, --help       Show this help
EOF
}

# Full-screen picker: choose a script and replace this process with it so ssh
# gets the terminal directly. Expects SCRIPT_NAMES loaded.
interactive_connect_list() {
    if ! script_picker_run "Connect"; then
        return 0
    fi

    local name=$PICKER_SELECTED_NAME
    local script_file="${SCRIPTS_DIR}/ssh-${name}"
    if [ ! -x "$script_file" ]; then
        log_error "Script is not executable: ${script_file}"
        return 1
    fi
    if ! prefs_record_recent "$name"; then
        log_warning "Could not save recent connection: ${PREFS_ERROR}"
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
        local label="${SCRIPT_NAMES[$i]}"
        local summary
        summary=$(script_summary "${SCRIPTS_DIR}/ssh-${label}")
        printf '  %s%s%s %d. %-*s' "$CYAN" "$VISUAL_CARET" "$NC" "$((i + 1))" "$name_width" "$label"
        if [ -n "$summary" ]; then
            printf '  %s' "$summary"
        fi
        printf '\n'
    done
    echo ""
    echo -e "  ${GRAY}${ICON_LIST} Total: ${#SCRIPT_NAMES[@]} script(s)${NC}"
}
