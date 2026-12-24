#!/bin/bash
# hop - backup command
# Copies all ssh-* scripts into ~/.ssh/scripts_backup_<timestamp> (mode 700).

set -euo pipefail

show_backup_help() {
    cat << 'EOF'
Usage: hop backup

Back up all SSH connection scripts to ~/.ssh/scripts_backup_<timestamp> (mode 700).

Options:
  -h, --help       Show this help
EOF
}

backup_scripts() {
    if [[ "${1:-}" == "-h" || "${1:-}" == "--help" ]]; then
        show_backup_help
        return 0
    fi
    if [ $# -gt 0 ]; then
        die "backup takes no arguments: $* (run 'hop backup --help' for usage)"
    fi
    [ -d "$SCRIPTS_DIR" ] || die "Scripts directory not found: ${SCRIPTS_DIR}"
    load_script_names
    if [ "${#SCRIPT_NAMES[@]}" -eq 0 ]; then
        die "No scripts to back up (directory: ${SCRIPTS_DIR})"
    fi

    local timestamp backup_dir
    timestamp=$(date +%Y%m%d_%H%M%S)
    backup_dir="${SSH_DIR}/scripts_backup_${timestamp}"

    if ! mkdir -m 700 -- "$backup_dir"; then
        die "Failed to create backup directory: ${backup_dir}"
    fi

    local file copied=0
    for file in "${SCRIPTS_DIR}"/ssh-*; do
        [ -f "$file" ] || continue
        if ! cp -p -- "$file" "${backup_dir}/"; then
            die "Backup failed: could not copy ${file##*/} (backup directory left in place; inspect: ${backup_dir})"
        fi
        copied=$((copied + 1))
    done

    echo ""
    log_success "Backed up ${copied} script(s) to ${backup_dir}"
    for file in "${backup_dir}"/ssh-*; do
        echo -e "  ${GRAY}${ICON_LIST} ${file##*/}${NC}"
    done
    echo ""
}
