#!/bin/bash
# hop - OpenSSH config import and export
# `hop import` reads ~/.ssh/config-style files through a Python parser and
# stores each concrete Host as a hop profile without passwords. `hop export`
# writes saved profiles as OpenSSH client config blocks.

set -euo pipefail

show_import_help() {
    cat << 'EOF'
Usage: hop import [config-file] [--overwrite] [--dry-run]

Import OpenSSH client config hosts as hop profiles. The default file is
~/.ssh/config. Concrete Host aliases become ssh-<name> profiles; Host blocks
with wildcard patterns contribute matching options, and Include files are
expanded in place. IdentityFile selects key authentication; otherwise agent /
default keys are used. Passwords are never imported. Existing hop profiles with
the same name are skipped unless --overwrite is given.

Options:
      --overwrite   Replace existing hop profiles with the imported settings
      --dry-run     Validate and report what would change without writing
  -h, --help        Show this help

Examples:
  hop import
  hop import /path/to/ssh_config --dry-run
  hop import --overwrite
EOF
}

show_export_help() {
    cat << 'EOF'
Usage: hop export [--output FILE] [--force] [name...]

Export saved connection profiles as OpenSSH client config. With no names all
profiles are exported; --output (or -o) writes to a file instead of stdout.
Passwords are never exported; password profiles keep Host/User/Port only.

Options:
  -o, --output FILE  Write the config to FILE ("-" for stdout)
      --force        Overwrite FILE when it already exists
  -h, --help         Show this help

Examples:
  hop export
  hop export web db --output ~/.ssh/hop_config
EOF
}

_sshconfig_import_reset() {
    SSHCONFIG_NAME=""
    SSHCONFIG_USER=""
    SSHCONFIG_HOST=""
    SSHCONFIG_PORT="22"
    SSHCONFIG_AUTH="password"
    SSHCONFIG_IDENTITY=""
    SSHCONFIG_CERTIFICATE=""
    SSHCONFIG_PROXY_JUMP=""
    SSHCONFIG_CONNECT_TIMEOUT=""
    SSHCONFIG_KEEPALIVE=""
    SSHCONFIG_COMPRESSION="off"
    SSHCONFIG_AGENT_FORWARD="off"
    SSHCONFIG_GROUP=""
    SSHCONFIG_TAGS=""
    SSHCONFIG_COMMENT=""
    SSHCONFIG_OPTIONS=()
    SSHCONFIG_FORWARD_LOCAL=()
    SSHCONFIG_FORWARD_REMOTE=()
    SSHCONFIG_FORWARD_DYNAMIC=()
}

# Validate and install the pending SSHCONFIG_* record.
_sshconfig_import_flush() {
    local name=$SSHCONFIG_NAME
    local script_file old_auth="" existed=0

    if [ -z "$name" ]; then
        return 0
    fi

    profile_reset
    PROFILE_NAME=$name
    PROFILE_USER=$SSHCONFIG_USER
    PROFILE_HOST=$SSHCONFIG_HOST
    PROFILE_PORT=$SSHCONFIG_PORT
    PROFILE_AUTH=$SSHCONFIG_AUTH
    PROFILE_IDENTITY=$SSHCONFIG_IDENTITY
    PROFILE_CERTIFICATE=$SSHCONFIG_CERTIFICATE
    PROFILE_PROXY_JUMP=$SSHCONFIG_PROXY_JUMP
    PROFILE_CONNECT_TIMEOUT=$SSHCONFIG_CONNECT_TIMEOUT
    PROFILE_KEEPALIVE=$SSHCONFIG_KEEPALIVE
    PROFILE_COMPRESSION=$SSHCONFIG_COMPRESSION
    PROFILE_AGENT_FORWARD=$SSHCONFIG_AGENT_FORWARD
    PROFILE_GROUP=$SSHCONFIG_GROUP
    PROFILE_TAGS=$SSHCONFIG_TAGS
    PROFILE_COMMENT=$SSHCONFIG_COMMENT
    PROFILE_OPTIONS=(${SSHCONFIG_OPTIONS[@]+"${SSHCONFIG_OPTIONS[@]}"})
    PROFILE_FORWARD_LOCAL=(${SSHCONFIG_FORWARD_LOCAL[@]+"${SSHCONFIG_FORWARD_LOCAL[@]}"})
    PROFILE_FORWARD_REMOTE=(${SSHCONFIG_FORWARD_REMOTE[@]+"${SSHCONFIG_FORWARD_REMOTE[@]}"})
    PROFILE_FORWARD_DYNAMIC=(${SSHCONFIG_FORWARD_DYNAMIC[@]+"${SSHCONFIG_FORWARD_DYNAMIC[@]}"})

    if ! profile_validate; then
        log_warning "Skipped ${name}: ${PROFILE_ERROR}"
        SSHCONFIG_SKIPPED=$((SSHCONFIG_SKIPPED + 1))
        _sshconfig_import_reset
        return 0
    fi

    script_file="${SCRIPTS_DIR}/ssh-${name}"
    if [ -f "$script_file" ]; then
        existed=1
        if [ "$SSHCONFIG_IMPORT_OVERWRITE" -ne 1 ]; then
            log_warning "Skipped ${name}: ssh-${name} already exists (use --overwrite)"
            SSHCONFIG_SKIPPED=$((SSHCONFIG_SKIPPED + 1))
            _sshconfig_import_reset
            return 0
        fi
        old_auth=$(profile_old_auth "$script_file")
    fi

    if [ "$SSHCONFIG_IMPORT_DRY_RUN" -eq 1 ]; then
        log_success "Would import: ${name} (${PROFILE_USER}@${PROFILE_HOST}, $(profile_auth_summary))"
        SSHCONFIG_IMPORTED=$((SSHCONFIG_IMPORTED + 1))
        _sshconfig_import_reset
        return 0
    fi

    if ! install_profile_script ":" 0; then
        log_warning "Skipped ${name}: ${CREATE_ERROR}"
        SSHCONFIG_SKIPPED=$((SSHCONFIG_SKIPPED + 1))
        _sshconfig_import_reset
        return 0
    fi

    log_success "Imported: ${name} (${PROFILE_USER}@${PROFILE_HOST}, $(profile_auth_summary))"
    SSHCONFIG_IMPORTED=$((SSHCONFIG_IMPORTED + 1))
    if [ "$existed" -eq 1 ] && [ "$old_auth" = "password" ] && [ "$PROFILE_AUTH" != "password" ]; then
        profile_remove_stored_credential "$name"
    fi
    _sshconfig_import_reset
}

import_ssh_config() {
    local config_file="" overwrite=0 dry_run=0 arg positional=()
    while [ $# -gt 0 ]; do
        arg=$1
        case "$arg" in
            -h | --help)
                show_import_help
                return 0
                ;;
            --overwrite) overwrite=1 ;;
            --dry-run) dry_run=1 ;;
            -*)
                die "Unknown option for import: ${arg} (run 'hop import --help')"
                ;;
            *)
                positional+=("$arg")
                ;;
        esac
        shift
    done
    if [ "${#positional[@]}" -gt 1 ]; then
        die "Usage: hop import [config-file] [--overwrite] [--dry-run]"
    fi
    if [ "${#positional[@]}" -eq 1 ]; then
        config_file=${positional[0]}
    else
        config_file="${SSH_DIR}/config"
    fi
    if [ ! -f "$config_file" ]; then
        die "Config file not found: ${config_file}"
    fi
    if [ ! -r "$config_file" ]; then
        die "Config file is not readable: ${config_file}"
    fi
    if ! command -v python3 > /dev/null 2>&1; then
        die "python3 is required for hop import but was not found"
    fi

    local tmp='' line kind
    local f1 f2 f3 f4 f5 f6 f7 f8 f9 f10 f11 f12 f13 f14 f15
    if ! tmp=$(mktemp "${TMPDIR:-/tmp}/hop-import.XXXXXX"); then
        die "Failed to create a temp file for import"
    fi
    HOP_TEMP_FILES+=("$tmp")

    if ! python3 "$HOP_LIB_DIR/core/ssh_config.py" parse "$config_file" > "$tmp"; then
        die "Failed to parse config file: ${config_file}"
    fi

    SSHCONFIG_IMPORT_OVERWRITE=$overwrite
    SSHCONFIG_IMPORT_DRY_RUN=$dry_run
    SSHCONFIG_IMPORTED=0
    SSHCONFIG_SKIPPED=0
    _sshconfig_import_reset

    while IFS= read -r line || [ -n "$line" ]; do
        if [ -z "$line" ]; then
            continue
        fi
        IFS=$'\x1f' read -r kind f1 f2 f3 f4 f5 f6 f7 f8 f9 f10 f11 f12 f13 f14 f15 <<< "$line"
        case "$kind" in
            WARN)
                log_warning "Import: ${f1}"
                ;;
            PROFILE)
                _sshconfig_import_flush
                SSHCONFIG_NAME=$f1
                SSHCONFIG_USER=$f2
                SSHCONFIG_HOST=$f3
                SSHCONFIG_PORT=$f4
                SSHCONFIG_AUTH=$f5
                SSHCONFIG_IDENTITY=$f6
                SSHCONFIG_CERTIFICATE=$f7
                SSHCONFIG_PROXY_JUMP=$f8
                SSHCONFIG_CONNECT_TIMEOUT=$f9
                SSHCONFIG_KEEPALIVE=$f10
                SSHCONFIG_COMPRESSION=$f11
                SSHCONFIG_AGENT_FORWARD=$f12
                SSHCONFIG_GROUP=$f13
                SSHCONFIG_TAGS=$f14
                SSHCONFIG_COMMENT=$f15
                ;;
            FORWARD_LOCAL)
                SSHCONFIG_FORWARD_LOCAL+=("$f2")
                ;;
            FORWARD_REMOTE)
                SSHCONFIG_FORWARD_REMOTE+=("$f2")
                ;;
            FORWARD_DYNAMIC)
                SSHCONFIG_FORWARD_DYNAMIC+=("$f2")
                ;;
            OPTION)
                SSHCONFIG_OPTIONS+=("$f2")
                ;;
            *)
                die "Unexpected import record from parser: ${kind}"
                ;;
        esac
    done < "$tmp"
    _sshconfig_import_flush

    echo ""
    if [ "$dry_run" -eq 1 ]; then
        log_info "Import dry run: ${SSHCONFIG_IMPORTED} profile(s) would be imported, ${SSHCONFIG_SKIPPED} skipped"
    else
        log_info "Imported ${SSHCONFIG_IMPORTED} profile(s), ${SSHCONFIG_SKIPPED} skipped"
    fi
    if [ "$SSHCONFIG_IMPORTED" -eq 0 ] && [ "$SSHCONFIG_SKIPPED" -eq 0 ]; then
        log_warning "No concrete Host entries found in ${config_file}"
        return 1
    fi
    return 0
}

# Emit OpenSSH config blocks for the given script names.
_sshconfig_emit_profiles() {
    local name script_file option key value item first=1
    local local_forward remote_forward dynamic_forward
    for name in "$@"; do
        script_file="${SCRIPTS_DIR}/ssh-${name}"
        profile_load_from_script "$script_file"
        if ! profile_validate; then
            die "Cannot export ssh-${name}: ${PROFILE_ERROR}"
        fi
        if [ "$first" -eq 0 ]; then
            printf '\n'
        fi
        first=0
        printf 'Host %s\n' "$name"
        printf '    HostName %s\n' "$PROFILE_HOST"
        printf '    User %s\n' "$PROFILE_USER"
        printf '    Port %s\n' "$PROFILE_PORT"
        if [ -n "$PROFILE_IDENTITY" ]; then
            printf '    IdentityFile %s\n' "$PROFILE_IDENTITY"
        fi
        if [ -n "$PROFILE_CERTIFICATE" ]; then
            printf '    CertificateFile %s\n' "$PROFILE_CERTIFICATE"
        fi
        if [ -n "$PROFILE_PROXY_JUMP" ]; then
            printf '    ProxyJump %s\n' "$PROFILE_PROXY_JUMP"
        fi
        if [ -n "$PROFILE_CONNECT_TIMEOUT" ]; then
            printf '    ConnectTimeout %s\n' "$PROFILE_CONNECT_TIMEOUT"
        fi
        if [ -n "$PROFILE_KEEPALIVE" ]; then
            printf '    ServerAliveInterval %s\n' "$PROFILE_KEEPALIVE"
        fi
        if [ "$PROFILE_COMPRESSION" = "on" ]; then
            printf '    Compression yes\n'
        fi
        if [ "$PROFILE_AGENT_FORWARD" = "on" ]; then
            printf '    ForwardAgent yes\n'
        fi
        for item in ${PROFILE_FORWARD_LOCAL[@]+"${PROFILE_FORWARD_LOCAL[@]}"}; do
            printf '    LocalForward %s\n' "$item"
        done
        for item in ${PROFILE_FORWARD_REMOTE[@]+"${PROFILE_FORWARD_REMOTE[@]}"}; do
            printf '    RemoteForward %s\n' "$item"
        done
        for item in ${PROFILE_FORWARD_DYNAMIC[@]+"${PROFILE_FORWARD_DYNAMIC[@]}"}; do
            printf '    DynamicForward %s\n' "$item"
        done
        for option in ${PROFILE_OPTIONS[@]+"${PROFILE_OPTIONS[@]}"}; do
            key=${option%%=*}
            value=${option#*=}
            printf '    %s %s\n' "$key" "$value"
        done
        if [ -n "$PROFILE_GROUP" ]; then
            printf '    # hop-group: %s\n' "$PROFILE_GROUP"
        fi
        if [ -n "$PROFILE_TAGS" ]; then
            printf '    # hop-tags: %s\n' "$PROFILE_TAGS"
        fi
        if [ -n "$PROFILE_COMMENT" ]; then
            printf '    # hop-comment: %s\n' "$PROFILE_COMMENT"
        fi
    done
}

export_ssh_config() {
    local output="-" force=0 arg positional=()
    local -a names=()
    while [ $# -gt 0 ]; do
        arg=$1
        case "$arg" in
            -h | --help)
                show_export_help
                return 0
                ;;
            -o | --output)
                [ $# -ge 2 ] || die "--output requires a file path (run 'hop export --help')"
                output=$2
                shift
                ;;
            --output=*) output=${arg#--output=} ;;
            --force) force=1 ;;
            -*)
                die "Unknown option for export: ${arg} (run 'hop export --help')"
                ;;
            *)
                positional+=("$arg")
                ;;
        esac
        shift
    done
    if [ "$output" != "-" ] && [ -e "$output" ] && [ "$force" -ne 1 ]; then
        die "Output file already exists: ${output} (use --force to overwrite)"
    fi
    if [ "$output" != "-" ]; then
        local output_dir
        output_dir=$(dirname -- "$output")
        if [ ! -d "$output_dir" ]; then
            die "Output directory not found: ${output_dir}"
        fi
    fi

    if [ "${#positional[@]}" -gt 0 ]; then
        local input
        for input in "${positional[@]}"; do
            resolve_script "$input"
            names+=("$RESOLVED_NAME")
        done
    else
        load_script_names
        if [ "${#SCRIPT_NAMES[@]}" -eq 0 ]; then
            die "No connection profiles found to export (directory: ${SCRIPTS_DIR})"
        fi
        names=(${SCRIPT_NAMES[@]+"${SCRIPT_NAMES[@]}"})
    fi

    local tmp='' output_dir
    if [ "$output" = "-" ]; then
        if ! tmp=$(mktemp "${TMPDIR:-/tmp}/hop-export.XXXXXX"); then
            die "Failed to create a temp file for export"
        fi
    else
        output_dir=$(dirname -- "$output")
        if ! tmp=$(mktemp "${output_dir}/.hop-export.XXXXXX"); then
            die "Failed to create a temp file in ${output_dir}"
        fi
    fi
    HOP_TEMP_FILES+=("$tmp")

    _sshconfig_emit_profiles "${names[@]}" > "$tmp"
    if ! chmod 600 "$tmp"; then
        die "Failed to set permissions on export temp file: ${tmp}"
    fi
    if [ "$output" = "-" ]; then
        cat "$tmp"
        return 0
    fi
    if ! mv -f -- "$tmp" "$output"; then
        die "Failed to write export file: ${output}"
    fi
    log_success "Exported ${#names[@]} profile(s) to ${output}"
    return 0
}
