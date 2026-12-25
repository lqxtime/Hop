#!/bin/bash
# hop - doctor command
# Read-only environment and script diagnostics. Prints one section per area
# and exits nonzero when any check fails. Passwords are never printed.

set -euo pipefail

show_doctor_help() {
    cat << 'EOF'
Usage: hop doctor [index|name] [--json]

Run environment, recorder, keyring, scripts, settings, and state diagnostics.
With a connection name or index, checks focus on that profile: script
validity, authentication material, known_hosts presence, proxy jump,
forwards, and thresholds. Checks report ok, warning, or failure; warnings do
not change exit status, while any failure exits with status 1. Passwords and
secrets are never printed.

Options:
      --json       Print machine-readable JSON
  -h, --help       Show this help

Examples:
  hop doctor
  hop doctor web
  hop doctor web --json
EOF
}

DOCTOR_OK=0
DOCTOR_WARN=0
DOCTOR_FAILED=0
DOCTOR_JSON=0
DOCTOR_JSON_ITEMS=()
DOCTOR_TARGET=""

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
    if [ "$DOCTOR_JSON" -eq 1 ]; then
        DOCTOR_JSON_ITEMS+=("{\"name\":\"$(status_json_escape "$label")\",\"status\":\"${status}\",\"detail\":\"$(status_json_escape "$detail")\"}")
        return 0
    fi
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
    if [ "$DOCTOR_JSON" -eq 0 ]; then
        printf '\n'
        visual_section_heading "$VISUAL_DOT" "Environment"
    fi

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
        _doctor_line warn "python3" "not found (required for AI and import commands)"
    fi

    if [ "${HOP_RECORD_SESSIONS:-on}" = "on" ]; then
        if [ -n "$RECORD_SCRIPT_BIN" ] && [ -x "$RECORD_SCRIPT_BIN" ]; then
            _doctor_line ok "recorder" "${RECORD_SCRIPT_BIN} (session recording on)"
        else
            _doctor_line fail "recorder" "script utility not found (required while record_sessions is on)"
        fi
    else
        _doctor_line ok "recorder" "disabled (record_sessions=off)"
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
    if [ "$DOCTOR_JSON" -eq 0 ]; then
        printf '\n'
        visual_section_heading "$VISUAL_DOT" "Scripts"
    fi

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

        if grep -q '^# hop-profile: 1$' "$file"; then
            profile_load_from_script "$file"
            if [ -z "$PROFILE_USER" ] || [ -z "$PROFILE_HOST" ]; then
                _doctor_line fail "$name" "cannot parse ssh target"
                continue
            fi
            if ! profile_validate; then
                _doctor_line fail "$name" "invalid profile: ${PROFILE_ERROR}"
                continue
            fi
            target="${PROFILE_USER}@${PROFILE_HOST}"
            port=$PROFILE_PORT
            if [ -n "$port" ] && [ "$port" != "22" ]; then
                target="${target}:${port}"
            fi
            case "$PROFILE_AUTH" in
                key)
                    local identity_path=$PROFILE_IDENTITY
                    case "$identity_path" in
                        "~/"*) identity_path="${HOME}/${identity_path#~/}" ;;
                    esac
                    if [ ! -r "$identity_path" ]; then
                        _doctor_line warn "$name" "${target} · key file not readable: ${PROFILE_IDENTITY}"
                    else
                        _doctor_line ok "$name" "${target} · key (${PROFILE_IDENTITY})"
                    fi
                    ;;
                agent)
                    _doctor_line ok "$name" "${target} · agent / default keys"
                    ;;
                *)
                    if grep -q '^# Credential: service hop:' "$file"; then
                        _doctor_line ok "$name" "${target} · password (keyring)"
                    else
                        _doctor_line warn "$name" "${target} · password profile without keyring marker"
                    fi
                    ;;
            esac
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
    if [ "$DOCTOR_JSON" -eq 0 ]; then
        printf '\n'
        visual_section_heading "$VISUAL_DOT" "Settings"
    fi
    for i in "${!SETTING_KEYS[@]}"; do
        key=${SETTING_KEYS[$i]}
        detail="${SETTING_VALUES[$i]} (${SETTING_SOURCES[$i]})"
        _doctor_line ok "$key" "$detail"
    done
}

# Expand a leading ~/ path for readability checks without mutating PROFILE_*.
_doctor_expand_path() {
    local path=$1
    case "$path" in
        "~/"*) printf '%s/%s' "$HOME" "${path#~/}" ;;
        *) printf '%s' "$path" ;;
    esac
}

_doctor_known_host_lookup() {
    local spec=$1 rest host port
    rest=$spec
    if [[ "$rest" == *@* ]]; then
        rest=${rest#*@}
    fi
    if [[ "$rest" =~ ^\[(.*)\]:([0-9]+)$ ]]; then
        host=${BASH_REMATCH[1]}
        port=${BASH_REMATCH[2]}
    elif [[ "$rest" == *:* ]]; then
        host=${rest%%:*}
        port=${rest#*:}
    else
        host=$rest
        port=22
    fi
    if [ -z "$host" ] || ! is_valid_port "$port"; then
        return 1
    fi
    if [ "$port" = "22" ]; then
        printf '%s' "$host"
    else
        printf '[%s]:%s' "$host" "$port"
    fi
}

_doctor_check_known_host() {
    local label=$1 host=$2 port=$3 lookup known_file
    if ! command -v ssh-keygen > /dev/null 2>&1; then
        _doctor_line warn "$label" "ssh-keygen not found; cannot check known_hosts"
        return 0
    fi
    if [ "$port" = "22" ]; then
        lookup=$host
    else
        lookup="[${host}]:${port}"
    fi
    known_file="${HOME}/.ssh/known_hosts"
    if [ ! -r "$known_file" ]; then
        _doctor_line warn "$label" "${lookup} not in known_hosts (${known_file} missing)"
        return 0
    fi
    if ssh-keygen -F "$lookup" -f "$known_file" > /dev/null 2>&1; then
        _doctor_line ok "$label" "${lookup} found in known_hosts"
    else
        _doctor_line warn "$label" "${lookup} not in known_hosts (connect will ask to confirm)"
    fi
}

_doctor_host_detail() {
    local name=$1 file="${SCRIPTS_DIR}/ssh-$1"
    local target port identity cert lookup proxy token
    local fwd_count local_n=0 remote_n=0 dynamic_n=0 spec
    if [ ! -f "$file" ]; then
        _doctor_line fail "$name" "script not found: ${file}"
        return 0
    fi
    if [ ! -x "$file" ]; then
        _doctor_line fail "$name" "not executable (run: chmod 700 ${file})"
    else
        _doctor_line ok "$name" "script is executable"
    fi
    profile_load_from_script "$file"
    if [ "$PROFILE_STRUCTURED" -eq 1 ]; then
        if ! profile_validate; then
            _doctor_line fail "$name" "invalid profile: ${PROFILE_ERROR}"
            return 0
        fi
        target="${PROFILE_USER}@${PROFILE_HOST}"
        port=$PROFILE_PORT
        if [ "$port" != "22" ]; then
            target="${target}:${port}"
        fi
        _doctor_line ok "$name" "profile target ${target} (${PROFILE_AUTH})"
        case "$PROFILE_AUTH" in
            key)
                identity=$(_doctor_expand_path "$PROFILE_IDENTITY")
                if [ -r "$identity" ]; then
                    _doctor_line ok "$name" "key file readable: ${PROFILE_IDENTITY}"
                else
                    _doctor_line fail "$name" "key file not readable: ${PROFILE_IDENTITY}"
                fi
                if [ -n "$PROFILE_CERTIFICATE" ]; then
                    cert=$(_doctor_expand_path "$PROFILE_CERTIFICATE")
                    if [ -r "$cert" ]; then
                        _doctor_line ok "$name" "certificate readable: ${PROFILE_CERTIFICATE}"
                    else
                        _doctor_line fail "$name" "certificate not readable: ${PROFILE_CERTIFICATE}"
                    fi
                fi
                ;;
            agent)
                if [ -n "${SSH_AUTH_SOCK:-}" ]; then
                    _doctor_line ok "$name" "ssh-agent socket set (${SSH_AUTH_SOCK})"
                else
                    _doctor_line warn "$name" "SSH_AUTH_SOCK is not set; agent auth will rely on default keys"
                fi
                ;;
            *)
                if grep -q '^# Credential: service hop:' "$file"; then
                    if ! keyring_available; then
                        _doctor_line fail "$name" "keyring unavailable: $(keyring_missing_hint)"
                    elif keyring_lookup "$name" > /dev/null 2>&1; then
                        _doctor_line ok "$name" "keyring credential present (service ${KEYRING_SERVICE_PREFIX}${name})"
                    else
                        _doctor_line fail "$name" "keyring credential missing (service ${KEYRING_SERVICE_PREFIX}${name})"
                    fi
                else
                    _doctor_line warn "$name" "legacy password profile without keyring marker (run 'hop edit ${name}')"
                fi
                ;;
        esac
        _doctor_check_known_host "$name known_hosts" "$PROFILE_HOST" "$PROFILE_PORT"
        if [ -n "$PROFILE_PROXY_JUMP" ]; then
            local -a jumps=()
            IFS=',' read -r -a jumps <<< "$PROFILE_PROXY_JUMP"
            for token in "${jumps[@]}"; do
                if lookup=$(_doctor_known_host_lookup "$token"); then
                    if [[ "$lookup" =~ ^\[(.*)\]:([0-9]+)$ ]]; then
                        _doctor_check_known_host "$name jump known_hosts" "${BASH_REMATCH[1]}" "${BASH_REMATCH[2]}"
                    else
                        _doctor_check_known_host "$name jump known_hosts" "$lookup" 22
                    fi
                else
                    _doctor_line warn "$name" "cannot parse ProxyJump entry: ${token}"
                fi
            done
        fi
        for spec in ${PROFILE_FORWARD_LOCAL[@]+"${PROFILE_FORWARD_LOCAL[@]}"}; do local_n=$((local_n + 1)); done
        for spec in ${PROFILE_FORWARD_REMOTE[@]+"${PROFILE_FORWARD_REMOTE[@]}"}; do remote_n=$((remote_n + 1)); done
        for spec in ${PROFILE_FORWARD_DYNAMIC[@]+"${PROFILE_FORWARD_DYNAMIC[@]}"}; do dynamic_n=$((dynamic_n + 1)); done
        fwd_count=$((local_n + remote_n + dynamic_n))
        if [ "$fwd_count" -gt 0 ]; then
            _doctor_line ok "$name forwards" "${fwd_count} configured (local ${local_n}, remote ${remote_n}, dynamic ${dynamic_n})"
        fi
        if [ -n "$PROFILE_WARN_PCT" ] || [ -n "$PROFILE_CRIT_PCT" ]; then
            _doctor_line ok "$name thresholds" "warn ${PROFILE_WARN_PCT:-default}% crit ${PROFILE_CRIT_PCT:-default}%"
        fi
        return 0
    fi
    local first_line=""
    IFS= read -r first_line < "$file" || true
    case "$first_line" in
        *expect*)
            load_script_target "$file"
            if [ -z "$SCRIPT_TARGET_USER" ] || [ -z "$SCRIPT_TARGET_HOST" ]; then
                _doctor_line fail "$name" "cannot parse ssh target"
                return 0
            fi
            _doctor_line ok "$name" "legacy password target ${SCRIPT_TARGET_USER}@${SCRIPT_TARGET_HOST}:${SCRIPT_TARGET_PORT:-22}"
            _doctor_check_known_host "$name known_hosts" "$SCRIPT_TARGET_HOST" "${SCRIPT_TARGET_PORT:-22}"
            ;;
        *)
            _doctor_line ok "$name" "custom script"
            ;;
    esac
}

doctor_script() {
    local target="" arg
    while [ $# -gt 0 ]; do
        arg=$1
        case "$arg" in
            -h | --help)
                show_doctor_help
                return 0
                ;;
            --json)
                DOCTOR_JSON=1
                ;;
            -*)
                die "Unknown option for doctor: ${arg} (run 'hop doctor --help')"
                ;;
            *)
                if [ -n "$target" ]; then
                    die "Usage: hop doctor [index|name] [--json]"
                fi
                target=$arg
                ;;
        esac
        shift
    done

    DOCTOR_OK=0
    DOCTOR_WARN=0
    DOCTOR_FAILED=0
    DOCTOR_JSON_ITEMS=()
    DOCTOR_TARGET=""
    if [ -n "$target" ]; then
        resolve_script "$target"
        DOCTOR_TARGET=$RESOLVED_NAME
    fi

    if [ "$DOCTOR_JSON" -eq 0 ]; then
        printf '\n'
        printf '%s hop doctor%s\n' "$CYAN" "$NC"
    fi

    _doctor_environment
    if [ -n "$DOCTOR_TARGET" ]; then
        _doctor_host_detail "$DOCTOR_TARGET"
    else
        _doctor_scripts
    fi
    _doctor_settings

    if [ "$DOCTOR_JSON" -eq 1 ]; then
        local joined="" item
        for item in ${DOCTOR_JSON_ITEMS[@]+"${DOCTOR_JSON_ITEMS[@]}"}; do
            joined="${joined:+${joined},}${item}"
        done
        printf '{"generated_at":"%s","host":"%s","ok":%d,"warnings":%d,"failed":%d,"checks":[%s]}\n' \
            "$(date -u +%Y-%m-%dT%H:%M:%SZ)" "$(status_json_escape "$DOCTOR_TARGET")" \
            "$DOCTOR_OK" "$DOCTOR_WARN" "$DOCTOR_FAILED" "$joined"
    else
        printf '\n'
        printf '  %s%d ok%s · %s%d warning(s)%s · %s%d failed%s\n' \
            "$GREEN" "$DOCTOR_OK" "$NC" \
            "$YELLOW" "$DOCTOR_WARN" "$NC" \
            "$RED" "$DOCTOR_FAILED" "$NC"
    fi

    if [ "$DOCTOR_FAILED" -gt 0 ]; then
        return 1
    fi
    return 0
}
