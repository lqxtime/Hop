#!/bin/bash
# Hopper - restore command
# Copies scripts back from a ~/.ssh/scripts_backup_* directory.

set -euo pipefail

show_restore_help() {
    cat << 'EOF'
用法: hop restore <备份目录>

从备份目录恢复脚本（覆盖现有同名脚本）。
仅接受 ~/.ssh/scripts_backup_* 下的备份目录。

选项:
  -h, --help       显示帮助信息
EOF
}

list_backups() {
    local -a dirs=("${SSH_DIR}"/scripts_backup_*)
    if [ "${#dirs[@]}" -eq 0 ]; then
        echo "没有找到备份（${SSH_DIR}/scripts_backup_*）"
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
        echo "可用的备份:" >&2
        list_backups >&2
        die "用法: hop restore <备份目录路径>"
    fi

    local backup_dir=$1
    [ -d "$backup_dir" ] || die "备份目录不存在: ${backup_dir}"

    # Only directories matching ~/.ssh/scripts_backup_* are accepted, so an
    # arbitrary directory cannot inject scripts into SCRIPTS_DIR.
    local abs_backup='' abs_ssh=''
    if ! abs_backup=$(cd -- "$backup_dir" && pwd -P); then
        die "无法解析备份目录: ${backup_dir}"
    fi
    if ! abs_ssh=$(cd -- "$SSH_DIR" && pwd -P); then
        die "无法解析 SSH 目录: ${SSH_DIR}"
    fi

    case "$abs_backup" in
        "${abs_ssh}"/scripts_backup_*) ;;
        *) die "拒绝恢复: 仅允许 ${abs_ssh}/scripts_backup_* 下的备份目录，收到 ${abs_backup}" ;;
    esac

    local -a files=()
    local file
    for file in "${abs_backup}"/ssh-*; do
        [ -f "$file" ] || continue
        files+=("$file")
    done
    if [ "${#files[@]}" -eq 0 ]; then
        die "备份目录中没有 ssh-* 脚本文件: ${abs_backup}"
    fi

    log_warning "准备从备份恢复 ${#files[@]} 个脚本: ${abs_backup}"
    local confirm=''
    read -r -p "将覆盖现有同名脚本，确认继续? (y/N): " confirm || confirm=''
    if [ "$confirm" != "y" ] && [ "$confirm" != "Y" ]; then
        echo "已取消"
        return 0
    fi

    ensure_scripts_dir

    local target restored=0
    for file in "${files[@]}"; do
        target="${SCRIPTS_DIR}/${file##*/}"
        if ! cp -p -- "$file" "$target"; then
            die "恢复中断: 复制 ${file##*/} 失败（已恢复 ${restored} 个）"
        fi
        # BSD chmod on macOS does not accept '--', so pass the path directly.
        if ! chmod 700 "$target"; then
            die "恢复中断: 设置权限失败 ${file##*/}（已恢复 ${restored} 个）"
        fi
        restored=$((restored + 1))
    done

    log_success "恢复完成: 共 ${restored} 个脚本 -> ${SCRIPTS_DIR}"
}
