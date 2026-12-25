#!/bin/bash
# hop - Settings
# CLI summary/update commands and the interactive Settings form.

set -euo pipefail

show_settings_help() {
    cat << 'EOF'
Usage: hop settings [show | set <key> <value> | reset]

Show or update persistent hop settings. The settings file lives at
~/.config/hop/config and can be relocated with HOP_CONFIG_FILE. Environment
variables override saved values.

In the interactive menu, Settings edits the monitoring and recording fields
plus AI provider, endpoint, model, and API key. The API key is stored in the
system keyring; leaving that field blank keeps the current key.

Keys:
  status_parallel    Maximum concurrent status probes (1-64, default 8)
  probe_timeout      Seconds allowed for each probe (1-120, default 8)
  monitor_interval   Default monitor refresh interval (1-3600, default 5)
  record_sessions    Record interactive SSH sessions: on or off (default on)
  log_retention_days Delete logs older than N days when recording starts
                     (0 keeps logs forever, 1-3650, default 0)
  log_max_mb         Delete oldest logs above this total size in MB
                     (0 keeps logs unbounded, 1-1048576, default 0)
  alert_command      Shell command run after a host health level changes
                     (single line, empty disables alerts; receives HOP_ALERT_*)
  warn_pct           Warning threshold percentage (1-99, default 70)
  crit_pct           Critical threshold percentage (1-100, default 85)
  ai_provider        AI provider: openai or anthropic (default empty)
  ai_endpoint        AI API base URL, e.g. https://api.openai.com/v1 (default empty)
  ai_model           AI model name (default empty)

Examples:
  hop settings
  hop settings set status_parallel 4
  hop settings set monitor_interval 10
  hop settings set record_sessions off
  hop settings set log_retention_days 30
  hop settings set ai_provider openai
  hop settings reset

Options:
  -h, --help         Show this help
EOF
}

settings_print_summary() {
    local term_width budget label_width source_width=11
    term_width=$(visual_term_width)
    budget=$((term_width - 3))
    if [ "$budget" -lt 1 ]; then
        budget=1
    fi
    label_width=19
    if [ $((label_width + 1 + 8 + 1 + source_width)) -gt "$budget" ]; then
        label_width=$((budget - 1 - 8 - 1 - source_width))
    fi
    if [ "$label_width" -lt 4 ]; then
        label_width=4
    fi

    local ai_provider=${SETTING_VALUES[5]} ai_endpoint=${SETTING_VALUES[6]} ai_model=${SETTING_VALUES[7]}
    local log_max_mb=${SETTING_VALUES[10]} alert_command=${SETTING_VALUES[11]}
    if [ -z "$ai_provider" ]; then ai_provider="not set"; fi
    if [ -z "$ai_endpoint" ]; then ai_endpoint="not set"; fi
    if [ -z "$ai_model" ]; then ai_model="not set"; fi
    if [ "$log_max_mb" = "0" ]; then log_max_mb="unlimited"; else log_max_mb="${log_max_mb} MB"; fi
    if [ -z "$alert_command" ]; then alert_command="not set"; fi

    local -a labels=("Parallel probes" "Probe timeout" "Monitor interval" "Record sessions" "Log retention" "Log size cap" "Warning threshold" "Critical threshold" "Alert hook" "AI provider" "AI endpoint" "AI model")
    local -a values=(
        "${SETTING_VALUES[0]} hosts"
        "${SETTING_VALUES[1]} seconds"
        "${SETTING_VALUES[2]} seconds"
        "${SETTING_VALUES[8]}"
        "${SETTING_VALUES[9]} days"
        "$log_max_mb"
        "${SETTING_VALUES[3]}%"
        "${SETTING_VALUES[4]}%"
        "$alert_command"
        "$ai_provider"
        "$ai_endpoint"
        "$ai_model"
    )
    local -a sources=(
        "${SETTING_SOURCES[0]}" "${SETTING_SOURCES[1]}" "${SETTING_SOURCES[2]}"
        "${SETTING_SOURCES[8]}" "${SETTING_SOURCES[9]}" "${SETTING_SOURCES[10]}"
        "${SETTING_SOURCES[3]}" "${SETTING_SOURCES[4]}" "${SETTING_SOURCES[11]}"
        "${SETTING_SOURCES[5]}" "${SETTING_SOURCES[6]}" "${SETTING_SOURCES[7]}"
    )

    visual_section_bar "Settings" "$((term_width - 2))"
    local i label_display value_display source_display max_value pad_width
    for i in "${!labels[@]}"; do
        label_display=$(visual_fit_text "${labels[$i]}" "$label_width")
        source_display=$(visual_fit_text "${sources[$i]}" "$source_width")
        max_value=$((budget - label_width - 2 - ${#source_display}))
        if [ "$max_value" -lt 1 ]; then
            max_value=1
        fi
        value_display=$(visual_fit_text "${values[$i]}" "$max_value")
        pad_width=10
        if [ "$max_value" -lt "$pad_width" ]; then
            pad_width=$max_value
        fi
        printf '  %-*s %-*s %s%s%s\n' "$label_width" "$label_display" "$pad_width" "$value_display" "$GRAY" "$source_display" "$NC"
    done
    printf '\n'
    local config_label config_display max_path
    config_label=$(visual_fit_text "Config file" "$label_width")
    max_path=$((budget - label_width - 1))
    if [ "$max_path" -lt 1 ]; then
        max_path=1
    fi
    config_display=$(visual_fit_text "$HOP_CONFIG_FILE" "$max_path")
    printf '  %-*s %s%s%s\n' "$label_width" "$config_label" "$GRAY" "$config_display" "$NC"
}

form_build_settings() {
    FORM_MODE="settings"
    FORM_NAME=""
    FORM_TITLE="settings"
    FORM_SECTION_TITLE="Monitoring"
    FORM_LABEL_WIDTH=21
    FORM_VALIDATE_FN="settings_form_validate"
    FORM_RESET_FN="settings_form_reset_defaults"
    FORM_DRAFT_FN=""
    FORM_SECTION_TITLE=""
    FORM_FIELD_SECTIONS=("Monitoring" "Monitoring" "Monitoring" "Monitoring" "Monitoring" "Monitoring" "Recording" "Recording" "Recording" "AI" "AI" "AI" "AI")
    FORM_FIELD_LABELS=("Parallel probes" "Probe timeout (s)" "Monitor interval (s)" "Warning (%)" "Critical (%)" "Alert hook" "Record sessions" "Log retention (days)" "Log max size (MB)" "AI provider" "AI endpoint" "AI model" "AI API key")
    FORM_FIELD_KEYS=("status_parallel" "probe_timeout" "monitor_interval" "warn_pct" "crit_pct" "alert_command" "record_sessions" "log_retention_days" "log_max_mb" "ai_provider" "ai_endpoint" "ai_model" "ai_api_key")
    FORM_FIELD_VALUES=(
        "$(settings_get status_parallel)"
        "$(settings_get probe_timeout)"
        "$(settings_get monitor_interval)"
        "$(settings_get warn_pct)"
        "$(settings_get crit_pct)"
        "$(settings_get alert_command)"
        "$(settings_get record_sessions)"
        "$(settings_get log_retention_days)"
        "$(settings_get log_max_mb)"
        "$(settings_get ai_provider)"
        "$(settings_get ai_endpoint)"
        "$(settings_get ai_model)"
        ""
    )
    FORM_FIELD_HINTS=("1-64" "seconds (1-120)" "seconds (1-3600)" "percent (1-99)" "percent (1-100)" "shell command, blank to disable" "on or off" "0 keeps forever (max 3650)" "0 unbounded (max 1048576)" "openai, anthropic, or blank" "http(s) URL, blank to clear" "model name, blank to clear" "stored in keyring; blank keeps current")
    FORM_FIELD_SECRET=(0 0 0 0 0 0 0 0 0 0 0 0 1)
    FORM_FIELD_REQUIRED=(0 0 0 0 0 0 0 0 0 0 0 0 0)
    FORM_ACTION_LABELS=(Save "Reset defaults" Cancel)
    FORM_ACTION_KEYS=(save reset cancel)
    FORM_SELECTED=0
    FORM_MESSAGE=""
    FORM_MESSAGE_KIND=""
    FORM_CONFIRM=""
    FORM_REVEAL=0
}

settings_form_validate() {
    local i key value warn_pct crit_pct
    FORM_MESSAGE_KIND="error"
    for i in "${!FORM_FIELD_KEYS[@]}"; do
        key=${FORM_FIELD_KEYS[$i]}
        value=$(form_value "$key")
        if [ "$key" = "ai_api_key" ]; then
            if [ -n "$value" ] && ! keyring_available; then
                FORM_MESSAGE=$(keyring_missing_hint)
                return 1
            fi
            if [ -n "$value" ] && [[ "$value" =~ [[:space:]] ]]; then
                FORM_MESSAGE="ai_api_key: must not contain whitespace"
                return 1
            fi
            continue
        fi
        if ! settings_validate_value "$key" "$value"; then
            FORM_MESSAGE="${SETTING_ERROR}"
            return 1
        fi
    done
    warn_pct=$(form_value warn_pct)
    crit_pct=$(form_value crit_pct)
    if ! settings_validate_thresholds "$warn_pct" "$crit_pct"; then
        FORM_MESSAGE="${SETTING_ERROR}"
        return 1
    fi
    FORM_MESSAGE=""
    FORM_MESSAGE_KIND=""
    return 0
}

settings_form_reset_defaults() {
    local i key default
    for i in "${!FORM_FIELD_KEYS[@]}"; do
        key=${FORM_FIELD_KEYS[$i]}
        if [ "$key" = "ai_api_key" ]; then
            FORM_FIELD_VALUES[$i]=""
            continue
        fi
        default=$(settings_default "$key") || return 1
        FORM_FIELD_VALUES[$i]=$default
    done
    FORM_MESSAGE=""
    FORM_MESSAGE_KIND=""
    FORM_REVEAL=0
}

# Returns 0 after saving, 2 when the user cancels, 1 on a save error.
menu_settings_flow() {
    form_build_settings
    local rc=0
    form_run || rc=$?
    if [ "$rc" -eq 2 ]; then
        form_clear_secrets
        return 2
    fi
    if [ "$rc" -ne 0 ]; then
        form_clear_secrets
        return "$rc"
    fi

    local i key value
    local old_values=("${SETTING_VALUES[@]}")
    local ai_api_key=""
    local key_stored=0
    for i in "${!FORM_FIELD_KEYS[@]}"; do
        key=${FORM_FIELD_KEYS[$i]}
        value=$(form_value "$key")
        if [ "$key" = "ai_api_key" ]; then
            ai_api_key=$value
            continue
        fi
        if ! settings_lookup "$key"; then
            form_clear_secrets
            SETTING_VALUES=("${old_values[@]}")
            log_error "Unknown setting: ${key}"
            return 1
        fi
        SETTING_VALUES[$SETTING_INDEX]=$value
    done
    form_clear_secrets

    if [ -n "$ai_api_key" ]; then
        if ! keyring_available; then
            ai_api_key=""
            SETTING_VALUES=("${old_values[@]}")
            log_error "$(keyring_missing_hint)"
            return 1
        fi
        if ! keyring_store_password "$AI_KEYRING_NAME" "$ai_api_key"; then
            ai_api_key=""
            SETTING_VALUES=("${old_values[@]}")
            log_error "Failed to store the AI API key: ${KEYRING_STORE_OUTPUT}"
            return 1
        fi
        ai_api_key=""
        key_stored=1
    fi

    if ! settings_save; then
        SETTING_VALUES=("${old_values[@]}")
        if [ "$key_stored" -eq 1 ]; then
            log_error "${SETTING_ERROR} (the AI API key was already stored in the system keyring)"
        else
            log_error "$SETTING_ERROR"
        fi
        return 1
    fi
    if [ "$key_stored" -eq 1 ]; then
        log_success "Stored AI API key in the system keyring (service ${KEYRING_SERVICE_PREFIX}${AI_KEYRING_NAME})"
    fi
    for i in "${!SETTING_KEYS[@]}"; do
        SETTING_SOURCES[$i]="config"
    done
    settings_apply_runtime
    return 0
}

settings_reset_command() {
    local i
    local old_values=("${SETTING_VALUES[@]}")
    SETTING_VALUES=("${SETTING_DEFAULTS[@]}")
    if ! settings_save; then
        SETTING_VALUES=("${old_values[@]}")
        die "$SETTING_ERROR"
    fi
    for i in "${!SETTING_KEYS[@]}"; do
        SETTING_SOURCES[$i]="config"
    done
    settings_apply_runtime
    log_success "Reset settings to defaults: ${HOP_CONFIG_FILE}"
}

settings_set_command() {
    local key=$1 value=$2
    if ! settings_lookup "$key"; then
        die "Unknown setting: ${key} (run 'hop settings --help')"
    fi
    local idx=$SETTING_INDEX
    local warn_idx crit_idx warn_value crit_value
    settings_lookup warn_pct
    warn_idx=$SETTING_INDEX
    settings_lookup crit_pct
    crit_idx=$SETTING_INDEX

    if ! settings_validate_value "$key" "$value"; then
        die "$SETTING_ERROR"
    fi
    if [ "$idx" -eq "$warn_idx" ]; then
        if ! settings_validate_thresholds "$value" "${SETTING_VALUES[$crit_idx]}"; then
            die "Invalid settings: ${SETTING_ERROR}"
        fi
    elif [ "$idx" -eq "$crit_idx" ]; then
        if ! settings_validate_thresholds "${SETTING_VALUES[$warn_idx]}" "$value"; then
            die "Invalid settings: ${SETTING_ERROR}"
        fi
    fi

    local old_value=${SETTING_VALUES[$idx]}
    SETTING_VALUES[$idx]=$value
    if ! settings_save; then
        SETTING_VALUES[$idx]=$old_value
        die "$SETTING_ERROR"
    fi
    SETTING_SOURCES[$idx]="config"
    settings_apply_runtime
    log_success "Saved setting: ${key} = ${value} (${HOP_CONFIG_FILE})"
}

settings_script() {
    if [ $# -eq 0 ]; then
        settings_print_summary
        return 0
    fi
    case "$1" in
        -h | --help)
            show_settings_help
            return 0
            ;;
        show)
            if [ $# -ne 1 ]; then
                die "Usage: hop settings show"
            fi
            settings_print_summary
            return 0
            ;;
        set)
            if [ $# -ne 3 ]; then
                die "Usage: hop settings set <key> <value>"
            fi
            settings_set_command "$2" "$3"
            return 0
            ;;
        reset)
            if [ $# -ne 1 ]; then
                die "Usage: hop settings reset"
            fi
            settings_reset_command
            return 0
            ;;
        *)
            die "Unknown settings command: $1 (run 'hop settings --help')"
            ;;
    esac
}
