#!/bin/bash
# hop - Settings
# Loads, validates, and saves persistent settings. Environment variables
# override the saved config file; invalid values fail loudly instead of being
# silently replaced with defaults.

set -euo pipefail

if [[ -n "${HOP_SETTINGS_LOADED:-}" ]]; then
    return 0
fi
readonly HOP_SETTINGS_LOADED=1

SETTING_KEYS=(status_parallel probe_timeout monitor_interval warn_pct crit_pct ai_provider ai_endpoint ai_model record_sessions log_retention_days log_max_mb alert_command)
SETTING_ENV_NAMES=(HOP_STATUS_PARALLEL HOP_REMOTE_TIMEOUT HOP_MONITOR_INTERVAL HOP_STATUS_WARN_PCT HOP_STATUS_CRIT_PCT HOP_AI_PROVIDER HOP_AI_ENDPOINT HOP_AI_MODEL HOP_RECORD_SESSIONS HOP_LOG_RETENTION_DAYS HOP_LOG_MAX_MB HOP_ALERT_COMMAND)
SETTING_DEFAULTS=(8 8 5 70 85 "" "" "" on 0 0 "")
SETTING_VALUES=()
SETTING_SOURCES=()
SETTING_ERROR=""
SETTING_INDEX=-1
_SETTING_FILE_VALUES=()
_SETTING_FILE_SET=()

# Resolve a setting key to its array index in SETTING_INDEX.
settings_lookup() {
    local wanted=$1 i
    for i in "${!SETTING_KEYS[@]}"; do
        if [ "${SETTING_KEYS[$i]}" = "$wanted" ]; then
            SETTING_INDEX=$i
            return 0
        fi
    done
    SETTING_INDEX=-1
    return 1
}

settings_get() {
    local key=$1
    if ! settings_lookup "$key"; then
        SETTING_ERROR="Unknown setting: ${key}"
        return 1
    fi
    printf '%s\n' "${SETTING_VALUES[$SETTING_INDEX]}"
}

settings_default() {
    local key=$1
    if ! settings_lookup "$key"; then
        SETTING_ERROR="Unknown setting: ${key}"
        return 1
    fi
    printf '%s\n' "${SETTING_DEFAULTS[$SETTING_INDEX]}"
}

_settings_validate_int() {
    local key=$1 value=$2 min=$3 max=$4
    if ! [[ "$value" =~ ^[1-9][0-9]*$ ]] || [ "$value" -lt "$min" ] || [ "$value" -gt "$max" ]; then
        SETTING_ERROR="${key}: enter a whole number from ${min} to ${max}"
        return 1
    fi
    return 0
}

settings_validate_value() {
    local key=$1 value=$2
    SETTING_ERROR=""
    case "$key" in
        status_parallel) _settings_validate_int "$key" "$value" 1 64 ;;
        probe_timeout) _settings_validate_int "$key" "$value" 1 120 ;;
        monitor_interval) _settings_validate_int "$key" "$value" 1 3600 ;;
        warn_pct) _settings_validate_int "$key" "$value" 1 99 ;;
        crit_pct) _settings_validate_int "$key" "$value" 1 100 ;;
        ai_provider)
            case "$value" in
                '' | openai | anthropic) return 0 ;;
                *)
                    SETTING_ERROR="ai_provider: enter openai, anthropic, or leave empty"
                    return 1
                    ;;
            esac
            ;;
        ai_endpoint)
            if [ -z "$value" ]; then
                return 0
            fi
            case "$value" in
                http://?* | https://?*) ;;
                *)
                    SETTING_ERROR="ai_endpoint: enter an http(s) URL or leave empty"
                    return 1
                    ;;
            esac
            if [[ "$value" == *[[:space:]]* ]]; then
                SETTING_ERROR="ai_endpoint: must not contain whitespace"
                return 1
            fi
            return 0
            ;;
        ai_model)
            if [ -z "$value" ]; then
                return 0
            fi
            if [[ "$value" == *$'\n'* || "$value" == *$'\r'* ]]; then
                SETTING_ERROR="ai_model: must be a single line"
                return 1
            fi
            if [[ "$value" =~ [[:space:]] ]]; then
                SETTING_ERROR="ai_model: must not contain whitespace"
                return 1
            fi
            return 0
            ;;
        record_sessions)
            case "$value" in
                on | off) return 0 ;;
                *)
                    SETTING_ERROR="record_sessions: enter on or off"
                    return 1
                    ;;
            esac
            ;;
        log_retention_days)
            if ! [[ "$value" =~ ^(0|[1-9][0-9]*)$ ]] || [ "${#value}" -gt 4 ] || [ "$value" -gt 3650 ]; then
                SETTING_ERROR="log_retention_days: enter a whole number from 0 to 3650 (0 keeps logs forever)"
                return 1
            fi
            ;;
        log_max_mb)
            if ! [[ "$value" =~ ^(0|[1-9][0-9]*)$ ]] || [ "${#value}" -gt 7 ] || [ "$value" -gt 1048576 ]; then
                SETTING_ERROR="log_max_mb: enter a whole number from 0 to 1048576 (0 keeps logs unbounded)"
                return 1
            fi
            ;;
        alert_command)
            if [ -z "$value" ]; then
                return 0
            fi
            if [[ "$value" == *$'\n'* || "$value" == *$'\r'* || "$value" == *[[:cntrl:]]* ]]; then
                SETTING_ERROR="alert_command: must be a single line without control characters"
                return 1
            fi
            if [ "${#value}" -gt 512 ]; then
                SETTING_ERROR="alert_command: keep the command at 512 characters or fewer"
                return 1
            fi
            ;;
        *)
            SETTING_ERROR="Unknown setting: ${key}"
            return 1
            ;;
    esac
}

settings_validate_thresholds() {
    local warn=$1 crit=$2
    SETTING_ERROR=""
    if [ "$crit" -le "$warn" ]; then
        SETTING_ERROR="crit_pct: must be greater than warn_pct (${warn})"
        return 1
    fi
    return 0
}

_settings_load_file() {
    _SETTING_FILE_VALUES=()
    _SETTING_FILE_SET=()
    local i
    for i in "${!SETTING_KEYS[@]}"; do
        _SETTING_FILE_VALUES[$i]=""
        _SETTING_FILE_SET[$i]=0
    done
    [ -f "$HOP_CONFIG_FILE" ] || return 0

    local line line_no=0 key value
    while IFS= read -r line || [ -n "$line" ]; do
        line_no=$((line_no + 1))
        line=${line%$'\r'}
        case "$line" in
            '' | '#'*) continue ;;
        esac
        if [[ "$line" != *=* ]]; then
            die "Invalid settings file ${HOP_CONFIG_FILE}:${line_no}: expected key=value"
        fi
        key=${line%%=*}
        value=${line#*=}
        if ! settings_lookup "$key"; then
            die "Invalid settings file ${HOP_CONFIG_FILE}:${line_no}: Unknown setting: ${key}"
        fi
        if ! settings_validate_value "$key" "$value"; then
            die "Invalid settings file ${HOP_CONFIG_FILE}:${line_no}: ${SETTING_ERROR}"
        fi
        _SETTING_FILE_VALUES[$SETTING_INDEX]=$value
        _SETTING_FILE_SET[$SETTING_INDEX]=1
    done < "$HOP_CONFIG_FILE"
}

# Copy the effective values into the environment used by status, monitor,
# and the health scoring modules. Threshold globals are updated in place so
# changes made from Settings take effect without restarting hop.
settings_apply_runtime() {
    local i env_name
    for i in "${!SETTING_KEYS[@]}"; do
        env_name=${SETTING_ENV_NAMES[$i]}
        printf -v "$env_name" '%s' "${SETTING_VALUES[$i]}"
        export "$env_name"
    done
    HOP_WARN_PCT=${HOP_STATUS_WARN_PCT}
    HOP_CRIT_PCT=${HOP_STATUS_CRIT_PCT}
}

settings_load() {
    _settings_load_file
    SETTING_VALUES=()
    SETTING_SOURCES=()
    local i key env_name value source
    for i in "${!SETTING_KEYS[@]}"; do
        key=${SETTING_KEYS[$i]}
        env_name=${SETTING_ENV_NAMES[$i]}
        if [ -n "${!env_name+x}" ]; then
            value=${!env_name}
            if ! settings_validate_value "$key" "$value"; then
                die "Invalid environment variable ${env_name}: ${SETTING_ERROR}"
            fi
            source="environment"
        elif [ "${_SETTING_FILE_SET[$i]}" = "1" ]; then
            value=${_SETTING_FILE_VALUES[$i]}
            source="config"
        else
            value=${SETTING_DEFAULTS[$i]}
            source="default"
        fi
        SETTING_VALUES[$i]=$value
        SETTING_SOURCES[$i]=$source
    done
    if ! settings_validate_thresholds "${SETTING_VALUES[3]}" "${SETTING_VALUES[4]}"; then
        die "Invalid settings: ${SETTING_ERROR}"
    fi
    settings_apply_runtime
}

settings_save() {
    local i dir tmp
    SETTING_ERROR=""
    dir=$(dirname "$HOP_CONFIG_FILE")
    if ! mkdir -p -- "$dir"; then
        SETTING_ERROR="Failed to create settings directory: ${dir}"
        return 1
    fi
    if ! tmp=$(mktemp "${dir}/.config.XXXXXX"); then
        SETTING_ERROR="Failed to create a temporary settings file in ${dir}"
        return 1
    fi
    if ! {
        printf '# hop settings\n'
        printf '# Environment variables override these values.\n'
        for i in "${!SETTING_KEYS[@]}"; do
            printf '%s=%s\n' "${SETTING_KEYS[$i]}" "${SETTING_VALUES[$i]}"
        done
    } > "$tmp"; then
        SETTING_ERROR="Failed to write settings file: ${tmp}"
        rm -f -- "$tmp"
        return 1
    fi
    if ! chmod 600 "$tmp"; then
        SETTING_ERROR="Failed to set settings file permissions: ${tmp}"
        rm -f -- "$tmp"
        return 1
    fi
    if ! mv -f -- "$tmp" "$HOP_CONFIG_FILE"; then
        SETTING_ERROR="Failed to install settings file: ${HOP_CONFIG_FILE}"
        rm -f -- "$tmp"
        return 1
    fi
    return 0
}
