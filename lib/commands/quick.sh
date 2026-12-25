#!/bin/bash
# hop - quick connect command
# Connects once to a user@host[:port] target without saving a profile.

set -euo pipefail

show_quick_help() {
    cat << 'EOF'
Usage: hop quick <user@host[:port]> [options]

Connect once to an SSH target without creating a saved profile. The target
must include the login user. Options use the same validation and ssh option
generation as saved profiles. Authentication defaults to agent/default keys;
--identity selects key authentication, and --auth password lets ssh prompt
for the password interactively (nothing is stored in the keyring).

Quick connect history is saved in ~/.config/hop/state/quick-recent (at most
20 entries). Run 'hop quick' or 'hop quick --history' to list saved targets,
or 'hop quick --promote INDEX NAME' to turn one into a saved profile. Only
key/agent targets can be promoted; an interactive password prompt is never
stored.

Options:
  -p, --port N                 SSH port when not given in the target
      --auth MODE              password, key, or agent (default: agent)
      --identity PATH          private key file (selects key auth)
      --certificate PATH       OpenSSH certificate file (key auth only)
      --proxy-jump TARGET      ProxyJump target, e.g. user@bastion:22
      --connect-timeout N      ConnectTimeout seconds (1-3600)
      --keepalive N            ServerAliveInterval seconds (1-86400)
      --compression on|off     SSH compression (default: off)
      --agent-forward on|off   Forward ssh-agent (default: off)
      --local-forward SPEC     LocalForward specification; repeatable
      --remote-forward SPEC    RemoteForward specification; repeatable
      --dynamic-forward SPEC   DynamicForward specification; repeatable
      --ssh-option KEY=VALUE   Extra ssh -o option; repeatable
      --history                List saved quick-connect targets
      --promote INDEX NAME     Save quick history entry INDEX as profile NAME
  -h, --help                   Show this help

Examples:
  hop quick deploy@192.0.2.10
  hop quick admin@192.0.2.20:2222 --identity ~/.ssh/id_ed25519
  hop quick root@192.0.2.30 --proxy-jump ops@bastion
  hop quick --history
  hop quick --promote 2 prod-web
EOF
}

QUICK_HISTORY_FILE="${HOP_STATE_DIR}/quick-recent"
QUICK_HISTORY_LIMIT=20
QUICK_HISTORY_TARGETS=()
QUICK_HISTORY_AUTHS=()
QUICK_HISTORY_IDENTITIES=()
QUICK_HISTORY_PROXIES=()
QUICK_HISTORY_CERTS=()
QUICK_HISTORY_TIMEOUTS=()
QUICK_HISTORY_KEEPALIVES=()

quick_history_load() {
    local line target auth identity proxy cert timeout keepalive
    QUICK_HISTORY_TARGETS=()
    QUICK_HISTORY_AUTHS=()
    QUICK_HISTORY_IDENTITIES=()
    QUICK_HISTORY_PROXIES=()
    QUICK_HISTORY_CERTS=()
    QUICK_HISTORY_TIMEOUTS=()
    QUICK_HISTORY_KEEPALIVES=()
    [ -e "$QUICK_HISTORY_FILE" ] || return 0
    if [ ! -f "$QUICK_HISTORY_FILE" ] || [ ! -r "$QUICK_HISTORY_FILE" ]; then
        die "Cannot read quick history: ${QUICK_HISTORY_FILE}"
    fi
    while IFS=$'\t' read -r target auth identity proxy cert timeout keepalive || [ -n "$target" ]; do
        [ -n "$target" ] || continue
        QUICK_HISTORY_TARGETS+=("$target")
        QUICK_HISTORY_AUTHS+=("${auth:-agent}")
        QUICK_HISTORY_IDENTITIES+=("${identity:-}")
        QUICK_HISTORY_PROXIES+=("${proxy:-}")
        QUICK_HISTORY_CERTS+=("${cert:-}")
        QUICK_HISTORY_TIMEOUTS+=("${timeout:-}")
        QUICK_HISTORY_KEEPALIVES+=("${keepalive:-}")
    done < "$QUICK_HISTORY_FILE"
}

quick_history_print() {
    local i
    quick_history_load
    if [ "${#QUICK_HISTORY_TARGETS[@]}" -eq 0 ]; then
        log_info "No quick-connect history yet"
        return 0
    fi
    echo "Quick-connect history:"
    for i in "${!QUICK_HISTORY_TARGETS[@]}"; do
        printf '  %d. %s  (%s' "$((i + 1))" "${QUICK_HISTORY_TARGETS[$i]}" "${QUICK_HISTORY_AUTHS[$i]}"
        if [ -n "${QUICK_HISTORY_IDENTITIES[$i]}" ]; then
            printf ', %s' "${QUICK_HISTORY_IDENTITIES[$i]}"
        fi
        if [ -n "${QUICK_HISTORY_PROXIES[$i]}" ]; then
            printf ', jump %s' "${QUICK_HISTORY_PROXIES[$i]}"
        fi
        printf ')\n'
    done
    echo "Promote with: hop quick --promote INDEX NAME"
}

quick_history_record() {
    local target=$1 auth=$2 identity=$3 proxy=$4 cert=$5 timeout=$6 keepalive=$7
    local -a next_targets=() next_auths=() next_ids=() next_proxies=() next_certs=() next_tos=() next_ka=()
    local i count=0
    quick_history_load
    next_targets=("$target")
    next_auths=("$auth")
    next_ids=("$identity")
    next_proxies=("$proxy")
    next_certs=("$cert")
    next_tos=("$timeout")
    next_ka=("$keepalive")
    for i in "${!QUICK_HISTORY_TARGETS[@]}"; do
        if [ "${QUICK_HISTORY_TARGETS[$i]}" = "$target" ] &&
            [ "${QUICK_HISTORY_AUTHS[$i]}" = "$auth" ] &&
            [ "${QUICK_HISTORY_IDENTITIES[$i]}" = "$identity" ] &&
            [ "${QUICK_HISTORY_PROXIES[$i]}" = "$proxy" ]; then
            continue
        fi
        [ "$count" -ge "$((QUICK_HISTORY_LIMIT - 1))" ] && break
        next_targets+=("${QUICK_HISTORY_TARGETS[$i]}")
        next_auths+=("${QUICK_HISTORY_AUTHS[$i]}")
        next_ids+=("${QUICK_HISTORY_IDENTITIES[$i]}")
        next_proxies+=("${QUICK_HISTORY_PROXIES[$i]}")
        next_certs+=("${QUICK_HISTORY_CERTS[$i]}")
        next_tos+=("${QUICK_HISTORY_TIMEOUTS[$i]}")
        next_ka+=("${QUICK_HISTORY_KEEPALIVES[$i]}")
        count=$((count + 1))
    done
    mkdir -p -- "$HOP_STATE_DIR" || die "Failed to create state directory: ${HOP_STATE_DIR}"
    local tmp
    tmp=$(mktemp "${HOP_STATE_DIR}/.quick-recent.XXXXXX") || die "Failed to create temporary quick history file"
    {
        for i in "${!next_targets[@]}"; do
            printf '%s\t%s\t%s\t%s\t%s\t%s\t%s\n' \
                "${next_targets[$i]}" "${next_auths[$i]}" "${next_ids[$i]}" \
                "${next_proxies[$i]}" "${next_certs[$i]}" "${next_tos[$i]}" "${next_ka[$i]}"
        done
    } > "$tmp" || { rm -f -- "$tmp"; die "Failed to write quick history"; }
    chmod 600 "$tmp" || { rm -f -- "$tmp"; die "Failed to set quick history permissions"; }
    mv -f -- "$tmp" "$QUICK_HISTORY_FILE" || { rm -f -- "$tmp"; die "Failed to replace quick history"; }
}

quick_history_promote() {
    local index=$1 name=$2
    quick_history_load
    if [[ ! "$index" =~ ^[1-9][0-9]*$ ]] || [ "$((10#$index))" -gt "${#QUICK_HISTORY_TARGETS[@]}" ]; then
        if [ "${#QUICK_HISTORY_TARGETS[@]}" -eq 0 ]; then
            die "No quick-connect history entries to promote"
        fi
        die "Invalid history index: ${index} (valid range: 1-${#QUICK_HISTORY_TARGETS[@]})"
    fi
    index=$((10#$index - 1))
    if ! is_valid_name "$name"; then
        die "Invalid profile name: ${name} (must start with a letter or digit; only letters, digits, . _ - allowed)"
    fi
    if [ -e "${SCRIPTS_DIR}/ssh-${name}" ]; then
        die "Profile already exists: ssh-${name} (use 'hop edit ${name}' instead)"
    fi
    local auth=${QUICK_HISTORY_AUTHS[$index]}
    if [ "$auth" = "password" ]; then
        die "Cannot promote a quick target that used interactive password auth; create it with 'hop create' to store the password in the keyring"
    fi
    quick_parse_target "${QUICK_HISTORY_TARGETS[$index]}"
    profile_reset
    PROFILE_NAME=$name
    PROFILE_USER=$QUICK_USER
    PROFILE_HOST=$QUICK_HOST
    PROFILE_PORT=$QUICK_PORT
    PROFILE_AUTH=$auth
    PROFILE_IDENTITY=${QUICK_HISTORY_IDENTITIES[$index]}
    PROFILE_CERTIFICATE=${QUICK_HISTORY_CERTS[$index]}
    PROFILE_PROXY_JUMP=${QUICK_HISTORY_PROXIES[$index]}
    PROFILE_CONNECT_TIMEOUT=${QUICK_HISTORY_TIMEOUTS[$index]}
    PROFILE_KEEPALIVE=${QUICK_HISTORY_KEEPALIVES[$index]}
    if ! install_profile_script : 0; then
        die "Failed to create profile ${name}: ${CREATE_ERROR}"
    fi
    log_success "Saved quick target as profile: ${name} (ssh-${name})"
}

quick_parse_target() {
    local target=$1
    QUICK_USER=""
    QUICK_HOST=""
    QUICK_PORT="22"
    QUICK_PORT_GIVEN=0

    QUICK_REST=$target
    if [[ "$target" == *@* ]]; then
        QUICK_USER=${target%%@*}
        QUICK_REST=${target#*@}
        if [[ "$QUICK_REST" == *@* ]]; then
            die "Invalid quick target: ${target} (use user@host[:port])"
        fi
    fi
    if [ -z "$QUICK_USER" ]; then
        die "Invalid quick target: ${target} (quick requires user@host[:port])"
    fi
    if [[ "$QUICK_REST" == *:* ]]; then
        QUICK_HOST=${QUICK_REST%%:*}
        QUICK_PORT=${QUICK_REST#*:}
        QUICK_PORT_GIVEN=1
        if [[ "$QUICK_HOST" == *:* ]]; then
            die "Invalid quick target: ${target} (use user@host[:port])"
        fi
    else
        QUICK_HOST=$QUICK_REST
    fi
    if ! is_valid_user "$QUICK_USER"; then
        die "Invalid user in quick target: ${QUICK_USER} (letters, digits, . _ - only)"
    fi
    if ! is_valid_host "$QUICK_HOST"; then
        die "Invalid host in quick target: ${QUICK_HOST} (hostname or IPv4, no spaces, no leading -)"
    fi
    if ! is_valid_port "$QUICK_PORT"; then
        die "Invalid port in quick target: ${QUICK_PORT} (expected 1-65535)"
    fi
}

quick_connect() {
    case "${1:-}" in
        --history)
            if [ $# -ne 1 ]; then
                die "Usage: hop quick --history"
            fi
            quick_history_print
            return 0
            ;;
        --promote)
            if [ $# -ne 3 ]; then
                die "Usage: hop quick --promote INDEX NAME"
            fi
            quick_history_promote "$2" "$3"
            return 0
            ;;
    esac
    if [ $# -eq 0 ]; then
        if [[ -t 0 && -t 1 ]]; then
            quick_history_print
            return 0
        fi
        die "Usage: hop quick <user@host[:port]> [options] (run 'hop quick --help')"
    fi
    profile_cli_parse quick "$@"
    if [ "$CLI_HELP" -eq 1 ]; then
        show_quick_help
        return 0
    fi
    if [ "${#CLI_POSITIONAL[@]}" -ne 1 ]; then
        die "Usage: hop quick <user@host[:port]> [options] (run 'hop quick --help')"
    fi
    if [ "$CLI_GROUP_SET" -eq 1 ] || [ "$CLI_TAGS_SET" -eq 1 ] || [ "$CLI_COMMENT_SET" -eq 1 ]; then
        die "--group, --tags, and --comment are only for saved profiles"
    fi

    quick_parse_target "${CLI_POSITIONAL[0]}"
    local port=$QUICK_PORT
    if [ "$CLI_PORT_SET" -eq 1 ]; then
        if [ "$QUICK_PORT_GIVEN" -eq 1 ]; then
            die "Port given both in the target and with --port"
        fi
        port=$CLI_PORT
    fi

    profile_reset
    PROFILE_NAME="quick"
    PROFILE_USER=$QUICK_USER
    PROFILE_HOST=$QUICK_HOST
    PROFILE_PORT=$port
    if [ "$CLI_AUTH_SET" -eq 1 ]; then
        PROFILE_AUTH=$CLI_AUTH
    elif [ "$CLI_IDENTITY_SET" -eq 1 ] && [ -n "$CLI_IDENTITY" ]; then
        PROFILE_AUTH="key"
    else
        PROFILE_AUTH="agent"
    fi
    PROFILE_IDENTITY=$CLI_IDENTITY
    PROFILE_CERTIFICATE=$CLI_CERTIFICATE
    PROFILE_PROXY_JUMP=$CLI_PROXY_JUMP
    PROFILE_CONNECT_TIMEOUT=$CLI_CONNECT_TIMEOUT
    PROFILE_KEEPALIVE=$CLI_KEEPALIVE
    PROFILE_COMPRESSION="off"
    if [ "$CLI_COMPRESSION_SET" -eq 1 ]; then PROFILE_COMPRESSION=$CLI_COMPRESSION; fi
    PROFILE_AGENT_FORWARD="off"
    if [ "$CLI_AGENT_FORWARD_SET" -eq 1 ]; then PROFILE_AGENT_FORWARD=$CLI_AGENT_FORWARD; fi
    PROFILE_OPTIONS=(${CLI_OPTIONS[@]+"${CLI_OPTIONS[@]}"})
    PROFILE_FORWARD_LOCAL=(${CLI_LOCAL_FORWARD[@]+"${CLI_LOCAL_FORWARD[@]}"})
    PROFILE_FORWARD_REMOTE=(${CLI_REMOTE_FORWARD[@]+"${CLI_REMOTE_FORWARD[@]}"})
    PROFILE_FORWARD_DYNAMIC=(${CLI_DYNAMIC_FORWARD[@]+"${CLI_DYNAMIC_FORWARD[@]}"})

    if ! profile_validate; then
        die "$PROFILE_ERROR"
    fi
    if [ ! -x "$SSH_BIN" ]; then
        die "ssh binary not found or not executable: ${SSH_BIN}"
    fi

    if [ "$PROFILE_AUTH" = "password" ]; then
        PROFILE_IDENTITY=""
    fi
    quick_history_record "${PROFILE_USER}@${PROFILE_HOST}:${PROFILE_PORT}" \
        "$PROFILE_AUTH" "$PROFILE_IDENTITY" "$PROFILE_PROXY_JUMP" \
        "$PROFILE_CERTIFICATE" "$PROFILE_CONNECT_TIMEOUT" "$PROFILE_KEEPALIVE" \
        || log_warning "Could not save quick-connect history"

    profile_build_argv
    local rc=0
    connect_command_session "quick" "$PROFILE_USER" "$PROFILE_HOST" "$PROFILE_PORT" \
        "$SSH_BIN" ${PROFILE_ARGV[@]+"${PROFILE_ARGV[@]}"} || rc=$?
    return "$rc"
}
