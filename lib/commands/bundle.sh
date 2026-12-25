#!/bin/bash
# hop - encrypted profile bundle export/import
# Packs validated structured profiles into an AES-256-CBC (PBKDF2) encrypted
# archive and restores them on another machine. Keyring passwords are never
# included in bundles.

set -euo pipefail

show_bundle_help() {
    cat << 'EOF'
Usage: hop bundle export <file> (--all | <name...>) [--force]
       hop bundle import <file> [--force]

Export and import structured connection profiles as one AES-256-CBC archive
encrypted with PBKDF2 (openssl enc -pbkdf2, 200000 iterations). The bundle
contains profile scripts and their metadata only: local private key files and
system keyring passwords are never included. After importing on another
machine, password profiles still need their credential stored with
'hop edit <name>'. Legacy scripts and custom non-profile scripts are refused.

The encryption password is read from HOP_BUNDLE_PASSWORD when set; otherwise
it is prompted without echo on a terminal and must be at least 8 characters.
It is never passed in argv or written to disk.

Import validates every entry before writing anything. Existing profiles are
not overwritten unless --force is given; import is all-or-nothing.

Options:
      --all    Export every structured profile (export only)
      --force  Overwrite an existing bundle file or existing profiles
  -h, --help   Show this help

Examples:
  HOP_BUNDLE_PASSWORD='correct horse battery staple' \
    hop bundle export ~/Desktop/web-profiles.hop --all
  hop bundle import ~/Desktop/web-profiles.hop
  hop bundle import ~/Desktop/web-profiles.hop --force
EOF
}

BUNDLE_PASSWORD=""
BUNDLE_WORK=""

bundle_require_openssl() {
    if ! command -v openssl > /dev/null 2>&1; then
        die "openssl not found: required for encrypted profile bundles"
    fi
}

bundle_read_password() {
    local mode=$1 prompt=$2 confirm="" password=""
    BUNDLE_PASSWORD=""
    if [ -n "${HOP_BUNDLE_PASSWORD:-}" ]; then
        password=$HOP_BUNDLE_PASSWORD
    else
        if [ ! -t 0 ]; then
            die "Set HOP_BUNDLE_PASSWORD or run in a terminal to enter the bundle password"
        fi
        printf '%s' "$prompt"
        if ! IFS= read -r -s password; then
            printf '\n'
            die "Failed to read bundle password"
        fi
        printf '\n'
        if [ "$mode" = "export" ]; then
            printf 'Confirm bundle password: '
            if ! IFS= read -r -s confirm; then
                printf '\n'
                die "Failed to read bundle password confirmation"
            fi
            printf '\n'
            if [ "$password" != "$confirm" ]; then
                die "Bundle passwords do not match"
            fi
            confirm=""
        fi
    fi
    if [ "${#password}" -lt 8 ]; then
        password=""
        die "Bundle password must be at least 8 characters"
    fi
    BUNDLE_PASSWORD=$password
    password=""
}

bundle_validate_structured() {
    local file=$1 name=$2
    if [ ! -f "$file" ] || [ -L "$file" ]; then
        die "Not a regular profile script: ${file}"
    fi
    if ! grep -q '^# hop-profile: 1$' "$file"; then
        die "Profile ${name} is a legacy or custom script; convert it with 'hop edit ${name}' before bundling"
    fi
    profile_load_from_script "$file"
    if ! profile_validate; then
        die "Profile ${name} is invalid: ${PROFILE_ERROR}"
    fi
}

bundle_export_command() {
    local output="" all=0 force=0 arg
    local -a requested=()
    while [ $# -gt 0 ]; do
        arg=$1
        case "$arg" in
            -h | --help)
                show_bundle_help
                return 0
                ;;
            --all) all=1 ;;
            --force) force=1 ;;
            -*)
                die "Unknown option for bundle export: ${arg} (run 'hop bundle --help')"
                ;;
            *)
                if [ -z "$output" ]; then
                    output=$arg
                else
                    requested+=("$arg")
                fi
                ;;
        esac
        shift
    done
    if [ -z "$output" ]; then
        die "Usage: hop bundle export <file> (--all | <name...>) [--force]"
    fi
    if [ "$output" = "-" ]; then
        die "Bundle output must be a file path, not stdout"
    fi
    if [ "$all" -eq 1 ] && [ "${#requested[@]}" -gt 0 ]; then
        die "Use either --all or explicit profile names, not both"
    fi
    if [ "$all" -eq 0 ] && [ "${#requested[@]}" -eq 0 ]; then
        die "Choose --all or list profile names to export"
    fi
    bundle_require_openssl

    local -a names=()
    local i input name existing
    if [ "$all" -eq 1 ]; then
        load_script_names
        if [ "${#SCRIPT_NAMES[@]}" -eq 0 ]; then
            die "No saved profiles to export"
        fi
        names=(${SCRIPT_NAMES[@]+"${SCRIPT_NAMES[@]}"})
    else
        for input in "${requested[@]}"; do
            resolve_script "$input"
            name=$RESOLVED_NAME
            existing=0
            for i in ${names[@]+"${names[@]}"}; do
                if [ "$i" = "$name" ]; then existing=1; fi
            done
            if [ "$existing" -eq 1 ]; then
                die "Duplicate profile in bundle export: ${name}"
            fi
            names+=("$name")
        done
    fi

    local -a archive_names=()
    for name in "${names[@]}"; do
        bundle_validate_structured "${SCRIPTS_DIR}/ssh-${name}" "$name"
        archive_names+=("ssh-${name}")
    done

    if [ -e "$output" ] && [ "$force" -ne 1 ]; then
        die "Output file already exists: ${output} (use --force to overwrite)"
    fi
    local out_dir
    out_dir=$(dirname -- "$output")
    if [ ! -d "$out_dir" ]; then
        die "Output directory not found: ${out_dir}"
    fi
    bundle_read_password export "Bundle password (min 8 chars): "

    local tmp rc=0
    tmp=$(mktemp "${out_dir}/.hop-bundle.XXXXXX") || die "Failed to create temporary bundle file in ${out_dir}"
    HOP_TEMP_FILES+=("$tmp")
    (
        umask 077
        tar -cf - -C "$SCRIPTS_DIR" "${archive_names[@]}" |
            HOP_BUNDLE_PASSWORD="$BUNDLE_PASSWORD" openssl enc -aes-256-cbc -pbkdf2 -iter 200000 -salt \
                -pass env:HOP_BUNDLE_PASSWORD -out "$tmp"
    ) || rc=$?
    BUNDLE_PASSWORD=""
    if [ "$rc" -ne 0 ]; then
        rm -f -- "$tmp"
        die "Failed to create encrypted bundle: ${output}"
    fi
    if ! chmod 600 "$tmp"; then
        rm -f -- "$tmp"
        die "Failed to set bundle permissions: ${tmp}"
    fi
    if ! mv -f -- "$tmp" "$output"; then
        rm -f -- "$tmp"
        die "Failed to install bundle: ${output}"
    fi
    log_success "Exported ${#archive_names[@]} profile(s) to encrypted bundle: ${output}"
    log_info "Keyring passwords and private key files are not included in the bundle"
}

bundle_import_command() {
    local input="" force=0 arg
    while [ $# -gt 0 ]; do
        arg=$1
        case "$arg" in
            -h | --help)
                show_bundle_help
                return 0
                ;;
            --force) force=1 ;;
            -*)
                die "Unknown option for bundle import: ${arg} (run 'hop bundle --help')"
                ;;
            *)
                if [ -n "$input" ]; then
                    die "Usage: hop bundle import <file> [--force]"
                fi
                input=$arg
                ;;
        esac
        shift
    done
    if [ -z "$input" ]; then
        die "Usage: hop bundle import <file> [--force]"
    fi
    if [ ! -f "$input" ] || [ ! -r "$input" ]; then
        die "Bundle file not found or not readable: ${input}"
    fi
    bundle_require_openssl
    bundle_read_password import "Bundle password: "

    local work
    work=$(mktemp -d "${TMPDIR:-/tmp}/hop-bundle.XXXXXX") || die "Failed to create bundle work directory"
    BUNDLE_WORK=$work
    HOP_TEMP_DIRS+=("$work")

    local listing rc=0
    listing=$(HOP_BUNDLE_PASSWORD="$BUNDLE_PASSWORD" openssl enc -d -aes-256-cbc -pbkdf2 -iter 200000 \
        -pass env:HOP_BUNDLE_PASSWORD -in "$input" 2> "$work/openssl.err" | tar -tf -) || rc=$?
    if [ "$rc" -ne 0 ]; then
        BUNDLE_PASSWORD=""
        local err_detail=""
        err_detail=$(head -n 1 "$work/openssl.err" 2> /dev/null || true)
        die "Failed to decrypt bundle ${input}: ${err_detail:-wrong password or corrupt archive}"
    fi
    if [ -z "$listing" ]; then
        die "Bundle contains no files: ${input}"
    fi

    local entry base
    local -a profile_names=()
    while IFS= read -r entry; do
        [ -n "$entry" ] || continue
        case "$entry" in
            */* | .*)
                die "Bundle contains an invalid path entry: ${entry}"
                ;;
        esac
        if [[ ! "$entry" =~ ^ssh-[A-Za-z0-9][A-Za-z0-9._-]*$ ]]; then
            die "Bundle contains a non-profile entry: ${entry}"
        fi
        base=${entry#ssh-}
        if [ "${#profile_names[@]}" -gt 0 ]; then
            local seen
            for seen in "${profile_names[@]}"; do
                if [ "$seen" = "$base" ]; then
                    die "Bundle contains duplicate entry: ${entry}"
                fi
            done
        fi
        profile_names+=("$base")
    done <<< "$listing"
    if [ "${#profile_names[@]}" -eq 0 ]; then
        die "Bundle contains no profile scripts"
    fi

    rc=0
    (umask 077; HOP_BUNDLE_PASSWORD="$BUNDLE_PASSWORD" openssl enc -d -aes-256-cbc -pbkdf2 -iter 200000 \
        -pass env:HOP_BUNDLE_PASSWORD -in "$input" | tar -xf - -C "$work") || rc=$?
    BUNDLE_PASSWORD=""
    if [ "$rc" -ne 0 ]; then
        die "Failed to extract bundle contents"
    fi

    local name file
    for name in "${profile_names[@]}"; do
        file="${work}/ssh-${name}"
        bundle_validate_structured "$file" "$name"
    done
    for name in "${profile_names[@]}"; do
        if [ -e "${SCRIPTS_DIR}/ssh-${name}" ] && [ "$force" -ne 1 ]; then
            die "Profile already exists: ssh-${name} (use --force to overwrite)"
        fi
    done
    ensure_scripts_dir

    local installed=0 tmp
    local -a need_credentials=()
    for name in "${profile_names[@]}"; do
        file="${work}/ssh-${name}"
        tmp=$(mktemp "${SCRIPTS_DIR}/.ssh-${name}.tmp.XXXXXX") || die "Failed to create temporary script in ${SCRIPTS_DIR}"
        HOP_TEMP_FILES+=("$tmp")
        cp -- "$file" "$tmp" || die "Failed to stage profile: ${name}"
        chmod 700 "$tmp" || die "Failed to set permissions on staged profile: ${name}"
        if ! mv -f -- "$tmp" "${SCRIPTS_DIR}/ssh-${name}"; then
            rm -f -- "$tmp"
            die "Failed to install profile: ${name}"
        fi
        installed=$((installed + 1))
        profile_load_from_script "${SCRIPTS_DIR}/ssh-${name}"
        if [ "$PROFILE_AUTH" = "password" ]; then
            if ! keyring_available || ! keyring_lookup "$name" > /dev/null 2>&1; then
                need_credentials+=("$name")
            fi
        fi
    done
    log_success "Imported ${installed} profile(s) from encrypted bundle"
    if [ "${#need_credentials[@]}" -gt 0 ]; then
        local cred_name list=""
        for cred_name in "${need_credentials[@]}"; do
            list="${list:+${list}, }${cred_name}"
        done
        log_warning "Imported password profiles need their credential set with 'hop edit <name>': ${list}"
    fi
}

bundle_command() {
    local action=${1:-}
    if [ "$action" = "-h" ] || [ "$action" = "--help" ]; then
        show_bundle_help
        return 0
    fi
    case "$action" in
        export)
            shift
            bundle_export_command "$@"
            ;;
        import)
            shift
            bundle_import_command "$@"
            ;;
        "")
            show_bundle_help
            return 1
            ;;
        *)
            die "Unknown bundle action: ${action} (use export or import; run 'hop bundle --help')"
            ;;
    esac
}
