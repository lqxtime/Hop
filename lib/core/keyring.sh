#!/bin/bash
# hop - System Keyring Backends
# Stores and removes SSH passwords in the platform credential store:
# macOS Keychain (security) or Linux/WSL Secret Service (secret-tool).

set -euo pipefail

if [[ -n "${HOP_KEYRING_LOADED:-}" ]]; then
    return 0
fi
readonly HOP_KEYRING_LOADED=1

# True when the binary backing the platform keyring is present and executable.
keyring_available() {
    case "$HOP_OS" in
        macos) [ -x "$SECURITY_BIN" ] ;;
        linux) [ -n "$SECRET_TOOL_BIN" ] && [ -x "$SECRET_TOOL_BIN" ] ;;
    esac
}

# Print the stored password for a script name; returns nonzero when missing.
keyring_lookup() {
    local name=$1
    local service="${KEYRING_SERVICE_PREFIX}${name}"
    case "$HOP_OS" in
        macos) "$SECURITY_BIN" find-generic-password -a "$USER" -s "$service" -w ;;
        linux) "$SECRET_TOOL_BIN" lookup service "$service" username "$USER" ;;
    esac
}

# Print the actionable message shown when the keyring backend is missing.
keyring_missing_hint() {
    case "$HOP_OS" in
        macos)
            echo "macOS Keychain tool not found: ${SECURITY_BIN}"
            ;;
        linux)
            echo "secret-tool not found: install libsecret-tools (e.g. apt install libsecret-tools) and run a Secret Service provider such as gnome-keyring"
            ;;
    esac
}

# Print the Tcl exec command the generated expect script runs to read the
# password. $service and $env(USER) are left as Tcl variables on purpose.
keyring_expect_lookup() {
    case "$HOP_OS" in
        macos) echo "{${SECURITY_BIN}} find-generic-password -a \$env(USER) -s \$service -w" ;;
        linux) echo "{${SECRET_TOOL_BIN}} lookup service \$service username \$env(USER)" ;;
    esac
}

# Read a password from the terminal without echo and print it to stdout.
# Returns nonzero with an explicit error when stdin is not a terminal or the
# password is empty. Callers must capture stdout, never print the value.
keyring_read_password() {
    local prompt=$1 password=""
    if [ ! -t 0 ]; then
        log_error "Password input requires a terminal"
        return 1
    fi
    printf '%s' "$prompt"
    if ! IFS= read -r -s password; then
        printf '\n'
        log_error "Failed to read the password"
        return 1
    fi
    printf '\n'
    if [ -z "$password" ]; then
        log_error "Password is empty"
        return 1
    fi
    printf '%s' "$password"
}

# Prompt for the login password and store it under service hop:<name>.
keyring_store_interactive() {
    local name=$1
    local service="${KEYRING_SERVICE_PREFIX}${name}"

    case "$HOP_OS" in
        macos)
            echo "Enter the login password for ssh-${name} (the macOS Keychain prompts and saves it without echo):"
            "$SECURITY_BIN" add-generic-password -U -a "$USER" -s "$service" -w
            ;;
        linux)
            if [ ! -t 0 ]; then
                log_error "Password input requires a terminal"
                return 1
            fi
            local password=""
            printf 'Enter the login password for ssh-%s (input hidden): ' "$name"
            if ! IFS= read -r -s password; then
                printf '\n'
                log_error "Failed to read the password"
                return 1
            fi
            printf '\n'
            if [ -z "$password" ]; then
                log_error "Password is empty"
                return 1
            fi
            if ! printf '%s' "$password" | "$SECRET_TOOL_BIN" store --label="hop:${name}" service "$service" username "$USER"; then
                password=""
                log_error "Failed to store the password in the Secret Service"
                return 1
            fi
            password=""
            ;;
    esac
}

# Store a password non-interactively under service hop:<name>. Returns 0 on
# success; on failure sets KEYRING_STORE_OUTPUT and returns 1. Used by the
# server form after it already collected the password inline.
keyring_store_password() {
    local name=$1
    local password=$2
    local service="${KEYRING_SERVICE_PREFIX}${name}"
    KEYRING_STORE_OUTPUT=""
    if [ -z "$password" ]; then
        KEYRING_STORE_OUTPUT="Password is empty"
        return 1
    fi

    case "$HOP_OS" in
        macos)
            local rc=0
            KEYRING_STORE_OUTPUT=$("$SECURITY_BIN" add-generic-password -U -a "$USER" -s "$service" -w "$password" 2>&1) || rc=$?
            if [ "$rc" -ne 0 ]; then
                KEYRING_STORE_OUTPUT="exit ${rc}: ${KEYRING_STORE_OUTPUT}"
                return 1
            fi
            return 0
            ;;
        linux)
            local rc=0
            KEYRING_STORE_OUTPUT=$(printf '%s' "$password" | "$SECRET_TOOL_BIN" store --label="hop:${name}" service "$service" username "$USER" 2>&1) || rc=$?
            if [ "$rc" -ne 0 ]; then
                return 1
            fi
            return 0
            ;;
    esac
}

# Remove the stored credential for a script name.
# Returns 0 when the item was deleted, 2 when no item exists, 1 on error.
# Backend output for the error case is left in KEYRING_DELETE_OUTPUT.
keyring_delete() {
    local name=$1
    local service="${KEYRING_SERVICE_PREFIX}${name}"
    KEYRING_DELETE_OUTPUT=""

    case "$HOP_OS" in
        macos)
            local rc=0
            KEYRING_DELETE_OUTPUT=$("$SECURITY_BIN" delete-generic-password -a "$USER" -s "$service" 2>&1) || rc=$?
            if [ "$rc" -eq 0 ]; then
                return 0
            fi
            # Exit code 44 means the item does not exist; any other failure is real.
            if [ "$rc" -eq 44 ]; then
                return 2
            fi
            KEYRING_DELETE_OUTPUT="exit ${rc}: ${KEYRING_DELETE_OUTPUT}"
            return 1
            ;;
        linux)
            # secret-tool lookup exits nonzero both when nothing matches (no
            # output) and when the Secret Service is unreachable (stderr message).
            local lookup_error=""
            local rc=0
            lookup_error=$("$SECRET_TOOL_BIN" lookup service "$service" username "$USER" 2>&1 > /dev/null) || rc=$?
            if [ "$rc" -ne 0 ]; then
                if [ -n "$lookup_error" ]; then
                    KEYRING_DELETE_OUTPUT=$lookup_error
                    return 1
                fi
                return 2
            fi
            rc=0
            KEYRING_DELETE_OUTPUT=$("$SECRET_TOOL_BIN" clear service "$service" username "$USER" 2>&1 > /dev/null) || rc=$?
            if [ "$rc" -ne 0 ]; then
                return 1
            fi
            return 0
            ;;
    esac
}
