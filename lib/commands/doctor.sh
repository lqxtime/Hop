#!/bin/bash
# hop - doctor command
# Read-only environment and script diagnostics. Prints one section per area
# and exits nonzero when any check fails. Passwords are never printed.

set -euo pipefail

show_doctor_help() {
    cat << 'EOF'
Usage: hop doctor

Run environment, keyring, scripts, settings, and state diagnostics. Checks
report ok, warning, or failure; warnings do not change the exit status, while
any failure exits with status 1. Passwords and secrets are never printed.

Options:
  -h, --help       Show this help

Examples:
  hop doctor
EOF
}

DOCTOR_OK=0
DOCTOR_WARN=0
DOCTOR_FAILED=0

_doctor_line() {
    local status=$1 label=$2 detail=$3 color icon
    local term_width budget label_width=17 label_display detail_display max_detail
    case "$status" in
        ok)
            color=$GREEN
            icon=$ICON_SUCCESS
            DOCTOR_OK=$((DOCTOR_OK + 1))
            ;;
        warn)
            color=$YELLOW
            icon=$VISUAL_WARN
            DOCTOR_WARN=$((DOCTOR_WARN + 1))
            ;;
        fail)
            color=$RED
            icon=$VISUAL_OFF
            DOCTOR_FAILED=$((DOCTOR_FAILED + 1))
            ;;
        *)
            die "Invalid doctor status: ${status}"
            ;;
    esac
    term_width=$(visual_term_width)
    budget=$((term_width - 1))
    if [ "$budget" -lt 1 ]; then
        budget=1
    fi
    if [ $((5 + label_width + 8)) -gt "$budget" ]; then
        label_width=$((budget - 13))
    fi
    if [ "$label_width" -lt 4 ]; then
        label_width=4
    fi
    label_display=$(visual_fit_text "$label" "$label_width")
    max_detail=$((budget - 5 - label_width))
    if [ "$max_detail" -lt 1 ]; then
        max_detail=1
    fi
    detail_display=$(visual_fit_middle "$detail" "$max_detail")
    printf '  %s%s%s %-*s %s\n' "$color" "$icon" "$NC" "$label_width" "$label_display" "$detail_display"
}

_doctor_dir_mode() {
    local path=$1
    case "$HOP_OS" in
        macos) stat -f '%Lp' "$path" ;;
        linux) stat -c '%a' "$path" ;;
    esac
}

_doctor_environment() {
    local detail=""
    printf '\n'
    visual_section_heading "$VISUAL_DOT" "Environment"

    _doctor_line ok "bash" "${BASH} (${BASH_VERSION})"

    if [ -x "$EXPECT_BIN" ]; then
        _doctor_line ok "expect" "$EXPECT_BIN"
    else
        _doctor_line fail "expect" "${EXPECT_BIN} not found (install expect)"
    fi

    if [ -x "$SSH_BIN" ]; then
        _doctor_line ok "ssh" "$SSH_BIN"
    else
        _doctor_line fail "ssh" "${SSH_BIN} not found (install openssh-client)"
    fi

    if command -v python3 > /dev/null 2>&1; then
        _doctor_line ok "python3" "$(command -v python3)"
    else
        _doctor_line warn "python3" "not found (required for AI commands)"
    fi

    if keyring_available; then
        case "$HOP_OS" in
            macos) detail="macOS Keychain (${SECURITY_BIN})" ;;
            linux) detail="Secret Service (${SECRET_TOOL_BIN})" ;;
        esac
        _doctor_line ok "keyring" "$detail"
    else
        detail=$(keyring_missing_hint)
        _doctor_line fail "keyring" "$detail"
    fi

    if [ ! -f "$HOP_CONFIG_FILE" ]; then
        _doctor_line ok "config" "${HOP_CONFIG_FILE} (defaults; file not created)"
    elif [ ! -r "$HOP_CONFIG_FILE" ]; then
        _doctor_line fail "config" "cannot read ${HOP_CONFIG_FILE}"
    else
        local i config_count=0
        for i in "${!SETTING_SOURCES[@]}"; do
            if [ "${SETTING_SOURCES[$i]}" = "config" ]; then
                config_count=$((config_count + 1))
            fi
        done
        _doctor_line ok "config" "${HOP_CONFIG_FILE} (${config_count} saved value(s))"
    fi

    if prefs_load_favorites && prefs_load_recent; then
        _doctor_line ok "state" "${HOP_STATE_DIR} (${#PREFS_FAVORITES[@]} favorite(s), ${#PREFS_RECENT[@]} recent)"
    else
        _doctor_line fail "state" "$PREFS_ERROR"
    fi
}

_doctor_scripts() {
    local total mode name file first_line target port inline_password
    printf '\n'
    visual_section_heading "$VISUAL_DOT" "Scripts"

    if [ ! -d "$SCRIPTS_DIR" ]; then
        _doctor_line fail "directory" "not found: ${SCRIPTS_DIR}"
        return 0
    fi
    if [ ! -r "$SCRIPTS_DIR" ] || [ ! -x "$SCRIPTS_DIR" ]; then
        _doctor_line fail "directory" "not readable or searchable: ${SCRIPTS_DIR}"
        return 0
    fi

    load_script_names
    total=${#SCRIPT_NAMES[@]}
    _doctor_line ok "directory" "${SCRIPTS_DIR} (${total} script(s))"

    if ! mode=$(_doctor_dir_mode "$SCRIPTS_DIR" 2> /dev/null); then
        _doctor_line fail "permissions" "cannot read mode of ${SCRIPTS_DIR}"
    elif [ "$mode" != "700" ]; then
        _doctor_line warn "permissions" "mode ${mode} (recommended 700)"
    else
        _doctor_line ok "permissions" "mode 700"
    fi

    if [ "$total" -eq 0 ]; then
        _doctor_line warn "scripts" "no ssh-* scripts found"
        return 0
    fi

    local i
    for i in "${!SCRIPT_NAMES[@]}"; do
        name=${SCRIPT_NAMES[$i]}
        file="${SCRIPTS_DIR}/ssh-${name}"
        if ! is_valid_name "$name"; then
            _doctor_line fail "$name" "invalid name (use letters, digits, . _ -)"
            continue
        fi
        if [ ! -x "$file" ]; then
            _doctor_line fail "$name" "not executable (run: chmod 700 ${file})"
            continue
        fi

        first_line=""
        IFS= read -r first_line < "$file" || true
        case "$first_line" in
            *expect*)
                load_script_target "$file"
                if [ -z "$SCRIPT_TARGET_USER" ] || [ -z "$SCRIPT_TARGET_HOST" ]; then
                    _doctor_line fail "$name" "cannot parse ssh target"
                    continue
                fi
                target="${SCRIPT_TARGET_USER}@${SCRIPT_TARGET_HOST}"
                port=$SCRIPT_TARGET_PORT
                if [ -n "$port" ] && [ "$port" != "22" ]; then
                    target="${target}:${port}"
                fi
                if grep -q '^# Credential: service hop:' "$file"; then
                    _doctor_line ok "$name" "${target} · keyring credential"
                else
                    inline_password=$(legacy_script_password "$file")
                    if [ -n "$inline_password" ]; then
                        inline_password=""
                        _doctor_line warn "$name" "${target} · legacy inline password (run 'hop edit ${name}')"
                    else
                        _doctor_line ok "$name" "${target} · script-managed credential"
                    fi
                fi
                ;;
            *)
                _doctor_line ok "$name" "custom script"
                ;;
        esac
    done
}

_doctor_settings() {
    local i key detail
    printf '\n'
    visual_section_heading "$VISUAL_DOT" "Settings"
    for i in "${!SETTING_KEYS[@]}"; do
        key=${SETTING_KEYS[$i]}
        detail="${SETTING_VALUES[$i]} (${SETTING_SOURCES[$i]})"
        _doctor_line ok "$key" "$detail"
    done
}

doctor_script() {
    case "${1:-}" in
        -h | --help)
            show_doctor_help
            return 0
            ;;
        "")
            ;;
        *)
            die "doctor takes no arguments: $* (run 'hop doctor --help' for usage)"
            ;;
    esac

    DOCTOR_OK=0
    DOCTOR_WARN=0
    DOCTOR_FAILED=0

    printf '\n'
    printf '%s hop doctor%s\n' "$CYAN" "$NC"

    _doctor_environment
    _doctor_scripts
    _doctor_settings

    printf '\n'
    printf '  %s%d ok%s · %s%d warning(s)%s · %s%d failed%s\n' \
        "$GREEN" "$DOCTOR_OK" "$NC" \
        "$YELLOW" "$DOCTOR_WARN" "$NC" \
        "$RED" "$DOCTOR_FAILED" "$NC"

    if [ "$DOCTOR_FAILED" -gt 0 ]; then
        return 1
    fi
    return 0
}
