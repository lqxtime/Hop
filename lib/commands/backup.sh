#!/bin/bash
# Hopper - backup command
# Copies all ssh-* scripts into ~/.ssh/scripts_backup_<timestamp> (mode 700).

set -euo pipefail

show_backup_help() {
    cat << 'EOF'
用法: hop backup

备份所有 SSH 连接脚本到 ~/.ssh/scripts_backup_<时间戳>（目录权限 700）。

选项:
  -h, --help       显示帮助信息
EOF
}

backup_scripts() {
    if [[ "${1:-}" == "-h" || "${1:-}" == "--help" ]]; then
        show_backup_help
        return 0
    fi
    if [ $# -gt 0 ]; then
        die "backup 不接受参数: $*（使用 'hop backup --help' 查看用法）"
    fi
    [ -d "$SCRIPTS_DIR" ] || die "脚本目录不存在: ${SCRIPTS_DIR}"
    load_script_names
    if [ "${#SCRIPT_NAMES[@]}" -eq 0 ]; then
        die "没有可备份的脚本（目录: ${SCRIPTS_DIR}）"
    fi

    local timestamp backup_dir
    timestamp=$(date +%Y%m%d_%H%M%S)
    backup_dir="${SSH_DIR}/scripts_backup_${timestamp}"

    if ! mkdir -m 700 -- "$backup_dir"; then
        die "创建备份目录失败: ${backup_dir}"
    fi

    local file copied=0
    for file in "${SCRIPTS_DIR}"/ssh-*; do
        [ -f "$file" ] || continue
        if ! cp -p -- "$file" "${backup_dir}/"; then
            die "备份失败: 复制 ${file##*/} 失败（备份目录未清理，请检查: ${backup_dir}）"
        fi
        copied=$((copied + 1))
    done

    echo ""
    log_success "备份完成: ${backup_dir}（共 ${copied} 个脚本）"
    for file in "${backup_dir}"/ssh-*; do
        echo -e "  ${GRAY}${ICON_LIST} ${file##*/}${NC}"
    done
    echo ""
}
