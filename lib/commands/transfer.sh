#!/bin/bash
# hop - sftp and scp commands
# Runs interactive sftp or scp over a saved profile, using the profile's
# identity, ProxyJump, options and (for password profiles) keyring password.

set -euo pipefail

show_sftp_help() {
    cat << 'EOF'
Usage: hop sftp <index|name> [remote-path]

Open an interactive SFTP session over a saved profile. When remote-path is
given, sftp starts in that remote directory or file. Key/agent profiles run
sftp directly; password profiles read the password from the system keyring
and confirm unknown host keys with a yes/no prompt.

Options:
  -h, --help       Show this help

Examples:
  hop sftp web
  hop sftp web /var/log
EOF
}

show_scp_help() {
    cat << 'EOF'
Usage: hop scp <index|name> [-r] <src> <dst>

Copy files over a saved profile with scp. Mark the remote side by prefixing
the path with a colon: `:path`. Exactly one side must be remote; the other is
a local path. Local paths must not contain ':' and must not start with '-'.
Key/agent profiles run scp directly; password profiles read the password from
the system keyring and confirm unknown host keys with a yes/no prompt.

Options:
  -r, --recursive  Copy directories recursively
  -h, --help       Show this help

Examples:
  hop scp web :/var/log/app.log ./app.log
  hop scp web -r ./dist :/srv/app/dist
EOF
}

transfer_require_profile() {
    local name=$1
    local script_file="${SCRIPTS_DIR}/ssh-${name}"
    if [ ! -f "$script_file" ]; then
        die "Script not found: ssh-${name}"
    fi
    profile_load_from_script "$script_file"
    if ! profile_validate; then
        die "Invalid profile ssh-${name}: ${PROFILE_ERROR}"
    fi
}

# Build tool arguments shared by sftp and scp from the loaded PROFILE_* globals.
transfer_build_common_args() {
    local option
    TRANSFER_ARGV=(-P "$PROFILE_PORT")
    if [ -n "$PROFILE_PROXY_JUMP" ]; then
        TRANSFER_ARGV+=(-o "ProxyJump=$PROFILE_PROXY_JUMP")
    fi
    if [ "$PROFILE_AUTH" = "key" ]; then
        TRANSFER_ARGV+=(-i "$PROFILE_IDENTITY" -o "IdentitiesOnly=yes")
        if [ -n "$PROFILE_CERTIFICATE" ]; then
            TRANSFER_ARGV+=(-o "CertificateFile=$PROFILE_CERTIFICATE")
        fi
    fi
    if [ -n "$PROFILE_CONNECT_TIMEOUT" ]; then
        TRANSFER_ARGV+=(-o "ConnectTimeout=$PROFILE_CONNECT_TIMEOUT")
    fi
    if [ -n "$PROFILE_KEEPALIVE" ]; then
        TRANSFER_ARGV+=(-o "ServerAliveInterval=$PROFILE_KEEPALIVE")
    fi
    if [ "$PROFILE_COMPRESSION" = "on" ]; then
        TRANSFER_ARGV+=(-o "Compression=yes")
    fi
    for option in ${PROFILE_OPTIONS[@]+"${PROFILE_OPTIONS[@]}"}; do
        TRANSFER_ARGV+=(-o "$option")
    done
}

# Execute the transfer tool with the loaded profile. Tool args are passed after
# the options in TRANSFER_ARGV (already built by the caller). Returns the tool
# exit status.
transfer_execute() {
    local name=$1 tool_bin=$2
    shift 2
    local timeout=30 password="" rc=0
    if [ -n "$PROFILE_CONNECT_TIMEOUT" ]; then
        timeout=$((PROFILE_CONNECT_TIMEOUT + 15))
    fi

    if [ ! -x "$tool_bin" ]; then
        log_error "Transfer tool not found or not executable: ${tool_bin}"
        return 1
    fi

    if [ "$PROFILE_AUTH" != "password" ]; then
        local direct_rc=0
        "$tool_bin" "$@" || direct_rc=$?
        return "$direct_rc"
    fi

    if [ ! -x "$EXPECT_BIN" ]; then
        log_error "${EXPECT_BIN} not found: install expect first"
        return 1
    fi

    local script_file="${SCRIPTS_DIR}/ssh-${name}"
    if grep -q '^# Credential: service hop:' "$script_file"; then
        if ! keyring_available; then
            log_error "$(keyring_missing_hint)"
            return 1
        fi
        if ! password=$(keyring_lookup "$name"); then
            log_error "Failed to read system keyring credential (service ${KEYRING_SERVICE_PREFIX}${name}); set it with hop edit"
            return 1
        fi
        if [ -z "$password" ]; then
            log_error "System keyring credential is empty (service ${KEYRING_SERVICE_PREFIX}${name}); set it with hop edit"
            return 1
        fi
    else
        password=$(legacy_script_password "$script_file")
        if [ -z "$password" ]; then
            log_error "No inline password found in legacy script ssh-${name}"
            return 1
        fi
    fi

    local args_newline="" arg newline=$'\n'
    for arg in "$@"; do
        if ! profile_single_line "$arg"; then
            log_error "Transfer argument contains a control character"
            return 1
        fi
        args_newline="${args_newline:+${args_newline}${newline}}${arg}"
    done

    HOP_TRANSFER_BIN="$tool_bin" \
        HOP_TRANSFER_LABEL="ssh-${name}" \
        HOP_TRANSFER_ARGS="$args_newline" \
        HOP_TRANSFER_TIMEOUT="$timeout" \
        HOP_TRANSFER_PASSWORD="$password" \
        "$EXPECT_BIN" "$HOP_LIB_DIR/core/transfer_exec.exp" || rc=$?
    password=""
    return "$rc"
}

transfer_validate_path_arg() {
    local value=$1 label=$2
    if [ -z "$value" ]; then
        die "${label} must not be empty"
    fi
    if ! profile_single_line "$value"; then
        die "${label} must be a single line without control characters"
    fi
    if [[ "$value" == -* ]]; then
        die "${label} must not start with -: ${value}"
    fi
}

sftp_command() {
    local target="" remote_path="" have_remote=0 arg
    while [ $# -gt 0 ]; do
        arg=$1
        case "$arg" in
            -h | --help)
                show_sftp_help
                return 0
                ;;
            --)
                shift
                break
                ;;
            -*)
                die "Unknown option for sftp: ${arg} (run 'hop sftp --help')"
                ;;
            *)
                if [ -z "$target" ]; then
                    target=$arg
                elif [ "$have_remote" -eq 0 ]; then
                    remote_path=$arg
                    have_remote=1
                else
                    die "Usage: hop sftp <index|name> [remote-path]"
                fi
                ;;
        esac
        shift
    done
    while [ $# -gt 0 ]; do
        if [ -z "$target" ]; then
            target=$1
        elif [ "$have_remote" -eq 0 ]; then
            remote_path=$1
            have_remote=1
        else
            die "Usage: hop sftp <index|name> [remote-path]"
        fi
        shift
    done
    if [ -z "$target" ]; then
        die "Usage: hop sftp <index|name> [remote-path]"
    fi

    resolve_script "$target"
    local name=$RESOLVED_NAME
    transfer_require_profile "$name"

    local destination="${PROFILE_USER}@${PROFILE_HOST}"
    if [ "$have_remote" -eq 1 ]; then
        transfer_validate_path_arg "$remote_path" "remote-path"
        destination="${destination}:${remote_path}"
    fi
    transfer_build_common_args
    TRANSFER_ARGV+=("$destination")
    transfer_execute "$name" "$SFTP_BIN" ${TRANSFER_ARGV[@]+"${TRANSFER_ARGV[@]}"}
}

# Rewrite one scp path argument. Exactly one side must use the leading-colon
# remote syntax; local paths containing ':' are rejected because scp would
# interpret them as a remote host.
scp_prepare_path() {
    local value=$1 label=$2
    transfer_validate_path_arg "$value" "$label"
    SCP_IS_REMOTE=0
    if [[ "$value" == :* ]]; then
        SCP_IS_REMOTE=1
        SCP_PATH="${PROFILE_USER}@${PROFILE_HOST}:${value#:}"
        return 0
    fi
    if [[ "$value" == *:* ]]; then
        die "${label} must not contain ':' (prefix remote paths with ':' and use ./name for local colons)"
    fi
    SCP_PATH=$value
}

scp_command() {
    local recursive=0 positional=() arg end_options=0
    while [ $# -gt 0 ]; do
        arg=$1
        if [ "$end_options" -eq 0 ]; then
            case "$arg" in
                -h | --help)
                    show_scp_help
                    return 0
                    ;;
                -r | --recursive)
                    recursive=1
                    shift
                    continue
                    ;;
                --)
                    end_options=1
                    shift
                    continue
                    ;;
                -*)
                    die "Unknown option for scp: ${arg} (run 'hop scp --help')"
                    ;;
            esac
        fi
        positional+=("$arg")
        shift
    done
    if [ "${#positional[@]}" -ne 3 ]; then
        die "Usage: hop scp <index|name> [-r] <src> <dst>"
    fi
    local target="${positional[0]}"
    local src="${positional[1]}" dst="${positional[2]}"

    resolve_script "$target"
    local name=$RESOLVED_NAME
    transfer_require_profile "$name"

    scp_prepare_path "$src" "src"
    local src_remote=$SCP_IS_REMOTE src_path=$SCP_PATH
    scp_prepare_path "$dst" "dst"
    local dst_remote=$SCP_IS_REMOTE dst_path=$SCP_PATH
    if [ "$src_remote" -eq "$dst_remote" ]; then
        die "scp needs exactly one remote path prefixed with ':'"
    fi

    transfer_build_common_args
    if [ "$recursive" -eq 1 ]; then
        TRANSFER_ARGV+=(-r)
    fi
    TRANSFER_ARGV+=("$src_path" "$dst_path")
    transfer_execute "$name" "$SCP_BIN" ${TRANSFER_ARGV[@]+"${TRANSFER_ARGV[@]}"}
}
