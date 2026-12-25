#!/bin/bash
# hop - Host Key Trust Center
# Shows, scans, trusts, and forgets OpenSSH known_hosts entries for saved
# profiles. Trusting always shows SHA256 fingerprints first and never replaces
# an existing different key without an explicit forget.

set -euo pipefail

HOP_KNOWN_HOSTS_FILE="${HOP_KNOWN_HOSTS_FILE:-${HOME}/.ssh/known_hosts}"
TRUST_KEYSCAN_BIN="${HOP_SSH_KEYSCAN_BIN:-ssh-keyscan}"

show_trust_help() {
    cat << 'HELP'
Usage: hop trust <list|show|scan|trust|forget> <index|name> [options]

Manage host keys for saved profiles in ~/.ssh/known_hosts (override with
HOP_KNOWN_HOSTS_FILE). Fingerprints are always shown as SHA256 before a key is
trusted. Existing keys that differ from the scanned host are never replaced
automatically; run 'hop trust forget' first after verifying the change.

Commands:
  list [--json]       Show trust status for every saved profile
  show <index|name>   Show known_hosts entries and fingerprints for one profile
  scan <index|name>   Fetch live host keys and compare fingerprints (read-only)
  trust <index|name>  Fetch host keys, show fingerprints, and add them to known_hosts
  forget <index|name> Remove known_hosts entries for one profile

Options:
      --timeout N     ssh-keyscan timeout in seconds (default: 10, 1-60)
  -y, --yes           Skip the confirmation prompt for trust/forget
  -h, --help          Show this help

Examples:
  hop trust list
  hop trust show web
  hop trust scan web
  hop trust trust web
  hop trust forget web --yes
HELP
}

trust_lookup_for() {
    local host=$1 port=$2
    if [ "$port" = "22" ]; then
        printf '%s' "$host"
    else
        printf '[%s]:%s' "$host" "$port"
    fi
}

# Load one saved profile into profile globals and fill TRUST_* fields.
trust_load_profile() {
    local target=$1
    resolve_script "$target"
    TRUST_NAME=$RESOLVED_NAME
    TRUST_SCRIPT="${SCRIPTS_DIR}/ssh-${TRUST_NAME}"
    if [ ! -f "$TRUST_SCRIPT" ]; then
        die "Script not found: ssh-${TRUST_NAME}"
    fi
    profile_load_from_script "$TRUST_SCRIPT"
    if ! profile_validate; then
        die "Invalid profile ssh-${TRUST_NAME}: ${PROFILE_ERROR}"
    fi
    TRUST_USER=$PROFILE_USER
    TRUST_HOST=$PROFILE_HOST
    TRUST_PORT=$PROFILE_PORT
    TRUST_LOOKUP=$(trust_lookup_for "$TRUST_HOST" "$TRUST_PORT")
}

trust_require_tools() {
    if ! command -v ssh-keygen > /dev/null 2>&1; then
        die "ssh-keygen not found; cannot manage known_hosts entries"
    fi
    if [ ! -r "$HOP_KNOWN_HOSTS_FILE" ] && [ -e "$HOP_KNOWN_HOSTS_FILE" ]; then
        die "known_hosts is not readable: ${HOP_KNOWN_HOSTS_FILE}"
    fi
}

# Fingerprints for entries matching lookup. Sets TRUST_FINGERPRINTS to lines
# "SHA256:... (TYPE)"; returns 0 when at least one entry exists.
trust_known_fingerprints() {
    local lookup=$1 matches="" fp_line
    TRUST_FINGERPRINTS=()
    if [ ! -r "$HOP_KNOWN_HOSTS_FILE" ]; then
        return 1
    fi
    matches=$(ssh-keygen -F "$lookup" -f "$HOP_KNOWN_HOSTS_FILE" 2> /dev/null) || return 1
    while IFS= read -r fp_line || [ -n "$fp_line" ]; do
        [ -n "$fp_line" ] || continue
        fp_line=$(printf '%s\n' "$fp_line" | ssh-keygen -lf - 2> /dev/null | awk 'NF >= 2 { print $2 " (" $NF ")" }') || true
        [ -n "$fp_line" ] && TRUST_FINGERPRINTS+=("$fp_line")
    done < <(printf '%s\n' "$matches" | grep -v '^#' | grep -v '^[[:space:]]*$' || true)
    [ "${#TRUST_FINGERPRINTS[@]}" -gt 0 ]
}

# Parse ssh-keyscan output into TRUST_SCAN_FINGERPRINTS and TRUST_SCAN_KEYS.
# Returns 1 with TRUST_ERROR set when no host keys were returned.
trust_scan_host() {
    local timeout=$1 tmp rc=0 line key_rest known
    TRUST_SCAN_FINGERPRINTS=()
    TRUST_SCAN_KEYS=()
    TRUST_ERROR=""
    tmp=$(mktemp "${TMPDIR:-/tmp}/hop-keyscan.XXXXXX") || die "Failed to create temp file for ssh-keyscan"
    HOP_TEMP_FILES+=("$tmp")
    if [ ! -x "$TRUST_KEYSCAN_BIN" ] && ! command -v "$TRUST_KEYSCAN_BIN" > /dev/null 2>&1; then
        TRUST_ERROR="ssh-keyscan not found: ${TRUST_KEYSCAN_BIN}"
        rm -f -- "$tmp"
        return 1
    fi
    "$TRUST_KEYSCAN_BIN" -T "$timeout" -p "$TRUST_PORT" "$TRUST_HOST" > "$tmp" 2> /dev/null || rc=$?
    known=$(trust_lookup_for "$TRUST_HOST" "$TRUST_PORT")
    while IFS= read -r line || [ -n "$line" ]; do
        line=${line%$'\r'}
        case "$line" in
            '' | '#'*) continue ;;
        esac
        # Keep only valid host-key lines with at least key type and key data.
        if [[ "$line" != *" "*" "* ]]; then
            continue
        fi
        key_rest=${line#* }
        case "$key_rest" in
            ssh-* | ecdsa-* | sk-*) ;;
            *) continue ;;
        esac
        TRUST_SCAN_KEYS+=("${known} ${key_rest}")
    done < "$tmp"
    if [ "${#TRUST_SCAN_KEYS[@]}" -eq 0 ]; then
        TRUST_ERROR="No host keys returned by ssh-keyscan for ${TRUST_HOST}:${TRUST_PORT} (ssh-keyscan exit ${rc})"
        rm -f -- "$tmp"
        return 1
    fi
    while IFS= read -r line || [ -n "$line" ]; do
        [ -n "$line" ] || continue
        TRUST_SCAN_FINGERPRINTS+=("$line")
    done < <(printf '%s\n' ${TRUST_SCAN_KEYS[@]+"${TRUST_SCAN_KEYS[@]}"} | ssh-keygen -lf - 2> /dev/null | awk 'NF >= 2 { print $2 " (" $NF ")" }')
    rm -f -- "$tmp"
    if [ "${#TRUST_SCAN_FINGERPRINTS[@]}" -eq 0 ]; then
        TRUST_ERROR="ssh-keygen could not fingerprint host keys for ${TRUST_HOST}:${TRUST_PORT}"
        return 1
    fi
    return 0
}

trust_print_fingerprints() {
    local label=$1 item
    shift
    printf '%s:\n' "$label"
    for item in "$@"; do
        printf '  %s\n' "$item"
    done
}

trust_list_command() {
    local json=0 arg
    for arg in "$@"; do
        case "$arg" in
            --json) json=1 ;;
            -h | --help) show_trust_help; return 0 ;;
            *) die "Unknown option for trust list: ${arg} (run 'hop trust --help')" ;;
        esac
    done
    trust_require_tools
    load_script_names
    local name i first=1 status status_json item fp_json
    if [ "$json" -eq 0 ]; then
        visual_section_bar "Host Keys" "$(visual_term_width)"
    else
        printf '['
    fi
    for name in ${SCRIPT_NAMES[@]+"${SCRIPT_NAMES[@]}"}; do
        profile_load_from_script "${SCRIPTS_DIR}/ssh-${name}"
        if [ -z "$PROFILE_HOST" ] || ! is_valid_port "$PROFILE_PORT"; then
            continue
        fi
        TRUST_NAME=$name
        TRUST_HOST=$PROFILE_HOST
        TRUST_PORT=$((10#$PROFILE_PORT))
        TRUST_LOOKUP=$(trust_lookup_for "$TRUST_HOST" "$TRUST_PORT")
        status="missing"
        TRUST_FINGERPRINTS=()
        if trust_known_fingerprints "$TRUST_LOOKUP"; then
            status="trusted"
        fi
        if [ "$json" -eq 1 ]; then
            [ "$first" -eq 0 ] && printf ','
            first=0
            fp_json=""
            for item in ${TRUST_FINGERPRINTS[@]+"${TRUST_FINGERPRINTS[@]}"}; do
                fp_json="${fp_json:+${fp_json},}\"$(status_json_escape "$item")\""
            done
            printf '{"name":"%s","host":"%s","port":%s,"lookup":"%s","status":"%s","fingerprints":[%s]}' \
                "$(status_json_escape "$name")" "$(status_json_escape "$TRUST_HOST")" \
                "$TRUST_PORT" "$(status_json_escape "$TRUST_LOOKUP")" "$status" "$fp_json"
        else
            if [ "$status" = "trusted" ]; then
                printf '  %s%-16s%s %-28s %s%s%s\n' "$BOLD" "$(visual_fit_text "$name" 16)" "$NC" \
                    "$(visual_fit_text "${TRUST_HOST}:${TRUST_PORT}" 28)" "$GREEN" "trusted" "$NC"
                for item in ${TRUST_FINGERPRINTS[@]+"${TRUST_FINGERPRINTS[@]}"}; do
                    printf '    %s  %s%s\n' " " "$item" ""
                done
            else
                printf '  %s%-16s%s %-28s %s%s%s\n' "$BOLD" "$(visual_fit_text "$name" 16)" "$NC" \
                    "$(visual_fit_text "${TRUST_HOST}:${TRUST_PORT}" 28)" "$YELLOW" "not trusted" "$NC"
            fi
        fi
    done
    if [ "$json" -eq 1 ]; then
        printf ']\n'
    fi
}

trust_show_command() {
    local target=$1
    trust_require_tools
    trust_load_profile "$target"
    local status="not trusted"
    if trust_known_fingerprints "$TRUST_LOOKUP"; then
        status="trusted"
    fi
    printf 'Server      %s\n' "$TRUST_NAME"
    printf 'Target      %s@%s:%s\n' "$TRUST_USER" "$TRUST_HOST" "$TRUST_PORT"
    printf 'Host key    %s\n' "$TRUST_LOOKUP"
    printf 'Known hosts %s\n' "$HOP_KNOWN_HOSTS_FILE"
    printf 'Status      %s\n' "$status"
    if [ "${#TRUST_FINGERPRINTS[@]}" -gt 0 ]; then
        trust_print_fingerprints "Fingerprints" ${TRUST_FINGERPRINTS[@]+"${TRUST_FINGERPRINTS[@]}"}
    fi
}

trust_scan_command() {
    local target=$1 timeout=$2
    trust_require_tools
    trust_load_profile "$target"
    if ! trust_scan_host "$timeout"; then
        die "$TRUST_ERROR"
    fi
    printf 'Target      %s@%s:%s\n' "$TRUST_USER" "$TRUST_HOST" "$TRUST_PORT"
    printf 'Host key    %s\n' "$TRUST_LOOKUP"
    if trust_known_fingerprints "$TRUST_LOOKUP"; then
        printf 'Status      trusted\n'
        trust_print_fingerprints "Known fingerprints" ${TRUST_FINGERPRINTS[@]+"${TRUST_FINGERPRINTS[@]}"}
        printf 'Match       '
        local found=0 item known
        for item in ${TRUST_SCAN_FINGERPRINTS[@]+"${TRUST_SCAN_FINGERPRINTS[@]}"}; do
            for known in ${TRUST_FINGERPRINTS[@]+"${TRUST_FINGERPRINTS[@]}"}; do
                if [ "$item" = "$known" ]; then
                    found=1
                fi
            done
        done
        if [ "$found" -eq 1 ]; then
            printf 'at least one scanned key matches known_hosts\n'
        else
            printf 'different from known_hosts (verify before replacing)\n'
        fi
        trust_print_fingerprints "Scanned fingerprints" ${TRUST_SCAN_FINGERPRINTS[@]+"${TRUST_SCAN_FINGERPRINTS[@]}"}
    else
        printf 'Status      not trusted\n'
        trust_print_fingerprints "Scanned fingerprints" ${TRUST_SCAN_FINGERPRINTS[@]+"${TRUST_SCAN_FINGERPRINTS[@]}"}
    fi
}

trust_trust_command() {
    local target=$1 timeout=$2 yes=$3 confirm=""
    trust_require_tools
    trust_load_profile "$target"
    if ! trust_scan_host "$timeout"; then
        die "$TRUST_ERROR"
    fi
    printf 'Target      %s@%s:%s\n' "$TRUST_USER" "$TRUST_HOST" "$TRUST_PORT"
    printf 'Host key    %s\n' "$TRUST_LOOKUP"
    trust_print_fingerprints "Scanned fingerprints" ${TRUST_SCAN_FINGERPRINTS[@]+"${TRUST_SCAN_FINGERPRINTS[@]}"}

    local existing=0 matched=0 known item
    if trust_known_fingerprints "$TRUST_LOOKUP"; then
        existing=1
        for item in ${TRUST_SCAN_FINGERPRINTS[@]+"${TRUST_SCAN_FINGERPRINTS[@]}"}; do
            for known in ${TRUST_FINGERPRINTS[@]+"${TRUST_FINGERPRINTS[@]}"}; do
                if [ "$item" = "$known" ]; then
                    matched=1
                fi
            done
        done
        if [ "$matched" -eq 1 ]; then
            log_info "Host key for ${TRUST_LOOKUP} is already trusted"
            return 0
        fi
        die "known_hosts already has different key(s) for ${TRUST_LOOKUP}; verify the fingerprint, then run 'hop trust forget ${TRUST_NAME} --yes' before trusting again"
    fi
    if [ "$yes" -ne 1 ]; then
        if [ ! -t 0 ]; then
            die "Confirmation required: verify the fingerprint and pass --yes to trust in a non-interactive run"
        fi
        printf 'Trust these host keys for %s? Type yes to confirm: ' "$TRUST_LOOKUP"
        IFS= read -r confirm || confirm=""
        if [ "$confirm" != "yes" ]; then
            die "Host key was not trusted"
        fi
    fi

    local ssh_dir known_dir key line
    ssh_dir=$(dirname -- "$HOP_KNOWN_HOSTS_FILE")
    known_dir=$ssh_dir
    if [ ! -d "$known_dir" ] && ! mkdir -p -- "$known_dir"; then
        die "Failed to create directory: ${known_dir}"
    fi
    if [ "$ssh_dir" = "${HOME}/.ssh" ]; then
        chmod 700 "$ssh_dir" 2> /dev/null || true
    fi
    if [ ! -e "$HOP_KNOWN_HOSTS_FILE" ]; then
        : > "$HOP_KNOWN_HOSTS_FILE" || die "Failed to create known_hosts: ${HOP_KNOWN_HOSTS_FILE}"
        chmod 600 "$HOP_KNOWN_HOSTS_FILE" || die "Failed to set permissions on known_hosts: ${HOP_KNOWN_HOSTS_FILE}"
    fi
    if [ ! -w "$HOP_KNOWN_HOSTS_FILE" ]; then
        die "known_hosts is not writable: ${HOP_KNOWN_HOSTS_FILE}"
    fi
    for key in ${TRUST_SCAN_KEYS[@]+"${TRUST_SCAN_KEYS[@]}"}; do
        printf '%s\n' "$key" >> "$HOP_KNOWN_HOSTS_FILE" || die "Failed to append to known_hosts: ${HOP_KNOWN_HOSTS_FILE}"
    done
    log_success "Trusted ${TRUST_LOOKUP} (${#TRUST_SCAN_KEYS[@]} key(s) added to ${HOP_KNOWN_HOSTS_FILE})"
}

trust_forget_command() {
    local target=$1 yes=$2 confirm="" rc=0
    trust_require_tools
    trust_load_profile "$target"
    if ! trust_known_fingerprints "$TRUST_LOOKUP"; then
        log_info "${TRUST_LOOKUP} is not present in ${HOP_KNOWN_HOSTS_FILE}"
        return 0
    fi
    trust_print_fingerprints "Known fingerprints" ${TRUST_FINGERPRINTS[@]+"${TRUST_FINGERPRINTS[@]}"}
    if [ "$yes" -ne 1 ]; then
        if [ ! -t 0 ]; then
            die "Confirmation required: pass --yes to forget host keys in a non-interactive run"
        fi
        printf 'Remove known host keys for %s? Type yes to confirm: ' "$TRUST_LOOKUP"
        IFS= read -r confirm || confirm=""
        if [ "$confirm" != "yes" ]; then
            die "Host key was not removed"
        fi
    fi
    ssh-keygen -R "$TRUST_LOOKUP" -f "$HOP_KNOWN_HOSTS_FILE" > /dev/null || rc=$?
    if [ "$rc" -ne 0 ]; then
        die "ssh-keygen -R failed for ${TRUST_LOOKUP} (exit ${rc})"
    fi
    log_success "Removed ${TRUST_LOOKUP} from ${HOP_KNOWN_HOSTS_FILE}"
}

trust_command() {
    local action=${1:-}
    if [ "$action" = "-h" ] || [ "$action" = "--help" ]; then
        show_trust_help
        return 0
    fi
    case "$action" in
        list)
            shift
            trust_list_command "$@"
            ;;
        show | scan | trust | forget)
            local mode=$action target="" timeout=10 yes=0 arg
            shift
            while [ $# -gt 0 ]; do
                arg=$1
                case "$arg" in
                    -h | --help) show_trust_help; return 0 ;;
                    --timeout)
                        [ $# -ge 2 ] || die "--timeout requires a value"
                        timeout=$2
                        shift
                        ;;
                    --timeout=*) timeout=${arg#--timeout=} ;;
                    -y | --yes) yes=1 ;;
                    -*)
                        die "Unknown option for trust ${mode}: ${arg} (run 'hop trust --help')"
                        ;;
                    *)
                        if [ -n "$target" ]; then
                            die "Usage: hop trust ${mode} <index|name> [options]"
                        fi
                        target=$arg
                        ;;
                esac
                shift
            done
            if [ -z "$target" ]; then
                die "Usage: hop trust ${mode} <index|name> [options] (run 'hop trust --help')"
            fi
            if [[ ! "$timeout" =~ ^[0-9]+$ ]] || [ "${#timeout}" -gt 2 ] ||
                [ "$((10#$timeout))" -lt 1 ] || [ "$((10#$timeout))" -gt 60 ]; then
                die "Invalid timeout: ${timeout} (expected 1-60 seconds)"
            fi
            timeout=$((10#$timeout))
            case "$mode" in
                show) trust_show_command "$target" ;;
                scan) trust_scan_command "$target" "$timeout" ;;
                trust) trust_trust_command "$target" "$timeout" "$yes" ;;
                forget) trust_forget_command "$target" "$yes" ;;
            esac
            ;;
        "")
            show_trust_help
            return 1
            ;;
        *)
            die "Unknown trust action: ${action} (use list, show, scan, trust, or forget; run 'hop trust --help')"
            ;;
    esac
}
