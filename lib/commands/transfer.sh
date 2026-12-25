#!/bin/bash
# hop - sftp and scp commands
# Runs interactive sftp or scp over a saved profile, using the profile's
# identity, ProxyJump, options and (for password profiles) keyring password.

set -euo pipefail

show_sftp_help() {
    cat << 'EOF'
Usage: hop sftp <index|name> [remote-path]
       hop sftp <index|name> ls [remote-path]
       hop sftp <index|name> get [-r] <remote-path> [local-path]
       hop sftp <index|name> put [-r] <local-path> [remote-path]
       hop sftp <index|name> mkdir <remote-path>
       hop sftp <index|name> rmdir <remote-path>
       hop sftp <index|name> rm <remote-path>

Open an interactive SFTP session over a saved profile, or run one batch
operation. With no action, when remote-path is given, sftp starts in that
remote directory or file. Batch operations run sftp -b with strict host-key
checking: unknown or changed host keys fail instead of prompting, so trust the
host first with 'hop trust trust <name>'. Use 'hop sftp web -- ls' when a
remote directory is literally named like an action.

Key/agent batch operations also use BatchMode=yes, so they never prompt for a
password. Password profiles read the password from the system keyring; the
interactive session still confirms unknown host keys with a yes/no prompt.
rm removes a file; rmdir removes an empty directory. Paths starting with '-'
are rejected to prevent SFTP option injection.

Options:
  -r, --recursive  Recursively get or put directories
  -h, --help       Show this help

Examples:
  hop sftp web
  hop sftp web /var/log
  hop sftp web ls /var/log
  hop sftp web get /var/log/app.log ./app.log
  hop sftp web put -r ./dist /srv/app/dist
  hop sftp web mkdir /srv/app/releases
  hop sftp web rm /srv/app/old.log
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
# exit status. Set TRANSFER_BATCH_MODE=1 for non-interactive batch commands.
TRANSFER_BATCH_MODE=0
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
        HOP_TRANSFER_BATCH="$TRANSFER_BATCH_MODE" \
        "$EXPECT_BIN" "$HOP_LIB_DIR/core/transfer_exec.exp" || rc=$?
    password=""
    TRANSFER_BATCH_MODE=0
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

# Quote one path for an sftp batch command. Control characters are rejected by
# the caller; double quotes and backslashes are escaped for sftp's parser.
sftp_quote_path() {
    local value=$1
    value=${value//\\/\\\\}
    value=${value//\"/\\\"}
    printf '"%s"' "$value"
}

# Write a batch command file in a private temp directory and run sftp -b over
# the loaded profile. File contents are never passed through argv.
sftp_run_batch() {
    local name=$1 action=$2
    shift 2
    local work batch line rc=0
    work=$(mktemp -d "${TMPDIR:-/tmp}/hop-sftp.XXXXXX") || die "Failed to create SFTP work directory"
    HOP_TEMP_DIRS+=("$work")
    batch="${work}/commands.sftp"
    : > "$batch" || die "Failed to create SFTP batch file"
    chmod 600 "$batch" || die "Failed to secure SFTP batch file"
    for line in "$@"; do
        printf '%s\n' "$line" >> "$batch" || die "Failed to write SFTP batch file"
    done

    transfer_build_common_args
    TRANSFER_ARGV+=(-o "StrictHostKeyChecking=yes")
    if [ "$PROFILE_AUTH" != "password" ]; then
        TRANSFER_ARGV+=(-o "BatchMode=yes")
    fi
    TRANSFER_ARGV+=(-b "$batch" "${PROFILE_USER}@${PROFILE_HOST}")
    TRANSFER_BATCH_MODE=1
    transfer_execute "$name" "$SFTP_BIN" ${TRANSFER_ARGV[@]+"${TRANSFER_ARGV[@]}"} || rc=$?
    if [ "$rc" -ne 0 ]; then
        log_error "SFTP ${action} failed for ${name} (sftp exited ${rc})"
        return "$rc"
    fi
    return 0
}

sftp_batch_command() {
    local action=$1
    shift
    local remote_path="" local_path="" recursive=0 end_options=0 arg
    case "$action" in
        ls)
            if [ $# -gt 1 ]; then
                die "Usage: hop sftp <index|name> ls [remote-path]"
            fi
            if [ $# -eq 1 ]; then
                transfer_validate_path_arg "$1" "remote-path"
                remote_path=$1
            fi
            if [ -n "$remote_path" ]; then
                sftp_run_batch "$SFTP_NAME" ls "ls -l $(sftp_quote_path "$remote_path")"
            else
                sftp_run_batch "$SFTP_NAME" ls "ls -l"
            fi
            return $?
            ;;
        mkdir | rmdir | rm)
            if [ $# -ne 1 ]; then
                die "Usage: hop sftp <index|name> ${action} <remote-path>"
            fi
            transfer_validate_path_arg "$1" "remote-path"
            remote_path=$1
            sftp_run_batch "$SFTP_NAME" "$action" "${action} $(sftp_quote_path "$remote_path")"
            local rc=$?
            if [ "$rc" -ne 0 ]; then
                return "$rc"
            fi
            case "$action" in
                mkdir) log_success "Created remote directory: ${remote_path}" ;;
                rmdir) log_success "Removed remote directory: ${remote_path}" ;;
                rm) log_success "Removed remote file: ${remote_path}" ;;
            esac
            return 0
            ;;
        get | put)
            while [ $# -gt 0 ]; do
                arg=$1
                case "$arg" in
                    --)
                        end_options=1
                        ;;
                    -r | --recursive)
                        if [ "$end_options" -eq 1 ]; then
                            die "Unknown option for sftp ${action}: ${arg} (run 'hop sftp --help')"
                        fi
                        recursive=1
                        ;;
                    -*)
                        if [ "$end_options" -eq 0 ]; then
                            die "Unknown option for sftp ${action}: ${arg} (run 'hop sftp --help')"
                        fi
                        if [ -z "$remote_path" ] && [ -z "$local_path" ]; then
                            if [ "$action" = "get" ]; then
                                remote_path=$arg
                            else
                                local_path=$arg
                            fi
                        elif [ "$action" = "get" ] && [ -z "$local_path" ]; then
                            local_path=$arg
                        elif [ "$action" = "put" ] && [ -z "$remote_path" ]; then
                            remote_path=$arg
                        else
                            die "Usage: hop sftp <index|name> ${action} [-r] <source> [destination]"
                        fi
                        ;;
                    *)
                        if [ -z "$remote_path" ] && [ -z "$local_path" ]; then
                            # First positional is filled per direction below.
                            if [ "$action" = "get" ]; then
                                remote_path=$arg
                            else
                                local_path=$arg
                            fi
                        elif [ "$action" = "get" ] && [ -z "$local_path" ]; then
                            local_path=$arg
                        elif [ "$action" = "put" ] && [ -z "$remote_path" ]; then
                            remote_path=$arg
                        else
                            die "Usage: hop sftp <index|name> ${action} [-r] <source> [destination]"
                        fi
                        ;;
                esac
                shift
            done
            if [ "$action" = "get" ]; then
                if [ -z "$remote_path" ]; then
                    die "Usage: hop sftp <index|name> get [-r] <remote-path> [local-path]"
                fi
                transfer_validate_path_arg "$remote_path" "remote-path"
                if [ -z "$local_path" ]; then
                    local base=${remote_path%/}
                    base=${base##*/}
                    if [ -z "$base" ] || [ "$base" = "." ] || [ "$base" = ".." ]; then
                        die "Local path is required when remote-path has no file name: ${remote_path}"
                    fi
                    local_path=$base
                fi
                transfer_validate_path_arg "$local_path" "local-path"
                if [ "$recursive" -eq 1 ]; then
                    sftp_run_batch "$SFTP_NAME" get "get -r $(sftp_quote_path "$remote_path") $(sftp_quote_path "$local_path")"
                else
                    sftp_run_batch "$SFTP_NAME" get "get $(sftp_quote_path "$remote_path") $(sftp_quote_path "$local_path")"
                fi
                local rc=$?
                if [ "$rc" -ne 0 ]; then
                    return "$rc"
                fi
                log_success "Downloaded ${remote_path} to ${local_path}"
                return 0
            fi
            if [ -z "$local_path" ]; then
                die "Usage: hop sftp <index|name> put [-r] <local-path> [remote-path]"
            fi
            transfer_validate_path_arg "$local_path" "local-path"
            if [ ! -e "$local_path" ]; then
                die "Local path not found: ${local_path}"
            fi
            if [ -d "$local_path" ] && [ "$recursive" -ne 1 ]; then
                die "Local path is a directory; pass -r to upload it recursively: ${local_path}"
            fi
            if [ -z "$remote_path" ]; then
                local base=${local_path%/}
                base=${base##*/}
                if [ -z "$base" ] || [ "$base" = "." ] || [ "$base" = ".." ]; then
                    die "Remote path is required when local-path has no file name: ${local_path}"
                fi
                remote_path=$base
            fi
            transfer_validate_path_arg "$remote_path" "remote-path"
            if [ "$recursive" -eq 1 ]; then
                sftp_run_batch "$SFTP_NAME" put "put -r $(sftp_quote_path "$local_path") $(sftp_quote_path "$remote_path")"
            else
                sftp_run_batch "$SFTP_NAME" put "put $(sftp_quote_path "$local_path") $(sftp_quote_path "$remote_path")"
            fi
            local rc=$?
            if [ "$rc" -ne 0 ]; then
                return "$rc"
            fi
            log_success "Uploaded ${local_path} to ${remote_path}"
            return 0
            ;;
        *)
            die "Unknown sftp action: ${action}"
            ;;
    esac
}

sftp_command() {
    local target="" remote_path="" have_remote=0 arg
    local -a positionals=()
    local after_target=0 saw_separator=0
    while [ $# -gt 0 ]; do
        arg=$1
        if [ "$after_target" -eq 0 ]; then
            case "$arg" in
                -h | --help)
                    show_sftp_help
                    return 0
                    ;;
                --)
                    if [ $# -lt 2 ]; then
                        die "Usage: hop sftp <index|name> [remote-path]"
                    fi
                    shift
                    target=$1
                    after_target=1
                    ;;
                -*)
                    die "Unknown option for sftp: ${arg} (run 'hop sftp --help')"
                    ;;
                *)
                    target=$arg
                    after_target=1
                    ;;
            esac
            shift
            continue
        fi
        if [ "$saw_separator" -eq 0 ] && [ "$arg" = "--" ] && [ "${#positionals[@]}" -eq 0 ]; then
            saw_separator=1
            shift
            continue
        fi
        positionals+=("$arg")
        shift
    done
    if [ -z "$target" ]; then
        die "Usage: hop sftp <index|name> [remote-path]"
    fi

    resolve_script "$target"
    local name=$RESOLVED_NAME
    transfer_require_profile "$name"
    SFTP_NAME=$name

    if [ "$saw_separator" -eq 0 ] && [ "${#positionals[@]}" -gt 0 ]; then
        case "${positionals[0]}" in
            ls | get | put | mkdir | rmdir | rm)
                local action=${positionals[0]}
                local -a action_args=()
                local i
                for ((i = 1; i < ${#positionals[@]}; i++)); do
                    action_args+=("${positionals[$i]}")
                done
                sftp_batch_command "$action" ${action_args[@]+"${action_args[@]}"}
                return $?
                ;;
        esac
    fi

    if [ "${#positionals[@]}" -gt 1 ]; then
        die "Usage: hop sftp <index|name> [remote-path]"
    fi
    if [ "${#positionals[@]}" -eq 1 ]; then
        remote_path=${positionals[0]}
        have_remote=1
    fi

    local destination="${PROFILE_USER}@${PROFILE_HOST}"
    if [ "$have_remote" -eq 1 ]; then
        transfer_validate_path_arg "$remote_path" "remote-path"
        destination="${destination}:${remote_path}"
    fi
    transfer_build_common_args
    TRANSFER_ARGV+=("$destination")
    TRANSFER_BATCH_MODE=0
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
