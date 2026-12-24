#!/bin/bash
# hop - list command
# Lists ssh-* scripts numbered in the same order show/edit/delete use.

set -euo pipefail

show_list_help() {
    cat << 'EOF'
Usage: hop list

List all SSH connection scripts. Indexes work with show / edit / delete.

Options:
  -h, --help       Show this help
EOF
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

    echo ""
    log_info "SSH Scripts (${#SCRIPT_NAMES[@]})"
    echo ""

    if [ "${#SCRIPT_NAMES[@]}" -eq 0 ]; then
        echo -e "  ${GRAY}${ICON_EMPTY} No ssh-* scripts in ${SCRIPTS_DIR}${NC}"
        echo ""
        return 0
    fi

    local i
    for i in "${!SCRIPT_NAMES[@]}"; do
        echo -e "  ${CYAN}${ICON_ARROW}${NC} $((i + 1)). ssh-${SCRIPT_NAMES[$i]}"
    done
    echo ""
    echo -e "  ${GRAY}${ICON_LIST} Total: ${#SCRIPT_NAMES[@]} script(s)${NC}"
}
