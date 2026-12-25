#!/bin/bash
# hop - show command
# Prints a saved connection profile and the ssh command it generates.

set -euo pipefail

show_show_help() {
    cat << 'EOF'
Usage: hop show <index|name> [--json]

Show the structured connection profile and the ssh command it generates.
The password itself is never shown; password profiles read it from the system
keyring at run time.

Options:
      --json       Print the profile as machine-readable JSON
  -h, --help       Show this help
EOF
}

show_script() {
    local json=0 target_arg="" arg
    while [ $# -gt 0 ]; do
        arg=$1
        case "$arg" in
            -h | --help)
                show_show_help
                return 0
                ;;
            --json)
                json=1
                ;;
            -*)
                die "Unknown option for show: ${arg} (run 'hop show --help')"
                ;;
            *)
                if [ -n "$target_arg" ]; then
                    die "Usage: hop show <index|name> [--json]"
                fi
                target_arg=$arg
                ;;
        esac
        shift
    done
    if [ -z "$target_arg" ]; then
        die "Usage: hop show <index|name> [--json]"
    fi

    resolve_script "$target_arg"
    local name=$RESOLVED_NAME
    local script_file="${SCRIPTS_DIR}/ssh-${name}"
    local target auth_line credential_line value item
    local local_forward="" remote_forward="" dynamic_forward="" options=""

    profile_load_from_script "$script_file"
    if ! profile_validate; then
        die "Cannot show ssh-${name}: ${PROFILE_ERROR}"
    fi

    target="${PROFILE_USER}@${PROFILE_HOST}"
    if [ "$PROFILE_PORT" != "22" ]; then
        target="${target}:${PROFILE_PORT}"
    fi
    if [ "$PROFILE_AUTH" = "password" ]; then
        credential_line="system keyring (service ${KEYRING_SERVICE_PREFIX}${name})"
    else
        credential_line="none (${PROFILE_AUTH} authentication)"
    fi
    auth_line=$(profile_auth_summary)

    for item in ${PROFILE_FORWARD_LOCAL[@]+"${PROFILE_FORWARD_LOCAL[@]}"}; do
        local_forward="${local_forward:+${local_forward}, }${item}"
    done
    for item in ${PROFILE_FORWARD_REMOTE[@]+"${PROFILE_FORWARD_REMOTE[@]}"}; do
        remote_forward="${remote_forward:+${remote_forward}, }${item}"
    done
    for item in ${PROFILE_FORWARD_DYNAMIC[@]+"${PROFILE_FORWARD_DYNAMIC[@]}"}; do
        dynamic_forward="${dynamic_forward:+${dynamic_forward}, }${item}"
    done
    for item in ${PROFILE_OPTIONS[@]+"${PROFILE_OPTIONS[@]}"}; do
        options="${options:+${options}; }${item}"
    done

    if [ "$json" -eq 1 ]; then
        local first=1
        printf '{"name":"%s","user":"%s","host":"%s","port":%s,"auth":"%s","identity":"%s","certificate":"%s","proxy_jump":"%s","connect_timeout":%s,"keepalive":%s,"compression":"%s","agent_forward":"%s","warn_pct":%s,"crit_pct":%s,"group":"%s","tags":"%s","comment":"%s",' \
            "$(status_json_escape "$name")" "$(status_json_escape "$PROFILE_USER")" \
            "$(status_json_escape "$PROFILE_HOST")" "$PROFILE_PORT" \
            "$(status_json_escape "$PROFILE_AUTH")" "$(status_json_escape "$PROFILE_IDENTITY")" \
            "$(status_json_escape "$PROFILE_CERTIFICATE")" "$(status_json_escape "$PROFILE_PROXY_JUMP")" \
            "${PROFILE_CONNECT_TIMEOUT:-null}" "${PROFILE_KEEPALIVE:-null}" \
            "$(status_json_escape "$PROFILE_COMPRESSION")" "$(status_json_escape "$PROFILE_AGENT_FORWARD")" \
            "${PROFILE_WARN_PCT:-null}" "${PROFILE_CRIT_PCT:-null}" \
            "$(status_json_escape "$PROFILE_GROUP")" "$(status_json_escape "$PROFILE_TAGS")" \
            "$(status_json_escape "$PROFILE_COMMENT")"
        printf '"local_forwards":['
        for item in ${PROFILE_FORWARD_LOCAL[@]+"${PROFILE_FORWARD_LOCAL[@]}"}; do
            [ "$first" -eq 0 ] && printf ','
            first=0
            printf '"%s"' "$(status_json_escape "$item")"
        done
        printf '],"remote_forwards":['
        first=1
        for item in ${PROFILE_FORWARD_REMOTE[@]+"${PROFILE_FORWARD_REMOTE[@]}"}; do
            [ "$first" -eq 0 ] && printf ','
            first=0
            printf '"%s"' "$(status_json_escape "$item")"
        done
        printf '],"dynamic_forwards":['
        first=1
        for item in ${PROFILE_FORWARD_DYNAMIC[@]+"${PROFILE_FORWARD_DYNAMIC[@]}"}; do
            [ "$first" -eq 0 ] && printf ','
            first=0
            printf '"%s"' "$(status_json_escape "$item")"
        done
        printf '],"options":['
        first=1
        for item in ${PROFILE_OPTIONS[@]+"${PROFILE_OPTIONS[@]}"}; do
            [ "$first" -eq 0 ] && printf ','
            first=0
            printf '"%s"' "$(status_json_escape "$item")"
        done
        printf '],"ssh_command":"%s"}\n' "$(status_json_escape "$(profile_ssh_command)")"
        return 0
    fi

    printf '\n'
    visual_screen_title "Connection" "$name"
    printf '%s\n' "$(visual_rule)"
    printf '  %-13s %s\n' "Target" "$target"
    printf '  %-13s %s\n' "Auth" "$auth_line"
    printf '  %-13s %s\n' "Credential" "$credential_line"
    if [ -n "$PROFILE_IDENTITY" ]; then
        printf '  %-13s %s\n' "Identity" "$PROFILE_IDENTITY"
    fi
    if [ -n "$PROFILE_CERTIFICATE" ]; then
        printf '  %-13s %s\n' "Certificate" "$PROFILE_CERTIFICATE"
    fi
    if [ -n "$PROFILE_PROXY_JUMP" ]; then
        printf '  %-13s %s\n' "ProxyJump" "$PROFILE_PROXY_JUMP"
    fi
    if [ -n "$PROFILE_CONNECT_TIMEOUT" ]; then
        printf '  %-13s %s\n' "Timeout" "${PROFILE_CONNECT_TIMEOUT}s"
    fi
    if [ -n "$PROFILE_KEEPALIVE" ]; then
        printf '  %-13s %s\n' "Keepalive" "${PROFILE_KEEPALIVE}s"
    fi
    printf '  %-13s %s\n' "Compression" "$PROFILE_COMPRESSION"
    printf '  %-13s %s\n' "Agent forward" "$PROFILE_AGENT_FORWARD"
    if [ -n "$PROFILE_WARN_PCT" ] || [ -n "$PROFILE_CRIT_PCT" ]; then
        printf '  %-13s %s\n' "Thresholds" "warn ${PROFILE_WARN_PCT:-default}% · crit ${PROFILE_CRIT_PCT:-default}%"
    fi
    if [ -n "$local_forward" ]; then
        printf '  %-13s %s\n' "Local fwd" "$local_forward"
    fi
    if [ -n "$remote_forward" ]; then
        printf '  %-13s %s\n' "Remote fwd" "$remote_forward"
    fi
    if [ -n "$dynamic_forward" ]; then
        printf '  %-13s %s\n' "Dynamic fwd" "$dynamic_forward"
    fi
    if [ -n "$options" ]; then
        printf '  %-13s %s\n' "Options" "$options"
    fi
    if [ -n "$PROFILE_GROUP" ]; then
        printf '  %-13s %s\n' "Group" "$PROFILE_GROUP"
    fi
    if [ -n "$PROFILE_TAGS" ]; then
        printf '  %-13s %s\n' "Tags" "$PROFILE_TAGS"
    fi
    if [ -n "$PROFILE_COMMENT" ]; then
        printf '  %-13s %s\n' "Comment" "$PROFILE_COMMENT"
    fi
    value=$(profile_ssh_command)
    printf '  %-13s %s\n' "SSH command" "$value"
    printf '\n'
}
