#!/bin/bash
# hop - create command
# Builds a structured connection profile and generates ssh-<name> for it:
# an expect wrapper for keyring passwords, or a direct ssh launcher for
# key/agent authentication.

set -euo pipefail

show_create_help() {
    cat << 'EOF'
Usage: hop create <name> <user> <host> [comment] [options]

Create a new SSH connection profile as ssh-<name>. Authentication defaults to
password: the password is entered interactively and stored in the system
keyring (macOS Keychain or Linux Secret Service) under service hop:<name>.
Use --auth key with --identity, or --auth agent, for keyring-free key/agent
authentication. Passwords are never accepted on the command line.

Options:
  -p, --port N                 SSH port (default: 22)
      --auth MODE              password, key, or agent (default: password)
      --identity PATH          private key file (required for key auth)
      --certificate PATH       OpenSSH certificate file (key auth only)
      --proxy-jump TARGET      OpenSSH ProxyJump target, e.g. user@bastion:22
      --connect-timeout N      ConnectTimeout seconds (1-3600)
      --keepalive N            ServerAliveInterval seconds (1-86400)
      --compression on|off     SSH compression (default: off)
      --agent-forward on|off   Forward ssh-agent (default: off)
      --warn-pct N             Per-host warning threshold override (1-99)
      --crit-pct N             Per-host critical threshold override (1-100)
      --local-forward SPEC     LocalForward specification; repeatable
      --remote-forward SPEC    RemoteForward specification; repeatable
      --dynamic-forward SPEC   DynamicForward specification; repeatable
      --ssh-option KEY=VALUE   Extra ssh -o option; repeatable
      --group NAME             Group label shown in profile details
      --tags LIST              Comma-separated tags
      --comment TEXT           Optional note (or pass it positionally)
  -h, --help                   Show this help

Examples:
  hop create web deploy 192.0.2.10 --port 2222 "Public web server"
  hop create gpu root 192.0.2.20 --auth key --identity ~/.ssh/id_ed25519 \
      --proxy-jump ops@bastion --local-forward 8080:127.0.0.1:80
  hop create lab admin 192.0.2.30 --auth agent --tags lab,gpu
EOF
}

# Emit the structured metadata block shared by password and direct scripts.
profile_emit_metadata() {
    printf '%s\n' '# hop-profile: 1'
    printf '%s\n' "# hop-user: ${PROFILE_USER}"
    printf '%s\n' "# hop-host: ${PROFILE_HOST}"
    printf '%s\n' "# hop-port: ${PROFILE_PORT}"
    printf '%s\n' "# hop-auth: ${PROFILE_AUTH}"
    if [ -n "$PROFILE_COMMENT" ]; then
        printf '%s\n' "# hop-comment: ${PROFILE_COMMENT}"
    fi
    if [ -n "$PROFILE_IDENTITY" ]; then
        printf '%s\n' "# hop-identity: ${PROFILE_IDENTITY}"
    fi
    if [ -n "$PROFILE_CERTIFICATE" ]; then
        printf '%s\n' "# hop-certificate: ${PROFILE_CERTIFICATE}"
    fi
    if [ -n "$PROFILE_PROXY_JUMP" ]; then
        printf '%s\n' "# hop-proxy-jump: ${PROFILE_PROXY_JUMP}"
    fi
    if [ -n "$PROFILE_CONNECT_TIMEOUT" ]; then
        printf '%s\n' "# hop-connect-timeout: ${PROFILE_CONNECT_TIMEOUT}"
    fi
    if [ -n "$PROFILE_KEEPALIVE" ]; then
        printf '%s\n' "# hop-keepalive: ${PROFILE_KEEPALIVE}"
    fi
    printf '%s\n' "# hop-compression: ${PROFILE_COMPRESSION}"
    printf '%s\n' "# hop-agent-forward: ${PROFILE_AGENT_FORWARD}"
    if [ -n "$PROFILE_WARN_PCT" ]; then
        printf '%s\n' "# hop-warn-pct: ${PROFILE_WARN_PCT}"
    fi
    if [ -n "$PROFILE_CRIT_PCT" ]; then
        printf '%s\n' "# hop-crit-pct: ${PROFILE_CRIT_PCT}"
    fi
    if [ -n "$PROFILE_GROUP" ]; then
        printf '%s\n' "# hop-group: ${PROFILE_GROUP}"
    fi
    if [ -n "$PROFILE_TAGS" ]; then
        printf '%s\n' "# hop-tags: ${PROFILE_TAGS}"
    fi
    local option spec
    for option in ${PROFILE_OPTIONS[@]+"${PROFILE_OPTIONS[@]}"}; do
        printf '%s\n' "# hop-option: ${option}"
    done
    for spec in ${PROFILE_FORWARD_LOCAL[@]+"${PROFILE_FORWARD_LOCAL[@]}"}; do
        printf '%s\n' "# hop-forward-local: ${spec}"
    done
    for spec in ${PROFILE_FORWARD_REMOTE[@]+"${PROFILE_FORWARD_REMOTE[@]}"}; do
        printf '%s\n' "# hop-forward-remote: ${spec}"
    done
    for spec in ${PROFILE_FORWARD_DYNAMIC[@]+"${PROFILE_FORWARD_DYNAMIC[@]}"}; do
        printf '%s\n' "# hop-forward-dynamic: ${spec}"
    done
}

# Write the password expect wrapper. The password itself is never stored in
# the file; the wrapper reads it from the system keyring at run time and asks
# the user to confirm an unknown host key instead of auto-answering yes.
write_password_script() {
    local target=$1
    local name=$2
    local lookup_command script_timeout="$PROFILE_CONNECT_TIMEOUT"
    lookup_command=$(keyring_expect_lookup)
    if [ -z "$script_timeout" ]; then
        script_timeout=30
    else
        script_timeout=$((script_timeout + 15))
    fi
    profile_build_argv

    {
        printf '#!/usr/bin/expect -f\n'
        profile_emit_metadata
        printf '%s\n' '# Generated by hop. The password is read from the system keyring at run time.'
        printf '%s\n' "# Credential: service ${KEYRING_SERVICE_PREFIX}${name}, account \$env(USER)"
        printf 'set timeout %s\n' "$script_timeout"
        printf 'set service "%s"\n' "${KEYRING_SERVICE_PREFIX}${name}"
        printf 'set label "ssh-%s"\n' "$name"
        printf 'if {[catch {exec %s} output]} {\n' "$lookup_command"
        cat << 'EOF'
    puts stderr "$label: failed to read system keyring credential (service $service): $output"
    exit 1
}
set password [string trimright $output "\r\n"]
if {$password eq ""} {
    puts stderr "$label: system keyring credential is empty (service $service); set it with hop edit"
    exit 1
}
EOF
        printf 'set args [list {%s}' "$SSH_BIN"
        local arg
        for arg in "${PROFILE_ARGV[@]}"; do
            printf ' {%s}' "$arg"
        done
        printf ']\n'
        cat << 'EOF'
if {$argc > 0} {
    set args [concat $args $argv]
}
spawn {*}$args
expect {
    "*Host key verification failed*" {
        puts stderr "$label: host key verification failed (known_hosts does not match this server)"
        exit 1
    }
    "*IDENTIFICATION HAS CHANGED*" {
        puts stderr "$label: host key changed; remove the old key with ssh-keygen -R before retrying"
        exit 1
    }
    "*yes/no*" {
        send_user "$label: host key is not in known_hosts.\n"
        while {1} {
            send_user "Continue connecting and add this host key? (yes/no): "
            set saved_timeout $timeout
            set timeout 120
            expect_user -nocase -re "^(.*)\r?\n$" {
                set answer [string trim [string tolower $expect_out(1,string)]]
            } timeout {
                set timeout $saved_timeout
                send "no\r"
                puts stderr "$label: no host key confirmation received; connection cancelled"
                exit 1
            } eof {
                set timeout $saved_timeout
                send "no\r"
                puts stderr "$label: no host key confirmation received; connection cancelled"
                exit 1
            }
            set timeout $saved_timeout
            if {$answer eq "yes" || $answer eq "no"} {
                break
            }
            send_user "Please answer yes or no.\n"
        }
        if {$answer eq "no"} {
            send "no\r"
            puts stderr "$label: host key was not accepted"
            exit 1
        }
        send "yes\r"
        expect {
            "*Host key verification failed*" {
                puts stderr "$label: host key verification failed after confirmation"
                exit 1
            }
            "*IDENTIFICATION HAS CHANGED*" {
                puts stderr "$label: host key changed"
                exit 1
            }
            -re {[Pp]assword:} {
                send -- "$password\r"
            }
            timeout {
                puts stderr "$label: timed out waiting for the password prompt after host confirmation"
                exit 1
            }
            eof {
                puts stderr "$label: connection closed after host confirmation"
                exit 1
            }
        }
    }
    -re {[Pp]assword:} {
        send -- "$password\r"
    }
    timeout {
        puts stderr "$label: timed out waiting for the login prompt"
        exit 1
    }
    eof {
        puts stderr "$label: connection closed before authentication"
        exit 1
    }
}
interact
set result [wait]
set code [lindex $result 3]
if {![string is integer -strict $code]} {
    set code 1
}
exit $code
EOF
    } > "$target"
}

# Write a direct ssh launcher for key or agent authentication. Remote commands
# (status probes) run with BatchMode and strict host-key checking so probes
# never block on a prompt.
write_direct_script() {
    local target=$1
    local name=$2
    local -a quoted=()
    local arg ssh_quoted

    profile_build_argv
    ssh_quoted=$(profile_shell_quote "$SSH_BIN")
    for arg in "${PROFILE_ARGV[@]}"; do
        quoted+=("$(profile_shell_quote "$arg")")
    done

    {
        printf '#!/bin/sh\n'
        profile_emit_metadata
        printf '%s\n' "# Generated by hop. Authentication: ${PROFILE_AUTH}; no password is stored."
        printf 'if [ "$#" -gt 0 ]; then\n'
        printf '    exec %s' "$ssh_quoted"
        printf ' %s' "$(profile_shell_quote "-o")" "$(profile_shell_quote "BatchMode=yes")"
        printf ' %s' "$(profile_shell_quote "-o")" "$(profile_shell_quote "StrictHostKeyChecking=yes")"
        for arg in "${quoted[@]}"; do
            printf ' %s' "$arg"
        done
        printf ' "$@"\n'
        printf 'fi\n'
        printf 'exec %s' "$ssh_quoted"
        for arg in "${quoted[@]}"; do
            printf ' %s' "$arg"
        done
        printf '\n'
    } > "$target"
}

write_profile_script() {
    local target=$1
    local name=$2
    if [ "$PROFILE_AUTH" = "password" ]; then
        write_password_script "$target" "$name"
    else
        write_direct_script "$target" "$name"
    fi
}

# Remove a stored keyring credential when a profile switches away from
# password authentication. Missing items are expected; real failures warn.
profile_remove_stored_credential() {
    local name=$1 rc=0
    if ! keyring_available; then
        log_warning "Old credential cleanup skipped: $(keyring_missing_hint)"
        return 0
    fi
    keyring_delete "$name" || rc=$?
    if [ "$rc" -eq 0 ]; then
        log_success "Removed old stored credential: service ${KEYRING_SERVICE_PREFIX}${name}"
    elif [ "$rc" -eq 2 ]; then
        return 0
    else
        log_warning "Warning: failed to remove old keyring credential for service ${KEYRING_SERVICE_PREFIX}${name}: ${KEYRING_DELETE_OUTPUT}"
    fi
    return 0
}

# Validate and install the current PROFILE_* globals as ssh-<PROFILE_NAME>.
# store_fn is called as "<store_fn> <name> [store args...]" only for password
# profiles. Returns 0 on success; on failure leaves the live script untouched,
# sets CREATE_ERROR, and returns 1.
install_profile_script() {
    local store_fn=$1 rollback_credential=$2
    shift 2
    CREATE_ERROR=""

    if ! is_valid_name "${PROFILE_NAME:-}"; then
        CREATE_ERROR="Invalid script name: ${PROFILE_NAME:-} (must start with a letter or digit; only letters, digits, . _ - allowed)"
        return 1
    fi
    if ! profile_validate; then
        CREATE_ERROR=$PROFILE_ERROR
        return 1
    fi

    if [ "$PROFILE_AUTH" = "password" ]; then
        if [ -z "${USER:-}" ]; then
            CREATE_ERROR="USER is not set; cannot determine the keyring account"
            return 1
        fi
        if ! keyring_available; then
            CREATE_ERROR="$(keyring_missing_hint)"
            return 1
        fi
        if [ ! -x "$EXPECT_BIN" ]; then
            local expect_hint="brew install expect"
            if [ "$HOP_OS" = "linux" ]; then
                expect_hint="apt install expect"
            fi
            CREATE_ERROR="${EXPECT_BIN} not found: install expect first (e.g. ${expect_hint})"
            return 1
        fi
    fi

    ensure_scripts_dir

    local tmp_file=''
    if ! tmp_file=$(mktemp "${SCRIPTS_DIR}/.ssh-${PROFILE_NAME}.tmp.XXXXXX"); then
        CREATE_ERROR="Failed to create a temp file in ${SCRIPTS_DIR}"
        return 1
    fi
    HOP_TEMP_FILES+=("$tmp_file")

    if ! write_profile_script "$tmp_file" "$PROFILE_NAME"; then
        rm -f -- "$tmp_file"
        CREATE_ERROR="Failed to write temp script: ${tmp_file}"
        return 1
    fi
    if ! chmod 700 "$tmp_file"; then
        rm -f -- "$tmp_file"
        CREATE_ERROR="Failed to set script permissions; ssh-${PROFILE_NAME} was not changed"
        return 1
    fi

    local stored=0
    if [ "$PROFILE_AUTH" = "password" ]; then
        KEYRING_STORE_OUTPUT=""
        if ! "$store_fn" "$PROFILE_NAME" "$@"; then
            rm -f -- "$tmp_file"
            CREATE_ERROR="Failed to store the password in the system keyring; ssh-${PROFILE_NAME} was not changed"
            if [ -n "${KEYRING_STORE_OUTPUT:-}" ]; then
                CREATE_ERROR="${CREATE_ERROR} (${KEYRING_STORE_OUTPUT})"
            fi
            return 1
        fi
        stored=1
    fi

    local script_file="${SCRIPTS_DIR}/ssh-${PROFILE_NAME}"
    if ! mv -f -- "$tmp_file" "$script_file"; then
        rm -f -- "$tmp_file"
        if [ "$rollback_credential" = "1" ] && [ "$stored" = "1" ]; then
            local rollback_rc=0
            keyring_delete "$PROFILE_NAME" > /dev/null 2>&1 || rollback_rc=$?
            if [ "$rollback_rc" -eq 1 ]; then
                log_warning "Warning: failed to roll back the keyring item; delete service ${KEYRING_SERVICE_PREFIX}${PROFILE_NAME} manually"
            fi
        fi
        CREATE_ERROR="Failed to install script: ${script_file}"
        return 1
    fi
    return 0
}

# Create or update a profile from the interactive form. Password profiles
# store the collected password; key/agent profiles touch no keyring entry.
create_profile_from_form() {
    local password=$1
    if [ "$PROFILE_AUTH" = "password" ]; then
        if ! install_profile_script keyring_store_password 1 "$password"; then
            return 1
        fi
        log_success "Created script: ${SCRIPTS_DIR}/ssh-${PROFILE_NAME}"
        echo "  Run: ssh-${PROFILE_NAME} (password saved in the system keyring under service ${KEYRING_SERVICE_PREFIX}${PROFILE_NAME})"
    else
        if ! install_profile_script ":" 0; then
            return 1
        fi
        log_success "Created script: ${SCRIPTS_DIR}/ssh-${PROFILE_NAME}"
        echo "  Run: ssh-${PROFILE_NAME} (authentication: $(profile_auth_summary))"
    fi
    return 0
}

# Read the old script's auth mode without touching the new PROFILE_* globals.
profile_old_auth() {
    local file=$1
    [ -f "$file" ] || { printf ''; return 0; }
    if grep -q '^# hop-profile: 1$' "$file"; then
        awk '
            /^# hop-auth: / {
                sub(/^# hop-auth: /, "")
                print
                exit
            }
        ' "$file"
    else
        printf 'password'
    fi
}

create_script() {
    profile_cli_parse create "$@"
    if [ "$CLI_HELP" -eq 1 ]; then
        show_create_help
        return 0
    fi
    if [ "${#CLI_POSITIONAL[@]}" -lt 3 ] || [ "${#CLI_POSITIONAL[@]}" -gt 4 ]; then
        die "Usage: hop create <name> <user> <host> [comment] [options] (run 'hop create --help')"
    fi
    local comment=""
    if [ "${#CLI_POSITIONAL[@]}" -eq 4 ]; then
        if [ "$CLI_COMMENT_SET" -eq 1 ]; then
            die "Comment given both positionally and with --comment"
        fi
        comment=${CLI_POSITIONAL[3]}
    elif [ "$CLI_COMMENT_SET" -eq 1 ]; then
        comment=$CLI_COMMENT
    fi

    local name=${CLI_POSITIONAL[0]}
    is_valid_name "${name}" || die "Invalid script name: ${name} (must start with a letter or digit; only letters, digits, . _ - allowed)"

    profile_reset
    PROFILE_NAME=$name
    PROFILE_USER=${CLI_POSITIONAL[1]}
    PROFILE_HOST=${CLI_POSITIONAL[2]}
    PROFILE_PORT="22"
    if [ "$CLI_PORT_SET" -eq 1 ]; then PROFILE_PORT=$CLI_PORT; fi
    PROFILE_COMMENT=$comment
    PROFILE_AUTH="password"
    if [ "$CLI_AUTH_SET" -eq 1 ]; then PROFILE_AUTH=$CLI_AUTH; fi
    PROFILE_IDENTITY=$CLI_IDENTITY
    PROFILE_CERTIFICATE=$CLI_CERTIFICATE
    PROFILE_PROXY_JUMP=$CLI_PROXY_JUMP
    PROFILE_CONNECT_TIMEOUT=$CLI_CONNECT_TIMEOUT
    PROFILE_KEEPALIVE=$CLI_KEEPALIVE
    PROFILE_COMPRESSION="off"
    if [ "$CLI_COMPRESSION_SET" -eq 1 ]; then PROFILE_COMPRESSION=$CLI_COMPRESSION; fi
    PROFILE_AGENT_FORWARD="off"
    if [ "$CLI_AGENT_FORWARD_SET" -eq 1 ]; then PROFILE_AGENT_FORWARD=$CLI_AGENT_FORWARD; fi
    PROFILE_WARN_PCT=$CLI_WARN_PCT
    PROFILE_CRIT_PCT=$CLI_CRIT_PCT
    PROFILE_GROUP=$CLI_GROUP
    PROFILE_TAGS=$CLI_TAGS
    PROFILE_OPTIONS=(${CLI_OPTIONS[@]+"${CLI_OPTIONS[@]}"})
    PROFILE_FORWARD_LOCAL=(${CLI_LOCAL_FORWARD[@]+"${CLI_LOCAL_FORWARD[@]}"})
    PROFILE_FORWARD_REMOTE=(${CLI_REMOTE_FORWARD[@]+"${CLI_REMOTE_FORWARD[@]}"})
    PROFILE_FORWARD_DYNAMIC=(${CLI_DYNAMIC_FORWARD[@]+"${CLI_DYNAMIC_FORWARD[@]}"})

    if ! profile_validate; then
        die "$PROFILE_ERROR"
    fi

    local script_file="${SCRIPTS_DIR}/ssh-${PROFILE_NAME}"
    local duplicate="" existing_name existing_file duplicate_user duplicate_host duplicate_port
    duplicate_user=$PROFILE_USER
    duplicate_host=$PROFILE_HOST
    duplicate_port=$PROFILE_PORT
    for existing_file in "${SCRIPTS_DIR}"/ssh-*; do
        [ -f "$existing_file" ] || continue
        existing_name=${existing_file##*/ssh-}
        [ "$existing_name" = "$PROFILE_NAME" ] && continue
        profile_load_from_script "$existing_file"
        if [ "$PROFILE_USER" = "$duplicate_user" ] && [ "$PROFILE_HOST" = "$duplicate_host" ] && [ "$PROFILE_PORT" = "$duplicate_port" ]; then
            duplicate="${duplicate:+${duplicate}, }ssh-${existing_name}"
        fi
    done
    profile_reset
    PROFILE_NAME=$name
    PROFILE_USER=$duplicate_user
    PROFILE_HOST=$duplicate_host
    PROFILE_PORT=$duplicate_port
    PROFILE_COMMENT=$comment
    PROFILE_AUTH="password"
    if [ "$CLI_AUTH_SET" -eq 1 ]; then PROFILE_AUTH=$CLI_AUTH; fi
    PROFILE_IDENTITY=$CLI_IDENTITY
    PROFILE_CERTIFICATE=$CLI_CERTIFICATE
    PROFILE_PROXY_JUMP=$CLI_PROXY_JUMP
    PROFILE_CONNECT_TIMEOUT=$CLI_CONNECT_TIMEOUT
    PROFILE_KEEPALIVE=$CLI_KEEPALIVE
    PROFILE_COMPRESSION="off"
    if [ "$CLI_COMPRESSION_SET" -eq 1 ]; then PROFILE_COMPRESSION=$CLI_COMPRESSION; fi
    PROFILE_AGENT_FORWARD="off"
    if [ "$CLI_AGENT_FORWARD_SET" -eq 1 ]; then PROFILE_AGENT_FORWARD=$CLI_AGENT_FORWARD; fi
    PROFILE_WARN_PCT=$CLI_WARN_PCT
    PROFILE_CRIT_PCT=$CLI_CRIT_PCT
    PROFILE_GROUP=$CLI_GROUP
    PROFILE_TAGS=$CLI_TAGS
    PROFILE_OPTIONS=(${CLI_OPTIONS[@]+"${CLI_OPTIONS[@]}"})
    PROFILE_FORWARD_LOCAL=(${CLI_LOCAL_FORWARD[@]+"${CLI_LOCAL_FORWARD[@]}"})
    PROFILE_FORWARD_REMOTE=(${CLI_REMOTE_FORWARD[@]+"${CLI_REMOTE_FORWARD[@]}"})
    PROFILE_FORWARD_DYNAMIC=(${CLI_DYNAMIC_FORWARD[@]+"${CLI_DYNAMIC_FORWARD[@]}"})
    if [ -n "$duplicate" ]; then
        log_warning "Same target is already configured in: ${duplicate}"
    fi
    local old_auth=""
    if [ -f "$script_file" ]; then
        old_auth=$(profile_old_auth "$script_file")
        log_warning "Script ssh-${PROFILE_NAME} already exists"
        local confirm=''
        read -r -p "Overwrite? (y/N): " confirm || confirm=''
        if [ "$confirm" != "y" ] && [ "$confirm" != "Y" ]; then
            echo "Cancelled"
            return 0
        fi
    fi

    if [ "$PROFILE_AUTH" = "password" ]; then
        if ! install_profile_script keyring_store_interactive 1; then
            die "$CREATE_ERROR"
        fi
    else
        if ! install_profile_script ":" 0; then
            die "$CREATE_ERROR"
        fi
        if [ "$old_auth" = "password" ]; then
            profile_remove_stored_credential "$PROFILE_NAME"
        fi
    fi

    log_success "Created script: ${script_file}"
    if [ "$PROFILE_AUTH" = "password" ]; then
        echo "  Run: ssh-${PROFILE_NAME} (password saved in the system keyring under service ${KEYRING_SERVICE_PREFIX}${PROFILE_NAME})"
    else
        echo "  Run: ssh-${PROFILE_NAME} (authentication: $(profile_auth_summary))"
    fi
}
