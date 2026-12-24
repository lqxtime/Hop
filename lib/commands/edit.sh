#!/bin/bash
# hop - edit command
# Opens a script in $EDITOR (default nano).

set -euo pipefail

show_edit_help() {
    cat << 'EOF'
Usage: hop edit <index|name>

Edit an SSH connection script in $EDITOR (default: nano).

Options:
  -h, --help       Show this help
EOF
}

edit_script() {
    if [[ "${1:-}" == "-h" || "${1:-}" == "--help" ]]; then
        show_edit_help
        return 0
    fi
    if [ $# -ne 1 ]; then
        die "Usage: hop edit <index|name>"
    fi

    resolve_script "$1"
    local name=$RESOLVED_NAME
    local script_file="${SCRIPTS_DIR}/ssh-${name}"

    local editor_str="${EDITOR:-nano}"
    # Deliberately split on whitespace so values like EDITOR="code -w" work.
    # shellcheck disable=SC2206
    local editor_cmd=($editor_str)
    if [ "${#editor_cmd[@]}" -eq 0 ] || ! command -v "${editor_cmd[0]}" > /dev/null 2>&1; then
        die "Editor not found: ${editor_str} (set it via the EDITOR environment variable)"
    fi

    log_warning "Editing ssh-${name} (editor: ${editor_cmd[*]})"
    local rc=0
    "${editor_cmd[@]}" "$script_file" || rc=$?
    if [ "$rc" -ne 0 ]; then
        die "Editor exited with status ${rc}; check whether ssh-${name} was modified"
    fi
    log_success "Edited: ${script_file}"
}
