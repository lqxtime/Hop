#!/bin/bash
# Hopper - UI Components
# Brand banner, help pages and version output.

set -euo pipefail

if [[ -n "${HOP_UI_LOADED:-}" ]]; then
    return 0
fi
readonly HOP_UI_LOADED=1

show_brand_banner() {
    cat << EOF
${GREEN} _${NC}
${GREEN}| |__   ___  _ __${NC}
${GREEN}| '_ \ / _ \| '_ \\${NC}
${GREEN}| | | | (_) | |_) |${NC}
${GREEN}|_| |_|\___/| .__/${NC}  ${BLUE}${HOP_TAGLINE}${NC}
${GREEN}            |_|${NC}

EOF
}

show_help() {
    show_brand_banner
    echo "用法: hop <命令> [参数]"
    echo ""
    echo "管理 ~/.ssh/scripts/ssh-<名称> 连接脚本，密码保存在 macOS 系统钥匙串。"
    echo ""
    echo "命令:"
    echo "  （无参数）                      启动交互式菜单"
    echo "  create <名称> <用户名> <地址>   创建连接脚本（密码由系统钥匙串交互输入）"
    echo "  list                            列出所有脚本（别名 ls）"
    echo "  show <序号|名称> [--reveal]     显示脚本内容，默认脱敏（别名 cat）"
    echo "  edit <序号|名称>                编辑脚本（使用 \$EDITOR，默认 nano）"
    echo "  delete <序号|名称>              删除脚本及钥匙串凭据（别名 rm / del）"
    echo "  backup                          备份所有脚本（别名 bak）"
    echo "  restore <备份目录>              从备份恢复"
    echo "  completion <bash|zsh|fish>      输出 shell 补全脚本"
    echo "  help [命令]                     显示帮助信息"
    echo ""
    echo "选项:"
    echo "  -h, --help                      显示帮助信息"
    echo "  -V, --version                   显示版本信息"
    echo ""
    echo "示例:"
    echo "  hop create myserver user 192.168.1.100"
    echo "  hop list"
    echo "  hop show myserver"
    echo "  hop edit aliyun"
    echo "  hop delete 1"
    echo "  hop backup"
    echo "  hop completion zsh"
    echo ""
}

# Usage page for one subcommand; the per-command help functions live in
# lib/commands/<name>.sh.
show_command_help() {
    local command=$1
    case "$command" in
        create) show_create_help ;;
        list | ls) show_list_help ;;
        show | cat) show_show_help ;;
        edit | vi | nano) show_edit_help ;;
        delete | rm | del) show_delete_help ;;
        backup | bak) show_backup_help ;;
        restore) show_restore_help ;;
        completion) show_completion_help ;;
        help | -h | --help) show_help ;;
        version | -V | --version) show_version ;;
        *) die "未知命令: ${command}（使用 'hop --help' 查看用法）" ;;
    esac
}

show_version() {
    local os_ver=""
    if command -v sw_vers > /dev/null 2>&1; then
        os_ver=$(sw_vers -productVersion)
    fi
    local arch
    arch=$(uname -m)

    load_script_names

    echo ""
    echo "Hopper version ${HOP_VERSION}"
    echo "macOS: ${os_ver:-Unknown}"
    echo "架构: ${arch}"
    echo "脚本目录: ${SCRIPTS_DIR}"
    echo "脚本数量: ${#SCRIPT_NAMES[@]}"
    echo ""
}
