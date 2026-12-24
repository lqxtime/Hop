#!/bin/bash
# Hopper - delete command
# Removes a script file and its keychain credential.

set -euo pipefail

show_delete_help() {
    cat << 'EOF'
用法: hop delete <序号|名称>

删除 SSH 连接脚本，并清理对应的系统钥匙串凭据（服务 hop:<名称>）。

选项:
  -h, --help       显示帮助信息
EOF
}

delete_script() {
    if [[ "${1:-}" == "-h" || "${1:-}" == "--help" ]]; then
        show_delete_help
        return 0
    fi
    if [ $# -ne 1 ]; then
        die "用法: hop delete <序号|名称>"
    fi

    resolve_script "$1"
    local name=$RESOLVED_NAME
    local script_file="${SCRIPTS_DIR}/ssh-${name}"

    log_warning "准备删除: ssh-${name}"
    local confirm=''
    read -r -p "确认删除? (y/N): " confirm || confirm=''
    if [ "$confirm" != "y" ] && [ "$confirm" != "Y" ]; then
        echo "已取消"
        return 0
    fi

    if ! rm -f -- "$script_file"; then
        die "删除脚本文件失败: ${script_file}"
    fi
    log_success "已删除脚本文件: ssh-${name}"

    if [ ! -x "$SECURITY_BIN" ]; then
        echo "未找到 ${SECURITY_BIN}，已跳过钥匙串凭据清理（仅删除了脚本文件）"
        return 0
    fi

    # Exit code 44 means the item does not exist (legacy scripts with an
    # inline password have no keychain entry); any other failure is reported.
    local out=''
    local rc=0
    out=$("$SECURITY_BIN" delete-generic-password -a "$USER" -s "${KEYCHAIN_SERVICE_PREFIX}${name}" 2>&1) || rc=$?
    if [ "$rc" -eq 0 ]; then
        log_success "已删除钥匙串凭据: 服务 ${KEYCHAIN_SERVICE_PREFIX}${name}"
    elif [ "$rc" -eq 44 ]; then
        echo "  钥匙串中没有该脚本的凭据（旧版内嵌密码脚本无需清理）"
    else
        die "脚本文件已删除，但清理钥匙串凭据失败（退出码 ${rc}）: ${out}"
    fi
}
