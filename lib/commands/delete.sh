#!/bin/bash
# hop - delete command
# Removes a script file and its stored credential.

set -euo pipefail

show_delete_help() {
    cat << 'EOF'
Usage: hop delete <index|name>

Delete an SSH connection script and its stored credential (service hop:<name>)
from the system keyring.

Options:
  -h, --help       Show this help
EOF
}

delete_script() {
    if [[ "${1:-}" == "-h" || "${1:-}" == "--help" ]]; then
        show_delete_help
        return 0
    fi
    if [ $# -ne 1 ]; then
        die "Usage: hop delete <index|name>"
    fi

    resolve_script "$1"
    local name=$RESOLVED_NAME
    local script_file="${SCRIPTS_DIR}/ssh-${name}"

    log_warning "Deleting ssh-${name}"
    local confirm=''
    read -r -p "Delete? (y/N): " confirm || confirm=''
    if [ "$confirm" != "y" ] && [ "$confirm" != "Y" ]; then
        echo "Cancelled"
        return 0
    fi

    if ! rm -f -- "$script_file"; then
        die "Failed to delete script file: ${script_file}"
    fi
    log_success "Deleted script file: ssh-${name}"

    if ! keyring_available; then
        echo "$(keyring_missing_hint); skipped credential cleanup (script file removed only)"
        return 0
    fi

    local rc=0
    keyring_delete "$name" || rc=$?
    if [ "$rc" -eq 0 ]; then
        log_success "Deleted stored credential: service ${KEYRING_SERVICE_PREFIX}${name}"
    elif [ "$rc" -eq 2 ]; then
        echo "  No stored credential for this script (legacy inline-password scripts need no cleanup)"
    else
        die "Script file deleted, but keyring cleanup failed: ${KEYRING_DELETE_OUTPUT}"
    fi
}
