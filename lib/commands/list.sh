#!/bin/bash
# Hopper - list command
# Lists ssh-* scripts numbered in the same order show/edit/delete use.

set -euo pipefail

show_list_help() {
    cat << 'EOF'
用法: hop list

列出所有 SSH 连接脚本，序号用于 show / edit / delete。

选项:
  -h, --help       显示帮助信息
EOF
}

list_scripts() {
    if [[ "${1:-}" == "-h" || "${1:-}" == "--help" ]]; then
        show_list_help
        return 0
    fi
    if [ $# -gt 0 ]; then
        die "list 不接受参数: $*（使用 'hop list --help' 查看用法）"
    fi
    [ -d "$SCRIPTS_DIR" ] || die "脚本目录不存在: ${SCRIPTS_DIR}"

    load_script_names

    echo ""
    log_info "SSH Scripts (${#SCRIPT_NAMES[@]})"
    echo ""

    if [ "${#SCRIPT_NAMES[@]}" -eq 0 ]; then
        echo -e "  ${GRAY}${ICON_EMPTY} ${SCRIPTS_DIR} 中没有 ssh-* 脚本${NC}"
        echo ""
        return 0
    fi

    local i
    for i in "${!SCRIPT_NAMES[@]}"; do
        echo -e "  ${CYAN}${ICON_ARROW}${NC} $((i + 1)). ssh-${SCRIPT_NAMES[$i]}"
    done
    echo ""
    echo -e "  ${GRAY}${ICON_LIST} 共 ${#SCRIPT_NAMES[@]} 个脚本${NC}"
}
