#!/bin/bash
# hop - Server Form Flow
# Key loop for the add/edit form and the menu actions that save or delete.

set -euo pipefail

form_run() {
    if [ ! -t 0 ] || [ ! -t 1 ]; then
        log_error "Server form requires an interactive terminal"
        return 1
    fi
    visual_scroll_past_prompt_marks
    local field_count=${#FORM_FIELD_LABELS[@]}
    local row_count=$field_count
    local original_stty=""
    original_stty=$(stty -g 2> /dev/null || true)
    # Hide terminal echo so pasted secrets are not echoed between key reads,
    # and disable IXON so Ctrl+S reaches the form instead of pausing output.
    stty -echo -ixon 2> /dev/null || true

    _hop_form_restore() {
        trap - WINCH
        if [ -n "$original_stty" ]; then
            stty "$original_stty" 2> /dev/null || true
        fi
        if [ -t 1 ]; then
            printf '\033[?25h'
        fi
    }
    _hop_form_interrupt() {
        _hop_form_restore
        printf '\033[H\033[J'
        exit 130
    }

    trap _hop_form_interrupt INT TERM
    FORM_RESIZE_PENDING=0
    trap 'FORM_RESIZE_PENDING=1' WINCH
    printf '\033[?25l'

    local result=2 key choice need_render=1 last_width current_width
    last_width=$(visual_term_width)
    while true; do
        if [ "$need_render" -eq 1 ]; then
            form_render
            need_render=0
            last_width=$(visual_term_width)
        fi
        key=$(read_key_raw 1)
        if [ "${FORM_RESIZE_PENDING:-0}" -eq 1 ]; then
            FORM_RESIZE_PENDING=0
            last_width=$(visual_term_width)
            printf '\033[2J'
            need_render=1
            if [ "$key" = "TIMEOUT" ]; then
                continue
            fi
        fi
        if [ "$key" = "TIMEOUT" ]; then
            current_width=$(visual_term_width)
            if [ "$current_width" != "$last_width" ]; then
                last_width=$current_width
                printf '\033[2J'
                need_render=1
            fi
            continue
        fi
        need_render=1
        if [ "$FORM_CONFIRM" = "delete" ]; then
            if [ "$key" = "CHAR:y" ] || [ "$key" = "CHAR:Y" ]; then
                result=3
                break
            fi
            FORM_CONFIRM=""
            continue
        fi
        if [ "$key" = "QUIT" ]; then
            result=2
            break
        fi
        if [ "$key" = "REVEAL" ]; then
            if [ "$FORM_SELECTED" -lt "$field_count" ] && [ "${FORM_FIELD_SECRET[$FORM_SELECTED]}" = "1" ] && [ -n "${FORM_FIELD_VALUES[$FORM_SELECTED]}" ]; then
                if [ "$FORM_REVEAL" -eq 1 ]; then
                    FORM_REVEAL=0
                else
                    FORM_REVEAL=1
                fi
                FORM_MESSAGE=""
                FORM_MESSAGE_KIND=""
            fi
            continue
        fi
        if [ "$key" = "ESC" ]; then
            result=2
            break
        fi

        local shortcut_action="" candidate action_enabled=0
        case "$key" in
            CTRL_S) shortcut_action="save" ;;
            CTRL_A) shortcut_action="draft" ;;
            CTRL_D) shortcut_action="delete" ;;
            CTRL_R) shortcut_action="reset" ;;
        esac
        if [ -n "$shortcut_action" ]; then
            for candidate in "${FORM_ACTION_KEYS[@]}"; do
                if [ "$candidate" = "$shortcut_action" ]; then
                    action_enabled=1
                fi
            done
            if [ "$action_enabled" -eq 1 ]; then
                case "$shortcut_action" in
                    save)
                        if "$FORM_VALIDATE_FN"; then
                            result=0
                            break
                        fi
                        ;;
                    delete)
                        FORM_CONFIRM="delete"
                        FORM_MESSAGE=""
                        FORM_MESSAGE_KIND=""
                        ;;
                    draft)
                        if [ -n "$FORM_DRAFT_FN" ]; then
                            "$FORM_DRAFT_FN"
                        fi
                        ;;
                    reset)
                        if [ -n "$FORM_RESET_FN" ]; then
                            "$FORM_RESET_FN"
                        fi
                        ;;
                esac
                continue
            fi
        fi

        if [ "$FORM_SELECTED" -lt "$field_count" ]; then
            local idx=$FORM_SELECTED value
            case "$key" in
                UP)
                    FORM_SELECTED=$(((FORM_SELECTED - 1 + row_count) % row_count))
                    FORM_REVEAL=0
                    ;;
                DOWN | TAB | ENTER)
                    FORM_SELECTED=$(((FORM_SELECTED + 1) % row_count))
                    FORM_REVEAL=0
                    ;;
                TOP)
                    FORM_SELECTED=0
                    FORM_REVEAL=0
                    ;;
                BOTTOM)
                    FORM_SELECTED=$((row_count - 1))
                    FORM_REVEAL=0
                    ;;
                BACKSPACE)
                    value=${FORM_FIELD_VALUES[$idx]}
                    if [ -n "$value" ]; then
                        FORM_FIELD_VALUES[$idx]=${value%?}
                    fi
                    if [ -z "${FORM_FIELD_VALUES[$idx]}" ]; then
                        FORM_REVEAL=0
                    fi
                    FORM_MESSAGE=""
                    FORM_MESSAGE_KIND=""
                    ;;
                CHAR:*)
                    choice=${key#CHAR:}
                    FORM_FIELD_VALUES[$idx]="${FORM_FIELD_VALUES[$idx]}${choice}"
                    FORM_MESSAGE=""
                    FORM_MESSAGE_KIND=""
                    ;;
            esac
            continue
        fi

    done

    _hop_form_restore
    printf '\033[H\033[J'
    trap - INT TERM
    return "$result"
}

# Fill Name, Host, Port, User, and Comment from the Describe field through the
# configured AI provider. Errors stay in the form so the user can adjust.
form_draft_ai() {
    local description idx key missing=""
    description=$(form_value description)
    if [ -z "$description" ]; then
        FORM_MESSAGE="describe: enter a server description first"
        FORM_MESSAGE_KIND="error"
        return 0
    fi
    FORM_MESSAGE="Drafting with AI..."
    FORM_MESSAGE_KIND="notice"
    form_render
    if ! ai_parse_description "$description"; then
        FORM_MESSAGE="ai: ${AI_ERROR}"
        FORM_MESSAGE_KIND="error"
        return 0
    fi
    for idx in "${!FORM_FIELD_KEYS[@]}"; do
        key=${FORM_FIELD_KEYS[$idx]}
        case "$key" in
            name)
                if [ -n "$AI_NAME" ]; then FORM_FIELD_VALUES[$idx]=$AI_NAME; fi
                ;;
            host)
                if [ -n "$AI_HOST" ]; then FORM_FIELD_VALUES[$idx]=$AI_HOST; fi
                ;;
            port)
                if [ -n "$AI_PORT" ]; then FORM_FIELD_VALUES[$idx]=$AI_PORT; fi
                ;;
            user)
                if [ -n "$AI_USER" ]; then FORM_FIELD_VALUES[$idx]=$AI_USER; fi
                ;;
            comment)
                if [ -n "$AI_COMMENT" ]; then FORM_FIELD_VALUES[$idx]=$AI_COMMENT; fi
                ;;
        esac
    done
    for idx in "${!FORM_FIELD_KEYS[@]}"; do
        key=${FORM_FIELD_KEYS[$idx]}
        case "$key" in
            name | host | port | user)
                if [ -z "$(form_value "$key")" ]; then
                    missing="${missing:+${missing}, }${key}"
                fi
                ;;
        esac
    done
    if [ -n "$missing" ]; then
        FORM_MESSAGE="AI draft applied · still needed: ${missing}"
    else
        FORM_MESSAGE="AI draft applied · review fields and enter the password"
    fi
    FORM_MESSAGE_KIND="notice"
    return 0
}

menu_add_flow() {
    form_build_add
    local rc=0
    form_run || rc=$?
    if [ "$rc" -eq 0 ]; then
        local name host port user password comment
        name=$(form_value name)
        host=$(form_value host)
        port=$(form_value port)
        user=$(form_value user)
        password=$(form_value password)
        comment=$(form_value comment)
        form_clear_secrets
        if ! create_script_with_password "$name" "$user" "$host" "$port" "$comment" "$password"; then
            log_error "$CREATE_ERROR"
            return 1
        fi
        return 0
    fi
    form_clear_secrets
    if [ "$rc" -eq 2 ]; then
        return 2
    fi
    return 0
}

menu_edit_flow() {
    local name=$1
    form_build_edit "$name"
    local rc=0
    form_run || rc=$?
    if [ "$rc" -eq 0 ]; then
        local host port user password comment
        host=$(form_value host)
        port=$(form_value port)
        user=$(form_value user)
        password=$(form_value password)
        comment=$(form_value comment)
        form_clear_secrets
        if ! update_script_from_form "$name" "$user" "$host" "$port" "$comment" "$password"; then
            log_error "$UPDATE_ERROR"
            return 1
        fi
        return 0
    fi
    form_clear_secrets
    if [ "$rc" -eq 3 ]; then
        delete_script_execute "$name" || {
            log_error "$DELETE_ERROR"
            return 1
        }
        return 0
    fi
    if [ "$rc" -eq 2 ]; then
        return 2
    fi
    return 0
}

form_clear_secrets() {
    local i
    for i in "${!FORM_FIELD_KEYS[@]}"; do
        if [ "${FORM_FIELD_SECRET[$i]}" = "1" ]; then
            FORM_FIELD_VALUES[$i]=""
        fi
    done
}
