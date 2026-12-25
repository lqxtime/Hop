#!/bin/bash
# hop - Connection Profile Model
# Structured connection fields stored as `# hop-*` metadata inside generated
# ssh-<name> scripts. Legacy expect scripts load as password profiles so they
# keep working without a migration step.

set -euo pipefail

if [[ -n "${HOP_PROFILE_LOADED:-}" ]]; then
    return 0
fi
readonly HOP_PROFILE_LOADED=1

PROFILE_NAME=""
PROFILE_USER=""
PROFILE_HOST=""
PROFILE_PORT="22"
PROFILE_COMMENT=""
PROFILE_AUTH="password"
PROFILE_IDENTITY=""
PROFILE_CERTIFICATE=""
PROFILE_PROXY_JUMP=""
PROFILE_CONNECT_TIMEOUT=""
PROFILE_KEEPALIVE=""
PROFILE_COMPRESSION="off"
PROFILE_AGENT_FORWARD="off"
PROFILE_WARN_PCT=""
PROFILE_CRIT_PCT=""
PROFILE_GROUP=""
PROFILE_TAGS=""
PROFILE_OPTIONS=()
PROFILE_FORWARD_LOCAL=()
PROFILE_FORWARD_REMOTE=()
PROFILE_FORWARD_DYNAMIC=()
PROFILE_STRUCTURED=0
PROFILE_ERROR=""
PROFILE_ARGV=()

profile_reset() {
    PROFILE_NAME=""
    PROFILE_USER=""
    PROFILE_HOST=""
    PROFILE_PORT="22"
    PROFILE_COMMENT=""
    PROFILE_AUTH="password"
    PROFILE_IDENTITY=""
    PROFILE_CERTIFICATE=""
    PROFILE_PROXY_JUMP=""
    PROFILE_CONNECT_TIMEOUT=""
    PROFILE_KEEPALIVE=""
    PROFILE_COMPRESSION="off"
    PROFILE_AGENT_FORWARD="off"
    PROFILE_WARN_PCT=""
    PROFILE_CRIT_PCT=""
    PROFILE_GROUP=""
    PROFILE_TAGS=""
    PROFILE_OPTIONS=()
    PROFILE_FORWARD_LOCAL=()
    PROFILE_FORWARD_REMOTE=()
    PROFILE_FORWARD_DYNAMIC=()
    PROFILE_STRUCTURED=0
    PROFILE_ERROR=""
    PROFILE_ARGV=()
}

# Load a script's profile into PROFILE_* globals. Structured scripts carry
# `# hop-profile: 1` metadata; legacy scripts derive the target and comment
# from the existing spawn/exec parser and use password authentication.
profile_load_from_script() {
    local file=$1 line
    profile_reset
    [ -f "$file" ] || return 0

    while IFS= read -r line || [ -n "$line" ]; do
        line=${line%$'\r'}
        case "$line" in
            "# hop-profile: 1") PROFILE_STRUCTURED=1 ;;
            "# hop-user: "*) PROFILE_USER=${line#"# hop-user: "} ;;
            "# hop-host: "*) PROFILE_HOST=${line#"# hop-host: "} ;;
            "# hop-port: "*) PROFILE_PORT=${line#"# hop-port: "} ;;
            "# hop-comment: "*) PROFILE_COMMENT=${line#"# hop-comment: "} ;;
            "# hop-auth: "*) PROFILE_AUTH=${line#"# hop-auth: "} ;;
            "# hop-identity: "*) PROFILE_IDENTITY=${line#"# hop-identity: "} ;;
            "# hop-certificate: "*) PROFILE_CERTIFICATE=${line#"# hop-certificate: "} ;;
            "# hop-proxy-jump: "*) PROFILE_PROXY_JUMP=${line#"# hop-proxy-jump: "} ;;
            "# hop-connect-timeout: "*) PROFILE_CONNECT_TIMEOUT=${line#"# hop-connect-timeout: "} ;;
            "# hop-keepalive: "*) PROFILE_KEEPALIVE=${line#"# hop-keepalive: "} ;;
            "# hop-compression: "*) PROFILE_COMPRESSION=${line#"# hop-compression: "} ;;
            "# hop-agent-forward: "*) PROFILE_AGENT_FORWARD=${line#"# hop-agent-forward: "} ;;
            "# hop-warn-pct: "*) PROFILE_WARN_PCT=${line#"# hop-warn-pct: "} ;;
            "# hop-crit-pct: "*) PROFILE_CRIT_PCT=${line#"# hop-crit-pct: "} ;;
            "# hop-group: "*) PROFILE_GROUP=${line#"# hop-group: "} ;;
            "# hop-tags: "*) PROFILE_TAGS=${line#"# hop-tags: "} ;;
            "# hop-option: "*) PROFILE_OPTIONS+=("${line#"# hop-option: "}") ;;
            "# hop-forward-local: "*) PROFILE_FORWARD_LOCAL+=("${line#"# hop-forward-local: "}") ;;
            "# hop-forward-remote: "*) PROFILE_FORWARD_REMOTE+=("${line#"# hop-forward-remote: "}") ;;
            "# hop-forward-dynamic: "*) PROFILE_FORWARD_DYNAMIC+=("${line#"# hop-forward-dynamic: "}") ;;
        esac
    done < "$file"

    if [ "$PROFILE_STRUCTURED" -eq 1 ]; then
        return 0
    fi

    load_script_target "$file"
    PROFILE_USER=$SCRIPT_TARGET_USER
    PROFILE_HOST=$SCRIPT_TARGET_HOST
    PROFILE_PORT=${SCRIPT_TARGET_PORT:-22}
    PROFILE_COMMENT=$(awk '
        /^# hop-comment: / {
            sub(/^# hop-comment: /, "")
            print
            exit
        }
    ' "$file")
    PROFILE_AUTH="password"
}

# True when a value contains no control characters (including CR/LF/tab).
profile_single_line() {
    local value=$1
    [[ "$value" != *[[:cntrl:]]* ]]
}

# Validate the PROFILE_* globals; set PROFILE_ERROR and return 1 on failure.
profile_validate() {
    local spec option port_part
    PROFILE_ERROR=""

    if ! is_valid_user "$PROFILE_USER"; then
        PROFILE_ERROR="user: letters, digits, . _ - only"
        return 1
    fi
    if ! is_valid_host "$PROFILE_HOST"; then
        PROFILE_ERROR="host: hostname or IPv4, no spaces, no leading -"
        return 1
    fi
    if ! is_valid_port "$PROFILE_PORT"; then
        PROFILE_ERROR="port: enter a number from 1 to 65535"
        return 1
    fi
    PROFILE_PORT=$((10#$PROFILE_PORT))

    if ! profile_single_line "$PROFILE_COMMENT"; then
        PROFILE_ERROR="comment: must be a single line"
        return 1
    fi
    if ! profile_single_line "$PROFILE_GROUP"; then
        PROFILE_ERROR="group: must be a single line"
        return 1
    fi
    if ! profile_single_line "$PROFILE_TAGS"; then
        PROFILE_ERROR="tags: must be a single line"
        return 1
    fi

    case "$PROFILE_AUTH" in
        password | key | agent) ;;
        *)
            PROFILE_ERROR="auth: enter password, key, or agent"
            return 1
            ;;
    esac

    if ! profile_single_line "$PROFILE_IDENTITY" ||
        [[ "$PROFILE_IDENTITY" == *[{}]* ]] ||
        [[ "$PROFILE_IDENTITY" == *\\* ]]; then
        PROFILE_ERROR="identity: use a single-line path without braces or backslashes"
        return 1
    fi
    if ! profile_single_line "$PROFILE_CERTIFICATE" ||
        [[ "$PROFILE_CERTIFICATE" == *[{}]* ]] ||
        [[ "$PROFILE_CERTIFICATE" == *\\* ]]; then
        PROFILE_ERROR="certificate: use a single-line path without braces or backslashes"
        return 1
    fi
    case "$PROFILE_AUTH" in
        key)
            if [ -z "$PROFILE_IDENTITY" ]; then
                PROFILE_ERROR="identity: required for key authentication"
                return 1
            fi
            ;;
        password | agent)
            if [ -n "$PROFILE_IDENTITY" ]; then
                PROFILE_ERROR="identity: only used with key authentication"
                return 1
            fi
            if [ -n "$PROFILE_CERTIFICATE" ]; then
                PROFILE_ERROR="certificate: only used with key authentication"
                return 1
            fi
            ;;
    esac

    if [ -n "$PROFILE_CONNECT_TIMEOUT" ]; then
        if [[ ! "$PROFILE_CONNECT_TIMEOUT" =~ ^[0-9]+$ ]] ||
            [ "${#PROFILE_CONNECT_TIMEOUT}" -gt 4 ] ||
            [ "$((10#$PROFILE_CONNECT_TIMEOUT))" -lt 1 ] ||
            [ "$((10#$PROFILE_CONNECT_TIMEOUT))" -gt 3600 ]; then
            PROFILE_ERROR="connect timeout: enter 1-3600 seconds or leave blank"
            return 1
        fi
        PROFILE_CONNECT_TIMEOUT=$((10#$PROFILE_CONNECT_TIMEOUT))
    fi
    if [ -n "$PROFILE_KEEPALIVE" ]; then
        if [[ ! "$PROFILE_KEEPALIVE" =~ ^[0-9]+$ ]] ||
            [ "${#PROFILE_KEEPALIVE}" -gt 5 ] ||
            [ "$((10#$PROFILE_KEEPALIVE))" -lt 1 ] ||
            [ "$((10#$PROFILE_KEEPALIVE))" -gt 86400 ]; then
            PROFILE_ERROR="keepalive: enter 1-86400 seconds or leave blank"
            return 1
        fi
        PROFILE_KEEPALIVE=$((10#$PROFILE_KEEPALIVE))
    fi
    case "$PROFILE_COMPRESSION" in
        on | off) ;;
        *)
            PROFILE_ERROR="compression: enter on or off"
            return 1
            ;;
    esac
    case "$PROFILE_AGENT_FORWARD" in
        on | off) ;;
        *)
            PROFILE_ERROR="agent forward: enter on or off"
            return 1
            ;;
    esac

    if [ -n "$PROFILE_WARN_PCT" ]; then
        if [[ ! "$PROFILE_WARN_PCT" =~ ^[0-9]+$ ]] || [ "${#PROFILE_WARN_PCT}" -gt 2 ] ||
            [ "$((10#$PROFILE_WARN_PCT))" -lt 1 ] || [ "$((10#$PROFILE_WARN_PCT))" -gt 99 ]; then
            PROFILE_ERROR="warn pct: enter 1-99 or leave blank"
            return 1
        fi
        PROFILE_WARN_PCT=$((10#$PROFILE_WARN_PCT))
    fi
    if [ -n "$PROFILE_CRIT_PCT" ]; then
        if [[ ! "$PROFILE_CRIT_PCT" =~ ^[0-9]+$ ]] || [ "${#PROFILE_CRIT_PCT}" -gt 3 ] ||
            [ "$((10#$PROFILE_CRIT_PCT))" -lt 1 ] || [ "$((10#$PROFILE_CRIT_PCT))" -gt 100 ]; then
            PROFILE_ERROR="crit pct: enter 1-100 or leave blank"
            return 1
        fi
        PROFILE_CRIT_PCT=$((10#$PROFILE_CRIT_PCT))
    fi
    if [ -n "$PROFILE_WARN_PCT" ] || [ -n "$PROFILE_CRIT_PCT" ]; then
        local effective_warn=${PROFILE_WARN_PCT:-${HOP_WARN_PCT:-70}}
        local effective_crit=${PROFILE_CRIT_PCT:-${HOP_CRIT_PCT:-85}}
        if [ "$effective_crit" -le "$effective_warn" ]; then
            PROFILE_ERROR="crit pct: must be greater than warn pct (${effective_warn})"
            return 1
        fi
    fi

    if [ -n "$PROFILE_PROXY_JUMP" ]; then
        if ! profile_single_line "$PROFILE_PROXY_JUMP" ||
            [[ "$PROFILE_PROXY_JUMP" == -* ]] ||
            [[ ! "$PROFILE_PROXY_JUMP" =~ ^[][A-Za-z0-9._@:,/-]+$ ]]; then
            PROFILE_ERROR="proxyjump: use [user@]host[:port] with letters, digits, . _ @ : , [ ] / - only"
            return 1
        fi
    fi

    for option in ${PROFILE_OPTIONS[@]+"${PROFILE_OPTIONS[@]}"}; do
        if ! profile_single_line "$option" ||
            [[ ! "$option" =~ ^[A-Za-z][A-Za-z0-9]*=.+$ ]] ||
            [[ "$option" == *[{}]* ]] ||
            [[ "$option" == *\\* ]] ||
            [[ "$option" == *";"* ]]; then
            PROFILE_ERROR="options: use Key=Value entries without braces, backslashes, or semicolons"
            return 1
        fi
    done

    for spec in ${PROFILE_FORWARD_LOCAL[@]+"${PROFILE_FORWARD_LOCAL[@]}"} \
        ${PROFILE_FORWARD_REMOTE[@]+"${PROFILE_FORWARD_REMOTE[@]}"}; do
        if ! profile_single_line "$spec" ||
            [[ "$spec" == -* ]] ||
            [[ ! "$spec" =~ ^[][A-Za-z0-9._:/-]+$ ]] ||
            [[ "$spec" != *:* ]]; then
            PROFILE_ERROR="forward: use [bind:]port:host:hostport with letters, digits, . _ / : [ ] - only"
            return 1
        fi
    done
    for spec in ${PROFILE_FORWARD_DYNAMIC[@]+"${PROFILE_FORWARD_DYNAMIC[@]}"}; do
        if ! profile_single_line "$spec" ||
            [[ "$spec" == -* ]]; then
            PROFILE_ERROR="dynamic forward: use port or bind_address:port"
            return 1
        fi
        if [[ "$spec" =~ ^[0-9]+$ ]]; then
            port_part=$spec
        elif [[ "$spec" =~ ^[][A-Za-z0-9._:-]+:[0-9]+$ ]]; then
            port_part=${spec##*:}
        else
            PROFILE_ERROR="dynamic forward: use port or bind_address:port"
            return 1
        fi
        if ! is_valid_port "$port_part"; then
            PROFILE_ERROR="dynamic forward: enter a port from 1 to 65535"
            return 1
        fi
    done

    return 0
}

# Build the ssh argument array (options and destination) in PROFILE_ARGV from
# validated PROFILE_* globals.
profile_build_argv() {
    local spec option
    PROFILE_ARGV=()
    PROFILE_ARGV+=(-p "$PROFILE_PORT")

    if [ -n "$PROFILE_PROXY_JUMP" ]; then
        PROFILE_ARGV+=(-J "$PROFILE_PROXY_JUMP")
    fi
    for spec in ${PROFILE_FORWARD_LOCAL[@]+"${PROFILE_FORWARD_LOCAL[@]}"}; do
        PROFILE_ARGV+=(-L "$spec")
    done
    for spec in ${PROFILE_FORWARD_REMOTE[@]+"${PROFILE_FORWARD_REMOTE[@]}"}; do
        PROFILE_ARGV+=(-R "$spec")
    done
    for spec in ${PROFILE_FORWARD_DYNAMIC[@]+"${PROFILE_FORWARD_DYNAMIC[@]}"}; do
        PROFILE_ARGV+=(-D "$spec")
    done

    if [ "$PROFILE_AUTH" = "key" ]; then
        PROFILE_ARGV+=(-i "$PROFILE_IDENTITY" -o "IdentitiesOnly=yes")
        if [ -n "$PROFILE_CERTIFICATE" ]; then
            PROFILE_ARGV+=(-o "CertificateFile=$PROFILE_CERTIFICATE")
        fi
    fi
    if [ -n "$PROFILE_CONNECT_TIMEOUT" ]; then
        PROFILE_ARGV+=(-o "ConnectTimeout=$PROFILE_CONNECT_TIMEOUT")
    fi
    if [ -n "$PROFILE_KEEPALIVE" ]; then
        PROFILE_ARGV+=(-o "ServerAliveInterval=$PROFILE_KEEPALIVE")
    fi
    if [ "$PROFILE_COMPRESSION" = "on" ]; then
        PROFILE_ARGV+=(-o "Compression=yes")
    fi
    if [ "$PROFILE_AGENT_FORWARD" = "on" ]; then
        PROFILE_ARGV+=(-o "ForwardAgent=yes")
    fi
    for option in ${PROFILE_OPTIONS[@]+"${PROFILE_OPTIONS[@]}"}; do
        PROFILE_ARGV+=(-o "$option")
    done

    PROFILE_ARGV+=("${PROFILE_USER}@${PROFILE_HOST}")
}

# Quote one word for safe use in /bin/sh commands and preview output.
profile_shell_quote() {
    local value=$1
    value=${value//\'/\'\\\'\'}
    printf "'%s'" "$value"
}

# Print the ssh command line this profile generates. Passwords are never part
# of the command; password profiles read them from the system keyring.
profile_ssh_command() {
    local arg line="ssh"
    profile_build_argv
    for arg in "${PROFILE_ARGV[@]}"; do
        line="${line} $(profile_shell_quote "$arg")"
    done
    printf '%s\n' "$line"
}

# Split a semicolon-separated single-line form value and print trimmed,
# non-empty entries one per line.
profile_split_semicolon() {
    local raw=$1 item rest
    [ -n "$raw" ] || return 0
    rest=$raw
    while true; do
        item=${rest%%;*}
        if [ "$item" = "$rest" ]; then
            rest=""
        else
            rest=${rest#*;}
        fi
        item=${item#"${item%%[![:space:]]*}"}
        item=${item%"${item##*[![:space:]]}"}
        if [ -n "$item" ]; then
            printf '%s\n' "$item"
        fi
        if [ -z "$rest" ]; then
            break
        fi
    done
}

# Human-readable authentication summary for show/doctor messages.
profile_auth_summary() {
    case "$PROFILE_AUTH" in
        key) printf 'key (%s)' "$PROFILE_IDENTITY" ;;
        agent) printf 'agent / default keys' ;;
        *) printf 'password (system keyring)' ;;
    esac
}
