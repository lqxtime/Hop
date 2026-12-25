#!/bin/bash
# hop - clone command
# Copies a profile's target, options, forwards, tags, thresholds, and credential
# to a new profile name.

set -euo pipefail

show_clone_help() {
    cat << 'EOF'
Usage: hop clone <index|name> <new-name>

Create a new profile from an existing one, copying authentication mode, key
path, proxy jump, timeouts, forwards, options, group, tags, thresholds, and
comment. Password profiles copy the keyring password to the new service
hop:<new-name> without printing it. The new name must not already exist.

Options:
  -h, --help   Show this help

Examples:
  hop clone web web-staging
  hop clone 2 web-backup
EOF
}

clone_command() {
    case "${1:-}" in
        -h | --help)
            show_clone_help
            return 0
            ;;
    esac
    if [ $# -ne 2 ]; then
        die "Usage: hop clone <index|name> <new-name> (run 'hop clone --help')"
    fi
    local source=$1 new_name=$2
    resolve_script "$source"
    local old_name=$RESOLVED_NAME
    local old_file="${SCRIPTS_DIR}/ssh-${old_name}"
    if ! is_valid_name "$new_name"; then
        die "Invalid profile name: ${new_name} (must start with a letter or digit; only letters, digits, . _ - allowed)"
    fi
    if [ "$new_name" = "$old_name" ]; then
        die "New profile name must differ from the source: ${new_name}"
    fi
    if [ -e "${SCRIPTS_DIR}/ssh-${new_name}" ]; then
        die "Profile already exists: ssh-${new_name}"
    fi
    profile_load_from_script "$old_file"
    local password="" used_legacy=0
    if [ "$PROFILE_AUTH" = "password" ]; then
        if grep -q '^# Credential: service hop:' "$old_file"; then
            if ! keyring_available; then
                die "$(keyring_missing_hint)"
            fi
            if ! password=$(keyring_lookup "$old_name" 2> /dev/null) || [ -z "$password" ]; then
                die "No stored credential for ssh-${old_name} (service ${KEYRING_SERVICE_PREFIX}${old_name})"
            fi
        else
            password=$(legacy_script_password "$old_file")
            if [ -z "$password" ]; then
                die "No credential found for password profile ssh-${old_name}"
            fi
            used_legacy=1
        fi
    fi
    PROFILE_NAME=$new_name
    if [ "$PROFILE_AUTH" = "password" ]; then
        if ! install_profile_script keyring_store_password 1 "$password"; then
            die "Failed to create profile ${new_name}: ${CREATE_ERROR}"
        fi
        password=""
        if [ "$used_legacy" -eq 1 ]; then
            log_success "Cloned ${old_name} → ${new_name} (legacy inline password moved to the keyring)"
        else
            log_success "Cloned ${old_name} → ${new_name} (password copied in the keyring)"
        fi
    else
        if ! install_profile_script : 0; then
            die "Failed to create profile ${new_name}: ${CREATE_ERROR}"
        fi
        log_success "Cloned ${old_name} → ${new_name}"
    fi
}
