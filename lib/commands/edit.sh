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

# Save fields from the server form. An empty password keeps the existing
# keyring credential; a legacy inline-password script is migrated to the
# keyring on the first save. Returns 0 on success; on failure sets
# UPDATE_ERROR and returns 1.
update_script_from_form() {
    local name=$1 user=$2 server=$3 port=$4 comment=$5 password=$6
    local script_file="${SCRIPTS_DIR}/ssh-${name}"
    UPDATE_ERROR=""

    local store_fn=":" store_args=()
    if [ -n "$password" ]; then
        store_fn="keyring_store_password"
        store_args=("$password")
    elif ! grep -q '^# Credential: service hop:' "$script_file"; then
        local legacy_password=""
        legacy_password=$(legacy_script_password "$script_file")
        if [ -z "$legacy_password" ]; then
            UPDATE_ERROR="ssh-${name} has no stored password to keep; enter a password or edit the script with hop edit ${name}"
            return 1
        fi
        store_fn="keyring_store_password"
        store_args=("$legacy_password")
    fi

    if ! create_script_apply "$name" "$user" "$server" "$port" "$comment" "$store_fn" 0 ${store_args[@]+"${store_args[@]}"}; then
        UPDATE_ERROR=$CREATE_ERROR
        return 1
    fi
    log_success "Updated script: ${script_file}"
    return 0
}
