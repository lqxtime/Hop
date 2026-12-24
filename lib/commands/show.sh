#!/bin/bash
# hop - show command
# Prints a script's content, masking literal send arguments by default.

set -euo pipefail

show_show_help() {
    cat << 'EOF'
Usage: hop show <index|name> [--reveal]

Show an SSH connection script. Literal send arguments (inline passwords)
from legacy scripts are masked by default.

Options:
  --reveal         Show raw content without masking
  -h, --help       Show this help
EOF
}

# Replace the literal in send "..." with *** while keeping send "$password\r"
# and send "yes\r" untouched. Covers legacy scripts with inline passwords.
mask_script() {
    awk '
        /^[[:space:]]*send "\$password\\r"/ { print; next }
        /^[[:space:]]*send "yes\\r"/       { print; next }
        /^[[:space:]]*send "/ {
            sub(/send ".*/, "send \"***\"")
            print; next
        }
        { print }
    ' "$1"
}

show_script() {
    if [[ "${1:-}" == "-h" || "${1:-}" == "--help" ]]; then
        show_show_help
        return 0
    fi
    if [ $# -lt 1 ] || [ $# -gt 2 ]; then
        die "Usage: hop show <index|name> [--reveal]"
    fi

    local input=$1
    local reveal=0
    if [ $# -eq 2 ]; then
        [ "$2" = "--reveal" ] || die "Unknown option: $2 (only --reveal is supported)"
        reveal=1
    fi

    resolve_script "$input"
    local name=$RESOLVED_NAME
    local script_file="${SCRIPTS_DIR}/ssh-${name}"

    echo ""
    log_info "Script: ssh-${name}"
    echo ""

    if [ "$reveal" -eq 1 ]; then
        if ! cat -- "$script_file"; then
            die "Failed to read script: ${script_file}"
        fi
        echo ""
        log_warning "Warning: legacy scripts embed a plaintext password; --reveal prints it as-is"
    else
        if ! mask_script "$script_file"; then
            die "Failed to read script: ${script_file}"
        fi
        echo ""
        echo -e "  ${GRAY}${ICON_LIST} Literal send arguments are masked; add --reveal to see the raw file${NC}"
    fi
}
