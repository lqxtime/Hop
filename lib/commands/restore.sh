#!/bin/bash
# hop - restore command
# Copies scripts back from a ~/.ssh/scripts_backup_* directory.

set -euo pipefail

show_restore_help() {
    cat << 'EOF'
Usage: hop restore <backup-dir>

Restore scripts from a backup directory (overwrites scripts with the same name).
Only directories under ~/.ssh/scripts_backup_* are accepted.

Options:
  -h, --help       Show this help
EOF
}

list_backups() {
    local -a dirs=("${SSH_DIR}"/scripts_backup_*)
    if [ "${#dirs[@]}" -eq 0 ]; then
        echo "No backups found (${SSH_DIR}/scripts_backup_*)"
        return 0
    fi
    printf '%s\n' "${dirs[@]}"
}

restore_backup() {
    if [[ "${1:-}" == "-h" || "${1:-}" == "--help" ]]; then
        show_restore_help
        return 0
    fi
    if [ $# -ne 1 ]; then
        echo "Available backups:" >&2
        list_backups >&2
        die "Usage: hop restore <backup-dir>"
    fi

    local backup_dir=$1
    [ -d "$backup_dir" ] || die "Backup directory not found: ${backup_dir}"

    # Only directories matching ~/.ssh/scripts_backup_* are accepted, so an
    # arbitrary directory cannot inject scripts into SCRIPTS_DIR.
    local abs_backup='' abs_ssh=''
    if ! abs_backup=$(cd -- "$backup_dir" && pwd -P); then
        die "Cannot resolve backup directory: ${backup_dir}"
    fi
    if ! abs_ssh=$(cd -- "$SSH_DIR" && pwd -P); then
        die "Cannot resolve SSH directory: ${SSH_DIR}"
    fi

    case "$abs_backup" in
        "${abs_ssh}"/scripts_backup_*) ;;
        *) die "Refusing to restore: only directories under ${abs_ssh}/scripts_backup_* are allowed, got ${abs_backup}" ;;
    esac

    local -a files=()
    local file
    for file in "${abs_backup}"/ssh-*; do
        [ -f "$file" ] || continue
        files+=("$file")
    done
    if [ "${#files[@]}" -eq 0 ]; then
        die "No ssh-* script files in backup directory: ${abs_backup}"
    fi

    log_warning "Restoring ${#files[@]} script(s) from ${abs_backup}"
    local confirm=''
    read -r -p "This overwrites existing scripts with the same name. Continue? (y/N): " confirm || confirm=''
    if [ "$confirm" != "y" ] && [ "$confirm" != "Y" ]; then
        echo "Cancelled"
        return 0
    fi

    ensure_scripts_dir

    local target restored=0
    for file in "${files[@]}"; do
        target="${SCRIPTS_DIR}/${file##*/}"
        if ! cp -p -- "$file" "$target"; then
            die "Restore interrupted: failed to copy ${file##*/} (${restored} restored)"
        fi
        # BSD chmod on macOS does not accept '--', so pass the path directly.
        if ! chmod 700 "$target"; then
            die "Restore interrupted: failed to set permissions on ${file##*/} (${restored} restored)"
        fi
        restored=$((restored + 1))
    done

    log_success "Restored ${restored} script(s) -> ${SCRIPTS_DIR}"
}
