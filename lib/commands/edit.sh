#!/bin/bash
# hop - edit command
# Structured profile editing by default (full-screen form or field flags);
# `hop edit --raw` opens the generated ssh script in $EDITOR.

set -euo pipefail

show_edit_help() {
    cat << 'EOF'
Usage: hop edit <index|name> [options]
       hop edit --raw <index|name>

Edit a connection profile. On a terminal with no field options, the full-screen
Edit form opens with every profile field. With field options, only the given
fields change. `--raw` opens the generated ssh-<name> script in $EDITOR
(default: nano) for advanced manual edits.

Field options:
  -p, --port N                 SSH port
      --user NAME              SSH login user
      --host HOST              Hostname or IPv4 address
      --auth MODE              password, key, or agent
      --identity PATH          private key file (required for key auth)
      --certificate PATH       OpenSSH certificate file (key auth only)
      --proxy-jump TARGET      ProxyJump target (empty string clears it)
      --connect-timeout N      ConnectTimeout seconds (empty clears it)
      --keepalive N            ServerAliveInterval seconds (empty clears it)
      --compression on|off     SSH compression
      --agent-forward on|off   Forward ssh-agent
      --warn-pct N             Per-host warning threshold override (empty clears)
      --crit-pct N             Per-host critical threshold override (empty clears)
      --set KEY=VALUE          Set user, host, port, auth, identity, certificate,
                               proxy-jump, connect-timeout, keepalive, compression,
                               agent-forward, group, tags, comment, warn-pct, or
                               crit-pct; repeatable (passwords are rejected)
      --local-forward SPEC     Replace LocalForward list; repeatable
      --remote-forward SPEC    Replace RemoteForward list; repeatable
      --dynamic-forward SPEC   Replace DynamicForward list; repeatable
      --clear-forwards         Remove all port forwards
      --ssh-option KEY=VALUE   Replace extra ssh -o options; repeatable
      --clear-options          Remove all extra ssh options
      --group NAME             Group label
      --tags LIST              Comma-separated tags
      --comment TEXT           Note (empty string clears it)
      --raw                    Open the generated script in $EDITOR
  -h, --help                   Show this help

Switching from key/agent to password authentication prompts for the password
on a terminal and stores it in the system keyring. Switching between key and
password/agent authentication may also require clearing both identity and
certificate with --identity "" --certificate "".
EOF
}

# Apply CLI_SET flags onto the currently loaded PROFILE_* globals.
profile_apply_cli_updates() {
    if [ "$CLI_PORT_SET" -eq 1 ]; then PROFILE_PORT=$CLI_PORT; fi
    if [ "$CLI_USER_SET" -eq 1 ]; then PROFILE_USER=$CLI_USER; fi
    if [ "$CLI_HOST_SET" -eq 1 ]; then PROFILE_HOST=$CLI_HOST; fi
    if [ "$CLI_AUTH_SET" -eq 1 ]; then PROFILE_AUTH=$CLI_AUTH; fi
    if [ "$CLI_IDENTITY_SET" -eq 1 ]; then PROFILE_IDENTITY=$CLI_IDENTITY; fi
    if [ "$CLI_CERTIFICATE_SET" -eq 1 ]; then PROFILE_CERTIFICATE=$CLI_CERTIFICATE; fi
    if [ "$CLI_PROXY_JUMP_SET" -eq 1 ]; then PROFILE_PROXY_JUMP=$CLI_PROXY_JUMP; fi
    if [ "$CLI_CONNECT_TIMEOUT_SET" -eq 1 ]; then PROFILE_CONNECT_TIMEOUT=$CLI_CONNECT_TIMEOUT; fi
    if [ "$CLI_KEEPALIVE_SET" -eq 1 ]; then PROFILE_KEEPALIVE=$CLI_KEEPALIVE; fi
    if [ "$CLI_COMPRESSION_SET" -eq 1 ]; then PROFILE_COMPRESSION=$CLI_COMPRESSION; fi
    if [ "$CLI_AGENT_FORWARD_SET" -eq 1 ]; then PROFILE_AGENT_FORWARD=$CLI_AGENT_FORWARD; fi
    if [ "$CLI_WARN_PCT_SET" -eq 1 ]; then PROFILE_WARN_PCT=$CLI_WARN_PCT; fi
    if [ "$CLI_CRIT_PCT_SET" -eq 1 ]; then PROFILE_CRIT_PCT=$CLI_CRIT_PCT; fi
    if [ "$CLI_GROUP_SET" -eq 1 ]; then PROFILE_GROUP=$CLI_GROUP; fi
    if [ "$CLI_TAGS_SET" -eq 1 ]; then PROFILE_TAGS=$CLI_TAGS; fi
    if [ "$CLI_COMMENT_SET" -eq 1 ]; then PROFILE_COMMENT=$CLI_COMMENT; fi
    if [ "$CLI_CLEAR_FORWARDS" -eq 1 ]; then
        PROFILE_FORWARD_LOCAL=()
        PROFILE_FORWARD_REMOTE=()
        PROFILE_FORWARD_DYNAMIC=()
    fi
    if [ "$CLI_LOCAL_FORWARD_SET" -eq 1 ]; then
        PROFILE_FORWARD_LOCAL=(${CLI_LOCAL_FORWARD[@]+"${CLI_LOCAL_FORWARD[@]}"})
    fi
    if [ "$CLI_REMOTE_FORWARD_SET" -eq 1 ]; then
        PROFILE_FORWARD_REMOTE=(${CLI_REMOTE_FORWARD[@]+"${CLI_REMOTE_FORWARD[@]}"})
    fi
    if [ "$CLI_DYNAMIC_FORWARD_SET" -eq 1 ]; then
        PROFILE_FORWARD_DYNAMIC=(${CLI_DYNAMIC_FORWARD[@]+"${CLI_DYNAMIC_FORWARD[@]}"})
    fi
    if [ "$CLI_CLEAR_OPTIONS" -eq 1 ]; then
        PROFILE_OPTIONS=()
    fi
    if [ "$CLI_OPTIONS_SET" -eq 1 ]; then
        PROFILE_OPTIONS=(${CLI_OPTIONS[@]+"${CLI_OPTIONS[@]}"})
    fi
}

profile_cli_has_updates() {
    [ "$CLI_PORT_SET" -eq 1 ] || [ "$CLI_USER_SET" -eq 1 ] || [ "$CLI_HOST_SET" -eq 1 ] ||
        [ "$CLI_AUTH_SET" -eq 1 ] ||
        [ "$CLI_IDENTITY_SET" -eq 1 ] || [ "$CLI_CERTIFICATE_SET" -eq 1 ] ||
        [ "$CLI_PROXY_JUMP_SET" -eq 1 ] || [ "$CLI_CONNECT_TIMEOUT_SET" -eq 1 ] ||
        [ "$CLI_KEEPALIVE_SET" -eq 1 ] || [ "$CLI_COMPRESSION_SET" -eq 1 ] ||
        [ "$CLI_AGENT_FORWARD_SET" -eq 1 ] || [ "$CLI_WARN_PCT_SET" -eq 1 ] ||
        [ "$CLI_CRIT_PCT_SET" -eq 1 ] || [ "$CLI_GROUP_SET" -eq 1 ] ||
        [ "$CLI_TAGS_SET" -eq 1 ] || [ "$CLI_COMMENT_SET" -eq 1 ] ||
        [ "$CLI_OPTIONS_SET" -eq 1 ] || [ "$CLI_LOCAL_FORWARD_SET" -eq 1 ] ||
        [ "$CLI_REMOTE_FORWARD_SET" -eq 1 ] || [ "$CLI_DYNAMIC_FORWARD_SET" -eq 1 ] ||
        [ "$CLI_CLEAR_FORWARDS" -eq 1 ] || [ "$CLI_CLEAR_OPTIONS" -eq 1 ]
}

edit_script_raw() {
    local name=$1
    local script_file="${SCRIPTS_DIR}/ssh-${name}"
    local editor_str="${EDITOR:-nano}"
    # Deliberately split on whitespace so values like EDITOR="code -w" work.
    # shellcheck disable=SC2206
    local editor_cmd=($editor_str)
    if [ "${#editor_cmd[@]}" -eq 0 ] || ! command -v "${editor_cmd[0]}" > /dev/null 2>&1; then
        die "Editor not found: ${editor_str} (set it via the EDITOR environment variable)"
    fi

    log_warning "Editing ssh-${name} (editor: ${editor_cmd[*]})"
    local rc=0
    "${editor_cmd[@]}" "$script_file" || rc=$?
    if [ "$rc" -ne 0 ]; then
        die "Editor exited with status ${rc}; check whether ssh-${name} was modified"
    fi
    log_success "Edited: ${script_file}"
}

edit_script() {
    profile_cli_parse edit "$@"
    if [ "$CLI_HELP" -eq 1 ]; then
        show_edit_help
        return 0
    fi
    if [ "${#CLI_POSITIONAL[@]}" -ne 1 ]; then
        die "Usage: hop edit <index|name> [options] (run 'hop edit --help')"
    fi

    resolve_script "${CLI_POSITIONAL[0]}"
    local name=$RESOLVED_NAME
    local script_file="${SCRIPTS_DIR}/ssh-${name}"

    if [ "$CLI_RAW" -eq 1 ]; then
        if profile_cli_has_updates; then
            die "--raw cannot be combined with profile field options"
        fi
        edit_script_raw "$name"
        return 0
    fi

    if ! profile_cli_has_updates; then
        if [[ -t 0 && -t 1 ]]; then
            local form_rc=0
            menu_edit_flow "$name" || form_rc=$?
            if [ "$form_rc" -eq 2 ]; then
                echo "Cancelled"
                return 0
            fi
            return "$form_rc"
        fi
        die "hop edit ${name} requires an interactive terminal or field options (use 'hop edit --raw ${name}' to edit the script)"
    fi

    local old_auth
    old_auth=$(profile_old_auth "$script_file")
    profile_load_from_script "$script_file"
    PROFILE_NAME=$name
    profile_apply_cli_updates

    if ! profile_validate; then
        die "$PROFILE_ERROR"
    fi

    local password_to_store=""
    if [ "$PROFILE_AUTH" = "password" ] && [ "$old_auth" != "password" ]; then
        if ! password_to_store=$(keyring_read_password "Enter the login password for ssh-${name} (input hidden): "); then
            die "Password input failed; ssh-${name} was not changed"
        fi
    fi

    if ! update_profile_from_form "$name" "$password_to_store"; then
        die "$UPDATE_ERROR"
    fi
}

# Save the current PROFILE_* globals (already loaded from the Edit form or
# edited via CLI flags). An empty password keeps an existing keyring credential
# or migrates a legacy inline password. Returns 0 on success; on failure sets
# UPDATE_ERROR and returns 1.
update_profile_from_form() {
    local name=$1 password=$2
    local script_file="${SCRIPTS_DIR}/ssh-${name}"
    local old_auth old_has_keyring=0 legacy_password=""
    local store_fn=":" store_args=()
    UPDATE_ERROR=""
    PROFILE_NAME=$name

    if ! profile_validate; then
        UPDATE_ERROR=$PROFILE_ERROR
        return 1
    fi

    old_auth=$(profile_old_auth "$script_file")
    if grep -q '^# Credential: service hop:' "$script_file"; then
        old_has_keyring=1
    fi

    if [ "$PROFILE_AUTH" = "password" ]; then
        if [ -n "$password" ]; then
            store_fn="keyring_store_password"
            store_args=("$password")
        elif [ "$old_auth" = "password" ]; then
            if [ "$old_has_keyring" -eq 1 ]; then
                store_fn=":"
            else
                legacy_password=$(legacy_script_password "$script_file")
                if [ -z "$legacy_password" ]; then
                    UPDATE_ERROR="ssh-${name} has no stored password to keep; enter a password in the Edit form"
                    return 1
                fi
                store_fn="keyring_store_password"
                store_args=("$legacy_password")
            fi
        else
            UPDATE_ERROR="ssh-${name} uses ${old_auth} authentication; enter a password when switching to password authentication"
            return 1
        fi
    elif [ -n "$password" ]; then
        UPDATE_ERROR="Password is only used with password authentication"
        return 1
    fi

    if ! install_profile_script "$store_fn" 0 ${store_args[@]+"${store_args[@]}"}; then
        UPDATE_ERROR=$CREATE_ERROR
        return 1
    fi
    log_success "Updated script: ${script_file}"
    echo "  Authentication: $(profile_auth_summary)"
    if [ "$PROFILE_AUTH" != "password" ] && [ "$old_auth" = "password" ] && [ "$old_has_keyring" -eq 1 ]; then
        profile_remove_stored_credential "$name"
    fi
    return 0
}
