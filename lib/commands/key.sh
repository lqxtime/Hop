#!/bin/bash
# hop - SSH key deployment and verification
# Deploys a local public key into a server's authorized_keys idempotently and
# checks whether public-key authentication works without interactive prompts.

set -euo pipefail

show_key_help() {
    cat << 'EOF'
Usage: hop key deploy <index|name> [--identity PATH] [--timeout N]
       hop key check  <index|name> [--identity PATH] [--timeout N]
       hop key list   [--json]

Deploy installs one local public key into the remote user's
~/.ssh/authorized_keys (mode 600, directory 700) and never duplicates an
existing entry. For key-auth profiles the profile identity is used unless
--identity overrides it; password and agent profiles require --identity PATH.

Check tests public-key authentication with BatchMode and strict host-key
checking, so unknown host keys or missing keys fail explicitly and no password
is ever sent. It exits non-zero on failure.

List shows local public keys in ~/.ssh, their fingerprints, and which saved
profiles use each key. It never reads private key material or prompts for a
passphrase.

Options:
      --identity PATH  Public key for deploy; private key for check
      --timeout N      Connection timeout in seconds (default: 10, 1-120)
  -h, --help           Show this help

Examples:
  hop key list
  hop key deploy web
  hop key deploy web --identity ~/.ssh/id_ed25519.pub
  hop key check web
  hop key check web --identity ~/.ssh/id_ed25519
EOF
}

key_validate_timeout() {
    local timeout=$1
    if [[ ! "$timeout" =~ ^[0-9]+$ ]] || [ "${#timeout}" -gt 3 ] ||
        [ "$((10#$timeout))" -lt 1 ] || [ "$((10#$timeout))" -gt 120 ]; then
        die "Invalid timeout: ${timeout} (expected 1-120 seconds)"
    fi
}

key_parse_options() {
    local action=$1
    shift
    KEY_ACTION=$action
    KEY_TARGET=""
    KEY_IDENTITY=""
    KEY_IDENTITY_SET=0
    KEY_TIMEOUT=10
    local arg
    while [ $# -gt 0 ]; do
        arg=$1
        case "$arg" in
            -h | --help)
                show_key_help
                exit 0
                ;;
            --identity)
                [ $# -ge 2 ] || die "--identity requires a path"
                KEY_IDENTITY=$2
                KEY_IDENTITY_SET=1
                shift
                ;;
            --identity=*)
                KEY_IDENTITY=${arg#--identity=}
                KEY_IDENTITY_SET=1
                ;;
            --timeout)
                [ $# -ge 2 ] || die "--timeout requires a value"
                KEY_TIMEOUT=$2
                shift
                ;;
            --timeout=*)
                KEY_TIMEOUT=${arg#--timeout=}
                ;;
            -*)
                die "Unknown option for key ${action}: ${arg} (run 'hop key --help')"
                ;;
            *)
                if [ -n "$KEY_TARGET" ]; then
                    die "Usage: hop key ${action} <index|name> [options]"
                fi
                KEY_TARGET=$arg
                ;;
        esac
        shift
    done
    if [ -z "$KEY_TARGET" ]; then
        die "Usage: hop key ${action} <index|name> [options] (run 'hop key --help')"
    fi
    key_validate_timeout "$KEY_TIMEOUT"
    KEY_TIMEOUT=$((10#$KEY_TIMEOUT))
    resolve_script "$KEY_TARGET"
    KEY_NAME=$RESOLVED_NAME
    KEY_SCRIPT="${SCRIPTS_DIR}/ssh-${KEY_NAME}"
}

key_deploy_command() {
    local identity=$KEY_IDENTITY identity_set=$KEY_IDENTITY_SET
    local public_key="" key_line key_shell output rc=0
    profile_load_from_script "$KEY_SCRIPT"
    if [ "$identity_set" -eq 0 ]; then
        if [ "$PROFILE_AUTH" != "key" ]; then
            die "Profile ${KEY_NAME} does not use key authentication; pass --identity PATH to choose the public key to deploy"
        fi
        identity="${PROFILE_IDENTITY}.pub"
    fi
    local expanded=$identity
    case "$expanded" in
        "~/"*) expanded="${HOME}/${expanded#~/}" ;;
    esac
    if [ ! -f "$expanded" ]; then
        die "Public key file not found: ${identity} (expected the .pub file)"
    fi
    if [ ! -r "$expanded" ]; then
        die "Public key file is not readable: ${identity}"
    fi
    IFS= read -r key_line < "$expanded" || true
    key_line=${key_line%$'\r'}
    if [ -z "$key_line" ] || [ "$(awk 'NF { n++ } END { print n + 0 }' "$expanded")" -ne 1 ]; then
        die "Public key file must contain exactly one key line: ${identity}"
    fi
    if [[ ! "$key_line" =~ ^(ssh-(rsa|ed25519|dss)|ecdsa-sha2-[a-z0-9-]+|sk-(ssh|ecdsa)-[a-z0-9-]+@openssh\.com)[[:space:]][A-Za-z0-9+/=]+([[:space:]].*)?$ ]]; then
        die "Invalid OpenSSH public key in ${identity}"
    fi
    key_shell=$(profile_shell_quote "$key_line")
    local deploy_cmd
    deploy_cmd=$(cat << DEPLOY
umask 077
mkdir -p "\$HOME/.ssh" || exit 1
chmod 700 "\$HOME/.ssh" || exit 1
touch "\$HOME/.ssh/authorized_keys" || exit 1
chmod 600 "\$HOME/.ssh/authorized_keys" || exit 1
if grep -qxF -- $key_shell "\$HOME/.ssh/authorized_keys"; then
    echo __HOP_KEY_PRESENT__
else
    printf '%s\\n' $key_shell >> "\$HOME/.ssh/authorized_keys" || exit 1
    echo __HOP_KEY_ADDED__
fi
DEPLOY
)
    output=$(remote_exec "$KEY_NAME" "$deploy_cmd" "$KEY_TIMEOUT") || rc=$?
    if [ "$rc" -ne 0 ]; then
        log_error "Key deploy failed for ${KEY_NAME}: $(status_error_message "$rc" "$KEY_NAME" /dev/null)"
        return "$rc"
    fi
    case "$output" in
        *__HOP_KEY_ADDED__*)
            log_success "Deployed public key to ${KEY_NAME} (authorized_keys updated)"
            ;;
        *__HOP_KEY_PRESENT__*)
            log_info "Public key is already authorized on ${KEY_NAME}"
            ;;
        *)
            log_error "Key deploy did not report a result for ${KEY_NAME}"
            return 1
            ;;
    esac
}

key_check_command() {
    local identity=$KEY_IDENTITY identity_set=$KEY_IDENTITY_SET
    local -a args=()
    local arg output rc=0 err_file
    profile_load_from_script "$KEY_SCRIPT"
    if ! profile_validate; then
        die "Invalid profile ${KEY_NAME}: ${PROFILE_ERROR}"
    fi
    if [ "$identity_set" -eq 0 ] && [ "$PROFILE_AUTH" = "key" ]; then
        identity=$PROFILE_IDENTITY
    fi
    if [ "$identity_set" -eq 0 ] && [ "$PROFILE_AUTH" = "password" ] && [ -z "${SSH_AUTH_SOCK:-}" ]; then
        die "Profile ${KEY_NAME} uses password auth and no agent is available; pass --identity PATH to check public-key auth"
    fi
    if [ -n "$identity" ]; then
        local expanded=$identity
        case "$expanded" in
            "~/"*) expanded="${HOME}/${expanded#~/}" ;;
        esac
        if [ ! -r "$expanded" ]; then
            die "Private key file is not readable: ${identity}"
        fi
        args+=(-i "$expanded" -o "IdentitiesOnly=yes")
    fi
    if [ "$PROFILE_AUTH" = "key" ] && [ -n "$PROFILE_CERTIFICATE" ]; then
        args+=(-o "CertificateFile=$PROFILE_CERTIFICATE")
    fi
    args+=(-p "$PROFILE_PORT")
    if [ -n "$PROFILE_PROXY_JUMP" ]; then
        args+=(-J "$PROFILE_PROXY_JUMP")
    fi
    local option
    for option in ${PROFILE_OPTIONS[@]+"${PROFILE_OPTIONS[@]}"}; do
        args+=(-o "$option")
    done
    args+=(-o "ConnectTimeout=${KEY_TIMEOUT}")
    args+=(-o "BatchMode=yes" -o "StrictHostKeyChecking=yes" -o "PreferredAuthentications=publickey")
    args+=("${PROFILE_USER}@${PROFILE_HOST}" "true")

    err_file=$(mktemp "${TMPDIR:-/tmp}/hop-keycheck.XXXXXX") || die "Failed to create temporary file"
    HOP_TEMP_FILES+=("$err_file")
    output=$("$SSH_BIN" ${args[@]+"${args[@]}"} 2> "$err_file") || rc=$?
    if [ "$rc" -ne 0 ]; then
        local detail=""
        detail=$(tail -n 3 "$err_file" | tr '\n' ' ')
        log_error "Public key authentication failed for ${KEY_NAME}: ${detail:-ssh exited ${rc}}"
        return "$rc"
    fi
    log_success "Public key authentication works: ${KEY_NAME} (${PROFILE_USER}@${PROFILE_HOST})"
}

# Normalize a configured identity path to the matching public key path.
key_public_path() {
    local path=$1 expanded=$1
    case "$expanded" in
        "~/"*) expanded="${HOME}/${expanded#~/}" ;;
    esac
    case "$expanded" in
        *.pub) printf '%s' "$expanded" ;;
        *) printf '%s.pub' "$expanded" ;;
    esac
}

key_list_add_profile() {
    local name=$1 identity=$2 pub_path i
    pub_path=$(key_public_path "$identity")
    for i in "${!KEY_LIST_PATHS[@]}"; do
        if [ "${KEY_LIST_PATHS[$i]}" = "$pub_path" ]; then
            KEY_LIST_USERS[$i]="${KEY_LIST_USERS[$i]:+${KEY_LIST_USERS[$i]}, }${name}"
            return 0
        fi
    done
    KEY_LIST_PATHS+=("$pub_path")
    KEY_LIST_USERS+=("$name")
}

key_list_command() {
    local json=0 arg name script_file identity item
    for arg in "$@"; do
        case "$arg" in
            --json) json=1 ;;
            -h | --help) show_key_help; return 0 ;;
            *) die "Unknown option for key list: ${arg} (run 'hop key --help')" ;;
        esac
    done
    if ! command -v ssh-keygen > /dev/null 2>&1; then
        die "ssh-keygen not found; cannot inspect SSH keys"
    fi
    KEY_LIST_PATHS=()
    KEY_LIST_USERS=()

    load_script_names
    for name in ${SCRIPT_NAMES[@]+"${SCRIPT_NAMES[@]}"}; do
        script_file="${SCRIPTS_DIR}/ssh-${name}"
        profile_load_from_script "$script_file"
        if [ "$PROFILE_AUTH" = "key" ] && [ -n "$PROFILE_IDENTITY" ]; then
            key_list_add_profile "$name" "$PROFILE_IDENTITY"
        fi
    done

    local pub
    for pub in "${HOME}"/.ssh/*.pub; do
        [ -f "$pub" ] || continue
        local found=0
        for i in "${!KEY_LIST_PATHS[@]}"; do
            if [ "${KEY_LIST_PATHS[$i]}" = "$pub" ]; then
                found=1
            fi
        done
        if [ "$found" -eq 0 ]; then
            KEY_LIST_PATHS+=("$pub")
            KEY_LIST_USERS+=("")
        fi
    done

    local first=1 fp_line bits fingerprint key_type status
    if [ "$json" -eq 0 ]; then
        visual_section_bar "SSH Keys" "$(visual_term_width)"
        if [ "${#KEY_LIST_PATHS[@]}" -eq 0 ]; then
            printf '  %sNo local SSH keys found in ~/.ssh or saved profiles%s
' "$GRAY" "$NC"
            return 0
        fi
    else
        printf '['
    fi
    for i in "${!KEY_LIST_PATHS[@]}"; do
        pub=${KEY_LIST_PATHS[$i]}
        status="ok"
        bits=""
        fingerprint=""
        key_type=""
        if [ ! -r "$pub" ]; then
            status="missing"
        else
            fp_line=$(ssh-keygen -lf "$pub" 2> /dev/null) || fp_line=""
            if [ -n "$fp_line" ]; then
                bits=$(printf '%s
' "$fp_line" | awk 'NR == 1 { print $1 }')
                fingerprint=$(printf '%s
' "$fp_line" | awk 'NR == 1 { print $2 }')
                key_type=$(printf '%s
' "$fp_line" | awk 'NR == 1 { print $NF }' | tr -d '()')
            else
                status="unreadable"
            fi
        fi
        if [ "$json" -eq 1 ]; then
            [ "$first" -eq 0 ] && printf ','
            first=0
            printf '{"path":"%s","status":"%s","bits":"%s","fingerprint":"%s","type":"%s","profiles":['                 "$(status_json_escape "$pub")" "$status" "$(status_json_escape "$bits")"                 "$(status_json_escape "$fingerprint")" "$(status_json_escape "$key_type")"
            local pfirst=1 user
            if [ -n "${KEY_LIST_USERS[$i]}" ]; then
                local -a users=()
                IFS=',' read -r -a users <<< "${KEY_LIST_USERS[$i]}"
                for user in "${users[@]}"; do
                    user="${user#"${user%%[![:space:]]*}"}"
                    user="${user%"${user##*[![:space:]]}"}"
                    [ -n "$user" ] || continue
                    [ "$pfirst" -eq 0 ] && printf ','
                    pfirst=0
                    printf '"%s"' "$(status_json_escape "$user")"
                done
            fi
            printf ']}'
        else
            printf '  %s%s%s\n' "$BOLD" "$pub" "$NC"
            if [ "$status" = "missing" ]; then
                printf '    %s%s · no public key file%s\n' "$YELLOW" "missing" "$NC"
            elif [ "$status" = "unreadable" ]; then
                printf '    %s%s · cannot read fingerprint%s\n' "$RED" "unreadable" "$NC"
            else
                printf '    %s%s-bit %s · %s%s' "$GRAY" "$bits" "$key_type" "$fingerprint" "$NC"
                if [ -n "${KEY_LIST_USERS[$i]}" ]; then
                    printf ' · %sused by %s%s' "$GRAY" "${KEY_LIST_USERS[$i]}" "$NC"
                fi
                printf '\n'
            fi
        fi
    done
    if [ "$json" -eq 1 ]; then
        printf ']\n'
    fi
}

key_command() {
    local action=${1:-}
    if [ "$action" = "-h" ] || [ "$action" = "--help" ]; then
        show_key_help
        return 0
    fi
    case "$action" in
        list)
            shift
            key_list_command "$@"
            ;;
        deploy)
            shift
            key_parse_options deploy "$@"
            key_deploy_command
            ;;
        check)
            shift
            key_parse_options check "$@"
            key_check_command
            ;;
        "")
            show_key_help
            return 1
            ;;
        *)
            die "Unknown key action: ${action} (use deploy, check, or list; run 'hop key --help')"
            ;;
    esac
}
