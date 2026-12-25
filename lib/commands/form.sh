#!/bin/bash
# hop - Server Form
# Full-screen add/edit form. Arrow keys move between fields, typing edits the
# selected field inline, Enter advances, and footer shortcuts run the actions.

set -euo pipefail

FORM_MODE=""
FORM_NAME=""
FORM_TITLE=""
FORM_SECTION_TITLE=""
FORM_LABEL_WIDTH=10
FORM_VALIDATE_FN="form_validate_save"
FORM_RESET_FN=""
FORM_DRAFT_FN=""
FORM_FIELD_LABELS=()
FORM_FIELD_KEYS=()
FORM_FIELD_SECTIONS=()
FORM_FIELD_VALUES=()
FORM_FIELD_HINTS=()
FORM_FIELD_SECRET=()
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
    FORM_LABEL_WIDTH=10
    FORM_VALIDATE_FN="form_validate_save"
    FORM_RESET_FN=""
    FORM_DRAFT_FN="form_draft_ai"
    FORM_FIELD_SECTIONS=()
    FORM_FIELD_LABELS=(Describe Name Host Port User Password Comment)
    FORM_FIELD_KEYS=(description name host port user password comment)
    FORM_FIELD_VALUES=("" "" "" "22" "${USER:-}" "" "")
    FORM_FIELD_HINTS=("plain English, then Ctrl+A to draft" "myserver" "192.168.1.100" "22" "login user" "stored in the system keyring" "optional note")
    FORM_FIELD_SECRET=(0 0 0 0 0 1 0)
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
    load_script_metadata "$script_file"
    local user=${SCRIPT_TARGET_USER:-}
    local host=${SCRIPT_TARGET_HOST:-}
    local port=${SCRIPT_TARGET_PORT:-22}
    local note=${SCRIPT_NOTE:-}
    if [ -z "$port" ]; then
        port=22
    fi
    local shown_name=$name
    if [ "${#shown_name}" -gt 24 ]; then
        shown_name="${shown_name:0:23}…"
    fi
    FORM_MODE="edit"
    FORM_NAME=$name
    FORM_TITLE="edit server · ${shown_name}"
    FORM_SECTION_TITLE="Server"
    FORM_LABEL_WIDTH=10
    FORM_VALIDATE_FN="form_validate_save"
    FORM_RESET_FN=""
    FORM_DRAFT_FN=""
    FORM_FIELD_SECTIONS=()
    FORM_FIELD_LABELS=(Host Port User Password Comment)
    FORM_FIELD_KEYS=(host port user password comment)
    FORM_FIELD_VALUES=("$host" "$port" "$user" "" "$note")
    FORM_FIELD_HINTS=("192.168.1.100" "22" "login user" "leave blank to keep current" "optional note")
    FORM_FIELD_SECRET=(0 0 0 1 0)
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

form_validate_save() {
    local name host port user password comment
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
    host=$(form_value host)
    if ! is_valid_host "$host"; then
        FORM_MESSAGE="host: hostname or IPv4, no spaces, no leading -"
        return 1
    fi
    port=$(form_value port)
    if ! is_valid_port "$port"; then
        FORM_MESSAGE="port: enter a number from 1 to 65535"
        return 1
    fi
    user=$(form_value user)
    if ! is_valid_user "$user"; then
        FORM_MESSAGE="user: letters, digits, . _ - only"
        return 1
    fi
    password=$(form_value password)
    if [ "$FORM_MODE" = "add" ] && [ -z "$password" ]; then
        FORM_MESSAGE="password: required (stored in the system keyring)"
        return 1
    fi
    comment=$(form_value comment)
    if [[ "$comment" == *$'\n'* || "$comment" == *$'\r'* ]]; then
        FORM_MESSAGE="comment: must be a single line"
        return 1
    fi
    FORM_MESSAGE=""
    FORM_MESSAGE_KIND=""
    return 0
}

# Result: 0 save, 2 cancel, 3 delete.
