#!/bin/bash
# hop - Server Form
# Full-screen add/edit form. Arrow keys move between fields, typing edits the
# selected field inline, and footer shortcuts run the actions.

set -euo pipefail

FORM_MODE=""
FORM_NAME=""
FORM_TITLE=""
FORM_SECTION_TITLE=""
FORM_LABEL_WIDTH=17
FORM_VALIDATE_FN="form_validate_save"
FORM_RESET_FN=""
FORM_DRAFT_FN=""
FORM_ORIGINAL_AUTH=""
FORM_FIELD_LABELS=()
FORM_FIELD_KEYS=()
FORM_FIELD_SECTIONS=()
FORM_FIELD_VALUES=()
FORM_FIELD_HINTS=()
FORM_FIELD_SECRET=()
FORM_FIELD_REQUIRED=()
FORM_SAVED_NAME=""
FORM_ACTION_LABELS=()
FORM_ACTION_KEYS=()
FORM_SELECTED=0
FORM_MESSAGE=""
FORM_MESSAGE_KIND=""
FORM_CONFIRM=""
FORM_REVEAL=0

form_build_add() {
    FORM_MODE="add"
    FORM_NAME=""
    FORM_TITLE="add server"
    FORM_SECTION_TITLE="Server"
    FORM_LABEL_WIDTH=17
    FORM_VALIDATE_FN="form_validate_save"
    FORM_RESET_FN=""
    FORM_DRAFT_FN="form_draft_ai"
    FORM_ORIGINAL_AUTH=""
    FORM_FIELD_SECTIONS=(
        Server Server Server Server Server Server
        Authentication Authentication Authentication Authentication
        Network Network Network Network Network
        Forwards Forwards Forwards
        Organization Organization
        Advanced Advanced Advanced
    )
    FORM_FIELD_LABELS=(
        Describe Name Host Port User Comment
        Auth "Identity file" Certificate Password
        ProxyJump "Connect timeout" Keepalive Compression "Agent forward"
        "Local forward" "Remote forward" "Dynamic forward"
        Group Tags
        "SSH options" "Warn %" "Crit %"
    )
    FORM_FIELD_KEYS=(
        description name host port user comment
        auth identity certificate password
        proxy_jump connect_timeout keepalive compression agent_forward
        local_forward remote_forward dynamic_forward
        group tags
        options warn_pct crit_pct
    )
    FORM_FIELD_VALUES=(
        "" "" "" "22" "${USER:-}" ""
        "password" "" "" ""
        "" "" "" "off" "off"
        "" "" ""
        "" ""
        ""
    )
    FORM_FIELD_HINTS=(
        "plain English, then Ctrl+A to draft" "myserver" "192.168.1.100" "22" "login user" "optional note"
        "password | key | agent" "~/.ssh/id_ed25519 (key auth)" "optional, key auth only" "required for password auth · stored in keyring"
        "user@bastion:22 (optional)" "seconds, 1-3600 (optional)" "seconds, 1-86400 (optional)" "on | off" "on | off"
        "local:host:port; ... optional" "remote:host:port; ... optional" "port; ... optional"
        "optional group" "comma-separated tags"
        "Key=Value; Key=Value" "1-99, blank uses global" "1-100, blank uses global"
    )
    FORM_FIELD_SECRET=(0 0 0 0 0 0 0 0 0 1 0 0 0 0 0 0 0 0 0 0 0 0 0)
    FORM_FIELD_REQUIRED=(0 1 1 1 1 0 1 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0)
    FORM_SAVED_NAME=""
    FORM_ACTION_LABELS=(Save "AI Draft" Cancel)
    FORM_ACTION_KEYS=(save draft cancel)
    FORM_SELECTED=0
    FORM_MESSAGE=""
    FORM_MESSAGE_KIND=""
    FORM_CONFIRM=""
    FORM_REVEAL=0
}

form_build_edit() {
    local name=$1
    local script_file="${SCRIPTS_DIR}/ssh-${name}"
    local user host port note auth identity certificate proxy_jump
    local connect_timeout keepalive compression agent_forward warn_pct crit_pct group tags
    local local_forward="" remote_forward="" dynamic_forward="" options=""
    local item

    profile_load_from_script "$script_file"
    user=${PROFILE_USER:-}
    host=${PROFILE_HOST:-}
    port=${PROFILE_PORT:-22}
    note=${PROFILE_COMMENT:-}
    auth=${PROFILE_AUTH:-password}
    identity=${PROFILE_IDENTITY:-}
    certificate=${PROFILE_CERTIFICATE:-}
    proxy_jump=${PROFILE_PROXY_JUMP:-}
    connect_timeout=${PROFILE_CONNECT_TIMEOUT:-}
    keepalive=${PROFILE_KEEPALIVE:-}
    compression=${PROFILE_COMPRESSION:-off}
    agent_forward=${PROFILE_AGENT_FORWARD:-off}
    warn_pct=${PROFILE_WARN_PCT:-}
    crit_pct=${PROFILE_CRIT_PCT:-}
    group=${PROFILE_GROUP:-}
    tags=${PROFILE_TAGS:-}
    if [ -z "$port" ]; then
        port=22
    fi
    if [ -z "$compression" ]; then
        compression="off"
    fi
    if [ -z "$agent_forward" ]; then
        agent_forward="off"
    fi
    for item in ${PROFILE_FORWARD_LOCAL[@]+"${PROFILE_FORWARD_LOCAL[@]}"}; do
        local_forward="${local_forward:+${local_forward}; }${item}"
    done
    for item in ${PROFILE_FORWARD_REMOTE[@]+"${PROFILE_FORWARD_REMOTE[@]}"}; do
        remote_forward="${remote_forward:+${remote_forward}; }${item}"
    done
    for item in ${PROFILE_FORWARD_DYNAMIC[@]+"${PROFILE_FORWARD_DYNAMIC[@]}"}; do
        dynamic_forward="${dynamic_forward:+${dynamic_forward}; }${item}"
    done
    for item in ${PROFILE_OPTIONS[@]+"${PROFILE_OPTIONS[@]}"}; do
        options="${options:+${options}; }${item}"
    done

    local shown_name=$name
    if [ "${#shown_name}" -gt 24 ]; then
        shown_name="${shown_name:0:23}…"
    fi
    FORM_MODE="edit"
    FORM_NAME=$name
    FORM_TITLE="edit server · ${shown_name}"
    FORM_SECTION_TITLE="Server"
    FORM_LABEL_WIDTH=17
    FORM_VALIDATE_FN="form_validate_save"
    FORM_RESET_FN=""
    FORM_DRAFT_FN=""
    FORM_ORIGINAL_AUTH=$auth
    FORM_FIELD_SECTIONS=(
        Server Server Server Server
        Authentication Authentication Authentication Authentication
        Network Network Network Network Network
        Forwards Forwards Forwards
        Organization Organization
        Advanced Advanced Advanced
    )
    FORM_FIELD_LABELS=(
        Host Port User Comment
        Auth "Identity file" Certificate Password
        ProxyJump "Connect timeout" Keepalive Compression "Agent forward"
        "Local forward" "Remote forward" "Dynamic forward"
        Group Tags
        "SSH options" "Warn %" "Crit %"
    )
    FORM_FIELD_KEYS=(
        host port user comment
        auth identity certificate password
        proxy_jump connect_timeout keepalive compression agent_forward
        local_forward remote_forward dynamic_forward
        group tags
        options warn_pct crit_pct
    )
    FORM_FIELD_VALUES=(
        "$host" "$port" "$user" "$note"
        "$auth" "$identity" "$certificate" ""
        "$proxy_jump" "$connect_timeout" "$keepalive" "$compression" "$agent_forward"
        "$local_forward" "$remote_forward" "$dynamic_forward"
        "$group" "$tags"
        "$options" "$warn_pct" "$crit_pct"
    )
    FORM_FIELD_HINTS=(
        "192.168.1.100" "22" "login user" "optional note"
        "password | key | agent" "~/.ssh/id_ed25519 (key auth)" "optional, key auth only" "leave blank unless changing"
        "user@bastion:22 (optional)" "seconds, 1-3600 (optional)" "seconds, 1-86400 (optional)" "on | off" "on | off"
        "local:host:port; ... optional" "remote:host:port; ... optional" "port; ... optional"
        "optional group" "comma-separated tags"
        "Key=Value; Key=Value" "1-99, blank uses global" "1-100, blank uses global"
    )
    FORM_FIELD_SECRET=(0 0 0 0 0 0 0 1 0 0 0 0 0 0 0 0 0 0 0 0 0)
    FORM_FIELD_REQUIRED=(1 1 1 0 1 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0)
    FORM_SAVED_NAME=""
    FORM_ACTION_LABELS=(Save "Delete server" Cancel)
    FORM_ACTION_KEYS=(save delete cancel)
    FORM_SELECTED=0
    FORM_MESSAGE=""
    FORM_MESSAGE_KIND=""
    FORM_CONFIRM=""
    FORM_REVEAL=0
}

form_value() {
    local wanted=$1 i
    for i in "${!FORM_FIELD_KEYS[@]}"; do
        if [ "${FORM_FIELD_KEYS[$i]}" = "$wanted" ]; then
            printf '%s' "${FORM_FIELD_VALUES[$i]}"
            return 0
        fi
    done
    return 1
}

# Load the current form field values into PROFILE_* globals for validation
# and saving. The password field is handled separately because it is a secret.
form_profile_from_fields() {
    local item
    profile_reset
    if [ "$FORM_MODE" = "add" ]; then
        PROFILE_NAME=$(form_value name)
    else
        PROFILE_NAME=$FORM_NAME
    fi
    PROFILE_USER=$(form_value user)
    PROFILE_HOST=$(form_value host)
    PROFILE_PORT=$(form_value port)
    PROFILE_COMMENT=$(form_value comment)
    PROFILE_AUTH=$(form_value auth)
    PROFILE_IDENTITY=$(form_value identity)
    PROFILE_CERTIFICATE=$(form_value certificate)
    PROFILE_PROXY_JUMP=$(form_value proxy_jump)
    PROFILE_CONNECT_TIMEOUT=$(form_value connect_timeout)
    PROFILE_KEEPALIVE=$(form_value keepalive)
    PROFILE_COMPRESSION=$(form_value compression)
    PROFILE_AGENT_FORWARD=$(form_value agent_forward)
    PROFILE_WARN_PCT=$(form_value warn_pct)
    PROFILE_CRIT_PCT=$(form_value crit_pct)
    PROFILE_GROUP=$(form_value group)
    PROFILE_TAGS=$(form_value tags)

    PROFILE_OPTIONS=()
    while IFS= read -r item; do
        PROFILE_OPTIONS+=("$item")
    done < <(profile_split_semicolon "$(form_value options)")

    PROFILE_FORWARD_LOCAL=()
    while IFS= read -r item; do
        PROFILE_FORWARD_LOCAL+=("$item")
    done < <(profile_split_semicolon "$(form_value local_forward)")

    PROFILE_FORWARD_REMOTE=()
    while IFS= read -r item; do
        PROFILE_FORWARD_REMOTE+=("$item")
    done < <(profile_split_semicolon "$(form_value remote_forward)")

    PROFILE_FORWARD_DYNAMIC=()
    while IFS= read -r item; do
        PROFILE_FORWARD_DYNAMIC+=("$item")
    done < <(profile_split_semicolon "$(form_value dynamic_forward)")
}

# Move the selection to the field named by the validation error prefix. The
# message format is part of the internal validation contract ("<field>: ...").
form_focus_error_field() {
    local prefix field_key i
    prefix=${FORM_MESSAGE%%:*}
    field_key=$(printf '%s' "$prefix" | tr '[:upper:]' '[:lower:]' | tr ' ' '_')
    case "$field_key" in
        proxyjump) field_key="proxy_jump" ;;
    esac
    for i in "${!FORM_FIELD_KEYS[@]}"; do
        if [ "${FORM_FIELD_KEYS[$i]}" = "$field_key" ]; then
            FORM_SELECTED=$i
            FORM_REVEAL=0
            return 0
        fi
    done
    return 0
}

form_validate_save() {
    local name password
    FORM_MESSAGE_KIND="error"
    if [ "$FORM_MODE" = "add" ]; then
        name=$(form_value name)
        if ! is_valid_name "$name"; then
            FORM_MESSAGE="name: letters, digits, . _ - only (start alphanumeric)"
            return 1
        fi
        if [ -f "${SCRIPTS_DIR}/ssh-${name}" ]; then
            FORM_MESSAGE="name: ssh-${name} already exists; use Edit to change it"
            return 1
        fi
    else
        name=$FORM_NAME
    fi

    form_profile_from_fields
    if ! profile_validate; then
        FORM_MESSAGE=$PROFILE_ERROR
        return 1
    fi

    password=$(form_value password)
    if [ "$PROFILE_AUTH" = "password" ]; then
        if [ "$FORM_MODE" = "add" ] && [ -z "$password" ]; then
            FORM_MESSAGE="password: required (stored in the system keyring)"
            return 1
        fi
        if [ "$FORM_MODE" = "edit" ] && [ -z "$password" ] && [ "$FORM_ORIGINAL_AUTH" != "password" ]; then
            FORM_MESSAGE="password: required when switching to password authentication"
            return 1
        fi
    elif [ -n "$password" ]; then
        FORM_MESSAGE="password: only used with password authentication"
        return 1
    fi

    FORM_MESSAGE=""
    FORM_MESSAGE_KIND=""
    return 0
}

# Result: 0 save, 2 cancel, 3 delete.
