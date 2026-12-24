#!/bin/bash
# hop - delete command
# Removes a script file and its keychain credential.

set -euo pipefail

show_delete_help() {
    cat << 'EOF'
Usage: hop delete <index|name>

Delete an SSH connection script and its macOS Keychain item (service hop:<name>).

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

    if [ ! -x "$SECURITY_BIN" ]; then
        echo "${SECURITY_BIN} not found; skipped Keychain cleanup (script file removed only)"
        return 0
    fi

    # Exit code 44 means the item does not exist (legacy scripts with an
    # inline password have no keychain entry); any other failure is reported.
    local out=''
    local rc=0
    out=$("$SECURITY_BIN" delete-generic-password -a "$USER" -s "${KEYCHAIN_SERVICE_PREFIX}${name}" 2>&1) || rc=$?
    if [ "$rc" -eq 0 ]; then
        log_success "Deleted Keychain item: service ${KEYCHAIN_SERVICE_PREFIX}${name}"
    elif [ "$rc" -eq 44 ]; then
        echo "  No Keychain item for this script (legacy inline-password scripts need no cleanup)"
    else
        die "Script file deleted, but Keychain cleanup failed (exit ${rc}): ${out}"
    fi
}
