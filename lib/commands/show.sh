#!/bin/bash
# Hopper - show command
# Prints a script's content, masking literal send arguments by default.

set -euo pipefail

show_show_help() {
    cat << 'EOF'
用法: hop show <序号|名称> [--reveal]

显示 SSH 连接脚本内容。旧版脚本内嵌的 send 字面量（明文密码）默认脱敏。

选项:
  --reveal         显示原始内容，不脱敏
  -h, --help       显示帮助信息
EOF
}

# Replace the literal in send "..." with *** while keeping send "$password\r"
# and send "yes\r" untouched. Covers legacy scripts with inline passwords.
mask_script() {
    awk '
        /^[[:space:]]*send "\$password\\r"/ { print; next }
        /^[[:space:]]*send "yes\\r"/       { print; next }
        /^[[:space:]]*send "/ {
            sub(/send ".*/, "send \"***\"")
            print; next
        }
        { print }
    ' "$1"
}

show_script() {
    if [[ "${1:-}" == "-h" || "${1:-}" == "--help" ]]; then
        show_show_help
        return 0
    fi
    if [ $# -lt 1 ] || [ $# -gt 2 ]; then
        die "用法: hop show <序号|名称> [--reveal]"
    fi

    local input=$1
    local reveal=0
    if [ $# -eq 2 ]; then
        [ "$2" = "--reveal" ] || die "未知选项: $2（仅支持 --reveal）"
        reveal=1
    fi

    resolve_script "$input"
    local name=$RESOLVED_NAME
    local script_file="${SCRIPTS_DIR}/ssh-${name}"

    echo ""
    log_info "Script: ssh-${name}"
    echo ""

    if [ "$reveal" -eq 1 ]; then
        if ! cat -- "$script_file"; then
            die "读取脚本失败: ${script_file}"
        fi
        echo ""
        log_warning "注意: 旧版脚本内嵌明文密码，--reveal 会原样显示"
    else
        if ! mask_script "$script_file"; then
            die "读取脚本失败: ${script_file}"
        fi
        echo ""
        echo -e "  ${GRAY}${ICON_LIST} send 引号内的字面量已脱敏，加 --reveal 查看原始内容${NC}"
    fi
}
