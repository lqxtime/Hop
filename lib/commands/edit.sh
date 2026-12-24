#!/bin/bash
# Hopper - edit command
# Opens a script in $EDITOR (default nano).

set -euo pipefail

show_edit_help() {
    cat << 'EOF'
用法: hop edit <序号|名称>

使用 $EDITOR（默认 nano）编辑 SSH 连接脚本。

选项:
  -h, --help       显示帮助信息
EOF
}

edit_script() {
    if [[ "${1:-}" == "-h" || "${1:-}" == "--help" ]]; then
        show_edit_help
        return 0
    fi
    if [ $# -ne 1 ]; then
        die "用法: hop edit <序号|名称>"
    fi

    resolve_script "$1"
    local name=$RESOLVED_NAME
    local script_file="${SCRIPTS_DIR}/ssh-${name}"

    local editor_str="${EDITOR:-nano}"
    # Deliberately split on whitespace so values like EDITOR="code -w" work.
    # shellcheck disable=SC2206
    local editor_cmd=($editor_str)
    if [ "${#editor_cmd[@]}" -eq 0 ] || ! command -v "${editor_cmd[0]}" > /dev/null 2>&1; then
        die "找不到编辑器: ${editor_str}（可通过 EDITOR 环境变量指定）"
    fi

    log_warning "正在编辑: ssh-${name}（编辑器: ${editor_cmd[*]}）"
    local rc=0
    "${editor_cmd[@]}" "$script_file" || rc=$?
    if [ "$rc" -ne 0 ]; then
        die "编辑器退出异常（返回码 ${rc}），请检查 ssh-${name} 是否被修改"
    fi
    log_success "编辑完成: ${script_file}"
}
