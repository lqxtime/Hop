#!/bin/bash
# hop - Natural-language connection drafts
# Parses a server description through a configured AI provider, validates
# the draft, and supports the Add form and CLI plan/create flows.

set -euo pipefail

AI_KEYRING_NAME="_ai_key"

AI_PROVIDER=""
AI_ENDPOINT=""
AI_MODEL=""
AI_API_KEY=""
AI_KEY_SOURCE=""
AI_STATUS=""
AI_ERROR=""
AI_NAME=""
AI_USER=""
AI_HOST=""
AI_PORT=""
AI_COMMENT=""
AI_MISSING_FIELDS=""
AI_RAW=""

show_ai_help() {
    cat << 'EOF'
Usage: hop ai <create|plan|diagnose|explain|status|key> [args]

Use the configured AI provider to draft SSH connection fields from a
natural-language description, explain a server's monitoring snapshot, or
explain a connection/session failure.
The provider, endpoint, and model must be configured explicitly; no provider
is assumed and local credentials are never sent.

In the interactive menu, type a server description into the Add form's
Describe field, then press Ctrl+A (AI Draft) to fill matching fields for
review. In Monitor detail, press A to send the selected host's probe snapshot
and receive a diagnosis.

Commands:
  create "<description>"   Draft a connection, show a preview, confirm, and save
  plan "<description>"     Print the validated draft without saving or writing
  diagnose <name|index>    Probe one server and explain its health with AI
  explain (--log <id|index> | --test <name|index>) [--yes] [--dry-run]
                           Explain a saved session log or failed connection test;
                           shows the bounded context before sending unless --yes
  status                   Show provider, endpoint, model, and API key source
  key set                  Store the AI API key in the system keyring (hidden input)
  key clear                Remove the stored AI API key
  key status               Show whether an API key is available

Configure in the interactive menu under Settings, or from the CLI:
  hop settings set ai_provider openai|anthropic
  hop settings set ai_endpoint https://api.openai.com/v1
  hop settings set ai_model <model>
  hop ai key set

Environment overrides: HOP_AI_PROVIDER, HOP_AI_ENDPOINT, HOP_AI_MODEL,
HOP_AI_API_KEY. The API key is stored in the keyring under service
hop:_ai_key. Never put passwords in the server description.

Examples:
  hop ai plan "A100 box at 10.1.4.103, login root, name a100, training server"
  hop ai create "Internal web box at 192.0.2.10, user deploy, port 2222, note staging"
  hop ai diagnose A100
  hop ai explain --log 1 --dry-run
  hop ai explain --test A100

Options:
  -h, --help       Show this help
EOF
}

# Resolve AI settings and obtain the API key without printing or exporting it.
# On failure sets AI_ERROR and returns 1.
ai_resolve_config() {
    AI_ERROR=""
    AI_API_KEY=""
    AI_KEY_SOURCE=""

    if ! AI_PROVIDER=$(settings_get ai_provider); then
        AI_ERROR=$SETTING_ERROR
        return 1
    fi
    if ! AI_ENDPOINT=$(settings_get ai_endpoint); then
        AI_ERROR=$SETTING_ERROR
        return 1
    fi
    if ! AI_MODEL=$(settings_get ai_model); then
        AI_ERROR=$SETTING_ERROR
        return 1
    fi

    if [ -z "$AI_PROVIDER" ]; then
        AI_ERROR="AI provider is not configured. Run 'hop settings set ai_provider openai|anthropic'."
        return 1
    fi
    if [ -z "$AI_ENDPOINT" ]; then
        AI_ERROR="AI endpoint is not configured. Run 'hop settings set ai_endpoint <base-url>'."
        return 1
    fi
    if [ -z "$AI_MODEL" ]; then
        AI_ERROR="AI model is not configured. Run 'hop settings set ai_model <model>'."
        return 1
    fi

    if [ "${HOP_AI_API_KEY+x}" = "x" ]; then
        if [ -z "$HOP_AI_API_KEY" ]; then
            AI_ERROR="HOP_AI_API_KEY is set but empty."
            return 1
        fi
        AI_API_KEY=$HOP_AI_API_KEY
        AI_KEY_SOURCE="environment"
        return 0
    fi

    AI_API_KEY=""
    AI_KEY_SOURCE="none"
    if keyring_available; then
        if AI_API_KEY=$(keyring_lookup "$AI_KEYRING_NAME" 2> /dev/null) && [ -n "$AI_API_KEY" ]; then
            AI_KEY_SOURCE="keyring"
            return 0
        fi
    fi
    return 0
}

# Run one AI helper task and parse its status protocol. Remote endpoints
# without a key fail in the helper with an explicit message; loopback
# endpoints may run keyless. Returns 1 with AI_ERROR set on failure.
ai_call_helper() {
    local task=$1 input=$2 output_file=${3:-}
    local raw="" rc=0 line

    AI_ERROR=""
    AI_STATUS=""
    AI_RAW=""
    if ! ai_resolve_config; then
        return 1
    fi
    if ! command -v python3 > /dev/null 2>&1; then
        AI_API_KEY=""
        AI_ERROR="python3 is required for AI commands but was not found"
        return 1
    fi

    raw=$(HOP_AI_TASK="$task" \
        HOP_AI_INPUT="$input" \
        HOP_AI_OUTPUT_FILE="$output_file" \
        HOP_AI_PROVIDER="$AI_PROVIDER" \
        HOP_AI_ENDPOINT="$AI_ENDPOINT" \
        HOP_AI_MODEL="$AI_MODEL" \
        HOP_AI_API_KEY="$AI_API_KEY" \
        python3 "$HOP_LIB_DIR/core/ai_request.py") || rc=$?
    AI_API_KEY=""
    if [ "$rc" -ne 0 ]; then
        AI_ERROR="AI request helper failed (exit ${rc})"
        return 1
    fi

    while IFS= read -r line || [ -n "$line" ]; do
        line=${line%$'\r'}
        case "$line" in
            status=*) AI_STATUS=${line#status=} ;;
            error=*) AI_ERROR=${line#error=} ;;
        esac
    done <<< "$raw"
    AI_RAW=$raw
    if [ "$AI_STATUS" != "ok" ]; then
        if [ -z "$AI_ERROR" ]; then
            AI_ERROR="AI request failed"
        fi
        return 1
    fi
    return 0
}

# Parse description through the configured provider and validate whatever
# fields the AI returned into AI_NAME, AI_USER, AI_HOST, AI_PORT, and
# AI_COMMENT. Fields the description does not provide stay empty and are listed
# in AI_MISSING_FIELDS so the form can merge partial drafts for review.
ai_parse_description() {
    local description=$1
    local line

    AI_ERROR=""
    AI_STATUS=""
    AI_NAME=""
    AI_USER=""
    AI_HOST=""
    AI_PORT=""
    AI_COMMENT=""
    AI_MISSING_FIELDS=""

    if [ -z "$description" ]; then
        AI_ERROR="Server description is empty"
        return 1
    fi
    if ! ai_call_helper draft "$description"; then
        return 1
    fi

    while IFS= read -r line || [ -n "$line" ]; do
        line=${line%$'\r'}
        case "$line" in
            name=*) AI_NAME=${line#name=} ;;
            user=*) AI_USER=${line#user=} ;;
            host=*) AI_HOST=${line#host=} ;;
            port=*) AI_PORT=${line#port=} ;;
            comment=*) AI_COMMENT=${line#comment=} ;;
        esac
    done <<< "$AI_RAW"
    AI_RAW=""

    if [ -z "$AI_NAME$AI_USER$AI_HOST$AI_PORT$AI_COMMENT" ]; then
        AI_ERROR="AI response did not include any connection fields"
        return 1
    fi
    if [ -n "$AI_NAME" ] && ! is_valid_name "$AI_NAME"; then
        AI_ERROR="AI returned an invalid connection name: ${AI_NAME} (start with a letter or digit; only letters, digits, . _ - allowed)"
        return 1
    fi
    if [ -n "$AI_USER" ] && ! is_valid_user "$AI_USER"; then
        AI_ERROR="AI returned an invalid user name: ${AI_USER} (only letters, digits, . _ - allowed)"
        return 1
    fi
    if [ -n "$AI_HOST" ] && ! is_valid_host "$AI_HOST"; then
        AI_ERROR="AI returned an invalid host: ${AI_HOST} (hostname or IPv4 only, must not start with -)"
        return 1
    fi
    if [ -n "$AI_PORT" ]; then
        if ! is_valid_port "$AI_PORT"; then
            AI_ERROR="AI returned an invalid port: ${AI_PORT} (expected 1-65535)"
            return 1
        fi
        AI_PORT=$((10#$AI_PORT))
    fi
    if [[ "$AI_COMMENT" == *$'\n'* || "$AI_COMMENT" == *$'\r'* ]]; then
        AI_ERROR="AI returned a comment that is not a single line"
        return 1
    fi
    if [[ "$AI_COMMENT" == *[[:cntrl:]]* ]]; then
        AI_ERROR="AI returned a comment containing control characters"
        return 1
    fi

    if [ -z "$AI_NAME" ]; then
        AI_MISSING_FIELDS="name"
    fi
    if [ -z "$AI_USER" ]; then
        AI_MISSING_FIELDS="${AI_MISSING_FIELDS:+${AI_MISSING_FIELDS}, }user"
    fi
    if [ -z "$AI_HOST" ]; then
        AI_MISSING_FIELDS="${AI_MISSING_FIELDS:+${AI_MISSING_FIELDS}, }host"
    fi
    if [ -z "$AI_PORT" ]; then
        AI_MISSING_FIELDS="${AI_MISSING_FIELDS:+${AI_MISSING_FIELDS}, }port"
    fi
    return 0
}

ai_require_complete_draft() {
    if [ -n "$AI_MISSING_FIELDS" ]; then
        AI_ERROR="AI response is missing required field(s): ${AI_MISSING_FIELDS}. Rephrase the description with the missing details."
        return 1
    fi
    return 0
}

ai_print_draft() {
    local term_width budget max_value comment_display name_display host_display user_display port_display
    term_width=$(visual_term_width)
    budget=$((term_width - 1))
    if [ "$budget" -lt 1 ]; then
        budget=1
    fi
    max_value=$((budget - 13))
    if [ "$max_value" -lt 1 ]; then
        max_value=1
    fi
    name_display=$(visual_fit_text "$AI_NAME" "$max_value")
    host_display=$(visual_fit_text "$AI_HOST" "$max_value")
    port_display=$(visual_fit_text "$AI_PORT" "$max_value")
    user_display=$(visual_fit_text "$AI_USER" "$max_value")
    if [ -n "$AI_COMMENT" ]; then
        comment_display=$(visual_fit_text "$AI_COMMENT" "$max_value")
    else
        comment_display="(none)"
    fi
    printf '\n'
    visual_screen_title "AI Draft" "preview"
    printf '%s\n' "$(visual_rule)"
    printf '  %s%-10s%s %s\n' "$GRAY" "Name" "$NC" "$name_display"
    printf '  %s%-10s%s %s\n' "$GRAY" "Host" "$NC" "$host_display"
    printf '  %s%-10s%s %s\n' "$GRAY" "Port" "$NC" "$port_display"
    printf '  %s%-10s%s %s\n' "$GRAY" "User" "$NC" "$user_display"
    printf '  %s%-10s%s %s\n' "$GRAY" "Comment" "$NC" "$comment_display"
    printf '\n'
}

# Draft, preview, confirm, and create. Returns 0 on success, 2 when the user
# declines confirmation, and 1 on error with AI_ERROR set.
ai_create_from_description() {
    local description=$1 answer=""
    AI_ERROR=""

    if [[ ! -t 0 || ! -t 1 ]]; then
        AI_ERROR="hop ai create requires an interactive terminal (use 'hop ai plan' for a preview)"
        return 1
    fi
    if ! ai_parse_description "$description"; then
        return 1
    fi
    if ! ai_require_complete_draft; then
        return 1
    fi

    if [ -f "${SCRIPTS_DIR}/ssh-${AI_NAME}" ]; then
        AI_ERROR="Connection ssh-${AI_NAME} already exists. Choose another name or use 'hop edit ${AI_NAME}'."
        return 1
    fi

    ai_print_draft
    printf 'Create this connection? [y/N]: '
    if ! IFS= read -r answer; then
        answer=""
    fi
    case "$answer" in
        y | Y) ;;
        *)
            printf 'Cancelled\n'
            return 2
            ;;
    esac

    profile_reset
    PROFILE_NAME=$AI_NAME
    PROFILE_USER=$AI_USER
    PROFILE_HOST=$AI_HOST
    PROFILE_PORT=$AI_PORT
    PROFILE_COMMENT=$AI_COMMENT
    PROFILE_AUTH="password"
    if ! install_profile_script keyring_store_interactive 1; then
        AI_ERROR=$CREATE_ERROR
        return 1
    fi

    log_success "Created script: ${SCRIPTS_DIR}/ssh-${AI_NAME}"
    echo "  Run: ssh-${AI_NAME} (password saved in the system keyring under service ${KEYRING_SERVICE_PREFIX}${AI_NAME})"
    return 0
}

# Print a one-line description of where an API key can come from.
ai_key_state() {
    if [ "${HOP_AI_API_KEY+x}" = "x" ]; then
        if [ -n "$HOP_AI_API_KEY" ]; then
            printf 'environment'
        else
            printf 'environment (empty)'
        fi
        return 0
    fi
    local stored=""
    if keyring_available && stored=$(keyring_lookup "$AI_KEYRING_NAME" 2> /dev/null) && [ -n "$stored" ]; then
        stored=""
        printf 'keyring (service %s%s)' "$KEYRING_SERVICE_PREFIX" "$AI_KEYRING_NAME"
    else
        stored=""
        printf 'not set (remote endpoints require one; loopback endpoints may run keyless)'
    fi
}

ai_status_command() {
    local term_width budget provider endpoint model provider_source endpoint_source model_source key_state
    term_width=$(visual_term_width)
    budget=$((term_width - 1))
    if [ "$budget" -lt 1 ]; then
        budget=1
    fi
    if ! provider=$(settings_get ai_provider); then die "$SETTING_ERROR"; fi
    if ! endpoint=$(settings_get ai_endpoint); then die "$SETTING_ERROR"; fi
    if ! model=$(settings_get ai_model); then die "$SETTING_ERROR"; fi
    settings_lookup ai_provider; provider_source=${SETTING_SOURCES[$SETTING_INDEX]}
    settings_lookup ai_endpoint; endpoint_source=${SETTING_SOURCES[$SETTING_INDEX]}
    settings_lookup ai_model; model_source=${SETTING_SOURCES[$SETTING_INDEX]}
    if [ -z "$provider" ]; then provider="not set"; fi
    if [ -z "$endpoint" ]; then endpoint="not set"; fi
    if [ -z "$model" ]; then model="not set"; fi
    key_state=$(ai_key_state)

    printf '\n'
    visual_screen_title "AI Status"
    printf '%s\n' "$(visual_rule)"

    local -a labels=(Provider Endpoint Model)
    local -a values=("$provider" "$endpoint" "$model")
    local -a sources=("$provider_source" "$endpoint_source" "$model_source")
    local i value_width value_display source_display max_value key_display
    for i in "${!labels[@]}"; do
        source_display=$(visual_fit_text "${sources[$i]}" "$((budget - 14))")
        max_value=$((budget - 13 - 1 - ${#source_display}))
        if [ "$max_value" -lt 1 ]; then
            max_value=1
        fi
        value_width=30
        if [ "$value_width" -gt "$max_value" ]; then
            value_width=$max_value
        fi
        value_display=$(visual_fit_text "${values[$i]}" "$value_width")
        printf '  %s%-10s%s %-*s %s%s%s\n' "$GRAY" "${labels[$i]}" "$NC" "$value_width" "$value_display" "$GRAY" "$source_display" "$NC"
    done
    key_display=$(visual_fit_text "$key_state" "$((budget - 13))")
    printf '  %s%-10s%s %s\n' "$GRAY" "API key" "$NC" "$key_display"
    printf '\n'
}

ai_key_set_command() {
    if [[ ! -t 0 ]]; then
        log_error "Reading the AI API key requires a terminal (or set HOP_AI_API_KEY)"
        return 1
    fi
    if ! keyring_available; then
        log_error "$(keyring_missing_hint)"
        return 1
    fi
    local key=""
    printf 'AI API key (hidden): '
    if ! IFS= read -r -s key; then
        printf '\n'
        log_error "Failed to read the AI API key"
        return 1
    fi
    printf '\n'
    if [ -z "$key" ]; then
        log_error "AI API key is empty"
        return 1
    fi
    if ! keyring_store_password "$AI_KEYRING_NAME" "$key"; then
        key=""
        log_error "Failed to store the AI API key: ${KEYRING_STORE_OUTPUT}"
        return 1
    fi
    key=""
    log_success "Stored AI API key in the system keyring (service ${KEYRING_SERVICE_PREFIX}${AI_KEYRING_NAME})"
    return 0
}

ai_key_clear_command() {
    local rc=0
    keyring_delete "$AI_KEYRING_NAME" || rc=$?
    if [ "$rc" -eq 0 ]; then
        log_success "Removed AI API key from the system keyring"
        return 0
    fi
    if [ "$rc" -eq 2 ]; then
        echo "No AI API key stored"
        return 0
    fi
    log_error "Failed to remove AI API key: ${KEYRING_DELETE_OUTPUT}"
    return 1
}

ai_key_command() {
    if [ $# -ne 1 ]; then
        die "Usage: hop ai key <set|clear|status>"
    fi
    case "$1" in
        set)
            ai_key_set_command
            return $?
            ;;
        clear)
            ai_key_clear_command
            return $?
            ;;
        status)
            printf 'AI API key: %s\n' "$(ai_key_state)"
            return 0
            ;;
        *)
            die "Unknown ai key command: $1 (run 'hop ai --help')"
            ;;
    esac
}

ai_script() {
    if [ $# -eq 0 ]; then
        show_ai_help
        return 0
    fi
    local action=$1
    shift
    case "$action" in
        -h | --help)
            show_ai_help
            return 0
            ;;
        plan)
            if [ $# -ne 1 ]; then
                die "Usage: hop ai plan \"<description>\""
            fi
            if ! ai_parse_description "$1"; then
                die "$AI_ERROR"
            fi
            if ! ai_require_complete_draft; then
                die "$AI_ERROR"
            fi
            ai_print_draft
            return 0
            ;;
        create)
            if [ $# -ne 1 ]; then
                die "Usage: hop ai create \"<description>\""
            fi
            local rc=0
            ai_create_from_description "$1" || rc=$?
            if [ "$rc" -eq 2 ]; then
                return 0
            fi
            if [ "$rc" -ne 0 ]; then
                die "${AI_ERROR:-AI create failed}"
            fi
            return 0
            ;;
        diagnose)
            if [ $# -ne 1 ]; then
                die "Usage: hop ai diagnose \"<name|index>\""
            fi
            ai_diagnose_command "$1"
            return $?
            ;;
        explain)
            ai_explain_command "$@"
            return $?
            ;;
        status)
            if [ $# -ne 0 ]; then
                die "Usage: hop ai status"
            fi
            ai_status_command
            return 0
            ;;
        key)
            ai_key_command "$@"
            return $?
            ;;
        *)
            die "Unknown ai command: ${action} (run 'hop ai --help')"
            ;;
    esac
}
