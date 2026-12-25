#!/bin/bash
# hop - Connection Profile CLI Option Parser
# Shared flag parsing for `hop create` and `hop edit`. Values land in CLI_*
# globals; *_SET flags let edit tell "not mentioned" from an explicit empty.

set -euo pipefail

if [[ -n "${HOP_PROFILE_CLI_LOADED:-}" ]]; then
    return 0
fi
readonly HOP_PROFILE_CLI_LOADED=1

CLI_POSITIONAL=()
CLI_HELP=0
CLI_RAW=0
CLI_PORT=""
CLI_PORT_SET=0
CLI_USER=""
CLI_USER_SET=0
CLI_HOST=""
CLI_HOST_SET=0
CLI_AUTH=""
CLI_AUTH_SET=0
CLI_IDENTITY=""
CLI_IDENTITY_SET=0
CLI_CERTIFICATE=""
CLI_CERTIFICATE_SET=0
CLI_PROXY_JUMP=""
CLI_PROXY_JUMP_SET=0
CLI_CONNECT_TIMEOUT=""
CLI_CONNECT_TIMEOUT_SET=0
CLI_KEEPALIVE=""
CLI_KEEPALIVE_SET=0
CLI_COMPRESSION=""
CLI_COMPRESSION_SET=0
CLI_AGENT_FORWARD=""
CLI_AGENT_FORWARD_SET=0
CLI_WARN_PCT=""
CLI_WARN_PCT_SET=0
CLI_CRIT_PCT=""
CLI_CRIT_PCT_SET=0
CLI_GROUP=""
CLI_GROUP_SET=0
CLI_TAGS=""
CLI_TAGS_SET=0
CLI_COMMENT=""
CLI_COMMENT_SET=0
CLI_OPTIONS=()
CLI_OPTIONS_SET=0
CLI_LOCAL_FORWARD=()
CLI_LOCAL_FORWARD_SET=0
CLI_REMOTE_FORWARD=()
CLI_REMOTE_FORWARD_SET=0
CLI_DYNAMIC_FORWARD=()
CLI_DYNAMIC_FORWARD_SET=0
CLI_CLEAR_FORWARDS=0
CLI_CLEAR_OPTIONS=0

profile_cli_reset() {
    CLI_POSITIONAL=()
    CLI_HELP=0
    CLI_RAW=0
    CLI_PORT=""
    CLI_PORT_SET=0
    CLI_USER=""
    CLI_USER_SET=0
    CLI_HOST=""
    CLI_HOST_SET=0
    CLI_AUTH=""
    CLI_AUTH_SET=0
    CLI_IDENTITY=""
    CLI_IDENTITY_SET=0
    CLI_CERTIFICATE=""
    CLI_CERTIFICATE_SET=0
    CLI_PROXY_JUMP=""
    CLI_PROXY_JUMP_SET=0
    CLI_CONNECT_TIMEOUT=""
    CLI_CONNECT_TIMEOUT_SET=0
    CLI_KEEPALIVE=""
    CLI_KEEPALIVE_SET=0
    CLI_COMPRESSION=""
    CLI_COMPRESSION_SET=0
    CLI_AGENT_FORWARD=""
    CLI_AGENT_FORWARD_SET=0
    CLI_WARN_PCT=""
    CLI_WARN_PCT_SET=0
    CLI_CRIT_PCT=""
    CLI_CRIT_PCT_SET=0
    CLI_GROUP=""
    CLI_GROUP_SET=0
    CLI_TAGS=""
    CLI_TAGS_SET=0
    CLI_COMMENT=""
    CLI_COMMENT_SET=0
    CLI_OPTIONS=()
    CLI_OPTIONS_SET=0
    CLI_LOCAL_FORWARD=()
    CLI_LOCAL_FORWARD_SET=0
    CLI_REMOTE_FORWARD=()
    CLI_REMOTE_FORWARD_SET=0
    CLI_DYNAMIC_FORWARD=()
    CLI_DYNAMIC_FORWARD_SET=0
    CLI_CLEAR_FORWARDS=0
    CLI_CLEAR_OPTIONS=0
}

# Apply one --set key=value assignment to the matching CLI_* flag. Secrets
# are rejected so command lines and shell history never carry passwords.
profile_cli_set_field() {
    local assignment=$1 key value
    if [[ "$assignment" != *=* ]]; then
        die "--set requires key=value: ${assignment}"
    fi
    key=${assignment%%=*}
    value=${assignment#*=}
    case "$key" in
        user) CLI_USER=$value; CLI_USER_SET=1 ;;
        host) CLI_HOST=$value; CLI_HOST_SET=1 ;;
        port) CLI_PORT=$value; CLI_PORT_SET=1 ;;
        auth) CLI_AUTH=$value; CLI_AUTH_SET=1 ;;
        identity) CLI_IDENTITY=$value; CLI_IDENTITY_SET=1 ;;
        certificate) CLI_CERTIFICATE=$value; CLI_CERTIFICATE_SET=1 ;;
        proxy-jump | proxy_jump) CLI_PROXY_JUMP=$value; CLI_PROXY_JUMP_SET=1 ;;
        connect-timeout | connect_timeout) CLI_CONNECT_TIMEOUT=$value; CLI_CONNECT_TIMEOUT_SET=1 ;;
        keepalive) CLI_KEEPALIVE=$value; CLI_KEEPALIVE_SET=1 ;;
        compression) CLI_COMPRESSION=$value; CLI_COMPRESSION_SET=1 ;;
        agent-forward | agent_forward) CLI_AGENT_FORWARD=$value; CLI_AGENT_FORWARD_SET=1 ;;
        group) CLI_GROUP=$value; CLI_GROUP_SET=1 ;;
        tags) CLI_TAGS=$value; CLI_TAGS_SET=1 ;;
        comment) CLI_COMMENT=$value; CLI_COMMENT_SET=1 ;;
        warn-pct | warn_pct) CLI_WARN_PCT=$value; CLI_WARN_PCT_SET=1 ;;
        crit-pct | crit_pct) CLI_CRIT_PCT=$value; CLI_CRIT_PCT_SET=1 ;;
        password)
            die "--set cannot change passwords; run 'hop edit <name>' interactively or use the keyring"
            ;;
        *)
            die "Unknown --set field: ${key} (use user, host, port, auth, identity, certificate, proxy-jump, connect-timeout, keepalive, compression, agent-forward, group, tags, comment, warn-pct, crit-pct)"
            ;;
    esac
}

# Parse profile flags for mode "create" or "edit". Unknown options exit via
# die(); callers validate positional counts and HELP/RAW semantics.
profile_cli_parse() {
    local mode=$1
    shift
    profile_cli_reset

    local arg value cmd="hop ${mode}"
    while [ $# -gt 0 ]; do
        arg=$1
        case "$arg" in
            -h | --help)
                CLI_HELP=1
                ;;
            --raw)
                if [ "$mode" != "edit" ]; then
                    die "Unknown option for ${mode}: ${arg} (run '${cmd} --help')"
                fi
                CLI_RAW=1
                ;;
            -p | --port)
                [ $# -ge 2 ] || die "--port requires a value (run '${cmd} --help')"
                CLI_PORT=$2
                CLI_PORT_SET=1
                shift
                ;;
            --port=*)
                CLI_PORT=${arg#--port=}
                CLI_PORT_SET=1
                ;;
            --auth)
                [ $# -ge 2 ] || die "--auth requires a value (run '${cmd} --help')"
                CLI_AUTH=$2
                CLI_AUTH_SET=1
                shift
                ;;
            --auth=*)
                CLI_AUTH=${arg#--auth=}
                CLI_AUTH_SET=1
                ;;
            --identity)
                [ $# -ge 2 ] || die "--identity requires a path (run '${cmd} --help')"
                CLI_IDENTITY=$2
                CLI_IDENTITY_SET=1
                shift
                ;;
            --identity=*)
                CLI_IDENTITY=${arg#--identity=}
                CLI_IDENTITY_SET=1
                ;;
            --certificate)
                [ $# -ge 2 ] || die "--certificate requires a path (run '${cmd} --help')"
                CLI_CERTIFICATE=$2
                CLI_CERTIFICATE_SET=1
                shift
                ;;
            --certificate=*)
                CLI_CERTIFICATE=${arg#--certificate=}
                CLI_CERTIFICATE_SET=1
                ;;
            --user)
                if [ "$mode" = "create" ]; then
                    die "Unknown option for ${mode}: ${arg} (pass the user positionally; run '${cmd} --help')"
                fi
                [ $# -ge 2 ] || die "--user requires a value (run '${cmd} --help')"
                CLI_USER=$2
                CLI_USER_SET=1
                shift
                ;;
            --user=*)
                if [ "$mode" = "create" ]; then
                    die "Unknown option for ${mode}: --user (pass the user positionally)"
                fi
                CLI_USER=${arg#--user=}
                CLI_USER_SET=1
                ;;
            --host)
                if [ "$mode" = "create" ]; then
                    die "Unknown option for ${mode}: ${arg} (pass the host positionally; run '${cmd} --help')"
                fi
                [ $# -ge 2 ] || die "--host requires a value (run '${cmd} --help')"
                CLI_HOST=$2
                CLI_HOST_SET=1
                shift
                ;;
            --host=*)
                if [ "$mode" = "create" ]; then
                    die "Unknown option for ${mode}: --host (pass the host positionally)"
                fi
                CLI_HOST=${arg#--host=}
                CLI_HOST_SET=1
                ;;
            --proxy-jump)
                [ $# -ge 2 ] || die "--proxy-jump requires a target (run '${cmd} --help')"
                CLI_PROXY_JUMP=$2
                CLI_PROXY_JUMP_SET=1
                shift
                ;;
            --proxy-jump=*)
                CLI_PROXY_JUMP=${arg#--proxy-jump=}
                CLI_PROXY_JUMP_SET=1
                ;;
            --connect-timeout)
                [ $# -ge 2 ] || die "--connect-timeout requires seconds (run '${cmd} --help')"
                CLI_CONNECT_TIMEOUT=$2
                CLI_CONNECT_TIMEOUT_SET=1
                shift
                ;;
            --connect-timeout=*)
                CLI_CONNECT_TIMEOUT=${arg#--connect-timeout=}
                CLI_CONNECT_TIMEOUT_SET=1
                ;;
            --keepalive)
                [ $# -ge 2 ] || die "--keepalive requires seconds (run '${cmd} --help')"
                CLI_KEEPALIVE=$2
                CLI_KEEPALIVE_SET=1
                shift
                ;;
            --keepalive=*)
                CLI_KEEPALIVE=${arg#--keepalive=}
                CLI_KEEPALIVE_SET=1
                ;;
            --compression)
                [ $# -ge 2 ] || die "--compression requires on or off (run '${cmd} --help')"
                CLI_COMPRESSION=$2
                CLI_COMPRESSION_SET=1
                shift
                ;;
            --compression=*)
                CLI_COMPRESSION=${arg#--compression=}
                CLI_COMPRESSION_SET=1
                ;;
            --agent-forward)
                [ $# -ge 2 ] || die "--agent-forward requires on or off (run '${cmd} --help')"
                CLI_AGENT_FORWARD=$2
                CLI_AGENT_FORWARD_SET=1
                shift
                ;;
            --agent-forward=*)
                CLI_AGENT_FORWARD=${arg#--agent-forward=}
                CLI_AGENT_FORWARD_SET=1
                ;;
            --warn-pct)
                [ $# -ge 2 ] || die "--warn-pct requires a percentage (run '${cmd} --help')"
                CLI_WARN_PCT=$2
                CLI_WARN_PCT_SET=1
                shift
                ;;
            --warn-pct=*)
                CLI_WARN_PCT=${arg#--warn-pct=}
                CLI_WARN_PCT_SET=1
                ;;
            --crit-pct)
                [ $# -ge 2 ] || die "--crit-pct requires a percentage (run '${cmd} --help')"
                CLI_CRIT_PCT=$2
                CLI_CRIT_PCT_SET=1
                shift
                ;;
            --crit-pct=*)
                CLI_CRIT_PCT=${arg#--crit-pct=}
                CLI_CRIT_PCT_SET=1
                ;;
            --set)
                if [ "$mode" != "edit" ]; then
                    die "Unknown option for ${mode}: ${arg} (run '${cmd} --help')"
                fi
                [ $# -ge 2 ] || die "--set requires key=value (run '${cmd} --help')"
                profile_cli_set_field "$2"
                shift
                ;;
            --set=*)
                if [ "$mode" != "edit" ]; then
                    die "Unknown option for ${mode}: ${arg} (run '${cmd} --help')"
                fi
                profile_cli_set_field "${arg#--set=}"
                ;;
            --local-forward)
                [ $# -ge 2 ] || die "--local-forward requires a specification (run '${cmd} --help')"
                CLI_LOCAL_FORWARD+=("$2")
                CLI_LOCAL_FORWARD_SET=1
                shift
                ;;
            --local-forward=*)
                CLI_LOCAL_FORWARD+=("${arg#--local-forward=}")
                CLI_LOCAL_FORWARD_SET=1
                ;;
            --remote-forward)
                [ $# -ge 2 ] || die "--remote-forward requires a specification (run '${cmd} --help')"
                CLI_REMOTE_FORWARD+=("$2")
                CLI_REMOTE_FORWARD_SET=1
                shift
                ;;
            --remote-forward=*)
                CLI_REMOTE_FORWARD+=("${arg#--remote-forward=}")
                CLI_REMOTE_FORWARD_SET=1
                ;;
            --dynamic-forward)
                [ $# -ge 2 ] || die "--dynamic-forward requires a specification (run '${cmd} --help')"
                CLI_DYNAMIC_FORWARD+=("$2")
                CLI_DYNAMIC_FORWARD_SET=1
                shift
                ;;
            --dynamic-forward=*)
                CLI_DYNAMIC_FORWARD+=("${arg#--dynamic-forward=}")
                CLI_DYNAMIC_FORWARD_SET=1
                ;;
            --ssh-option)
                [ $# -ge 2 ] || die "--ssh-option requires Key=Value (run '${cmd} --help')"
                CLI_OPTIONS+=("$2")
                CLI_OPTIONS_SET=1
                shift
                ;;
            --ssh-option=*)
                CLI_OPTIONS+=("${arg#--ssh-option=}")
                CLI_OPTIONS_SET=1
                ;;
            --group)
                [ $# -ge 2 ] || die "--group requires a value (run '${cmd} --help')"
                CLI_GROUP=$2
                CLI_GROUP_SET=1
                shift
                ;;
            --group=*)
                CLI_GROUP=${arg#--group=}
                CLI_GROUP_SET=1
                ;;
            --tags)
                [ $# -ge 2 ] || die "--tags requires a value (run '${cmd} --help')"
                CLI_TAGS=$2
                CLI_TAGS_SET=1
                shift
                ;;
            --tags=*)
                CLI_TAGS=${arg#--tags=}
                CLI_TAGS_SET=1
                ;;
            --comment)
                [ $# -ge 2 ] || die "--comment requires text (run '${cmd} --help')"
                CLI_COMMENT=$2
                CLI_COMMENT_SET=1
                shift
                ;;
            --comment=*)
                CLI_COMMENT=${arg#--comment=}
                CLI_COMMENT_SET=1
                ;;
            --clear-forwards)
                if [ "$mode" != "edit" ]; then
                    die "Unknown option for ${mode}: ${arg} (run '${cmd} --help')"
                fi
                CLI_CLEAR_FORWARDS=1
                ;;
            --clear-options)
                if [ "$mode" != "edit" ]; then
                    die "Unknown option for ${mode}: ${arg} (run '${cmd} --help')"
                fi
                CLI_CLEAR_OPTIONS=1
                ;;
            -*)
                die "Unknown option for ${mode}: ${arg} (run '${cmd} --help')"
                ;;
            *)
                CLI_POSITIONAL+=("$arg")
                ;;
        esac
        shift
    done
}
