#!/bin/bash
# hop - UI Components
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
    echo "Usage: hop <command> [options]"
    echo ""
    echo "Manage ~/.ssh/scripts/ssh-<name> connection scripts. Passwords are stored in the system keyring (macOS Keychain; Linux Secret Service via secret-tool)."
    echo ""
    echo "Commands:"
    echo "  (no arguments)                  Open the interactive menu"
    echo "  create <name> <user> <host>     Create a connection script (password prompts via keyring)"
    echo "  list                            List scripts and connect interactively (alias: ls)"
    echo "  show <index|name> [--reveal]    Show script content, masked by default (alias: cat)"
    echo "  edit <index|name>               Edit a script in \$EDITOR (default: nano)"
    echo "  delete <index|name>             Delete a script and its stored credential (aliases: rm, del)"
    echo "  comment <index|name> [text]     Show or set a script description (alias: note)"
    echo "  backup                          Back up all scripts (alias: bak)"
    echo "  restore <backup-dir>            Restore scripts from a backup"
    echo "  completion <bash|zsh|fish>      Print shell completion script"
    echo "  help [command]                  Show help"
    echo ""
    echo "Options:"
    echo "  -h, --help                      Show help"
    echo "  -V, --version                   Show version"
    echo ""
    echo "Examples:"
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
        comment | note) show_comment_help ;;
        backup | bak) show_backup_help ;;
        restore) show_restore_help ;;
        completion) show_completion_help ;;
        help | -h | --help) show_help ;;
        version | -V | --version) show_version ;;
        *) die "Unknown command: ${command} (run 'hop --help' for usage)" ;;
    esac
}

show_version() {
    local platform=""
    local platform_ver=""
    case "$HOP_OS" in
        macos)
            platform="macOS"
            if command -v sw_vers > /dev/null 2>&1; then
                platform_ver=$(sw_vers -productVersion)
            fi
            ;;
        linux)
            platform="Linux"
            if [ -r /etc/os-release ]; then
                platform_ver=$(unset PRETTY_NAME; . /etc/os-release; printf '%s' "${PRETTY_NAME:-}")
            fi
            ;;
    esac
    local platform_line="$platform"
    if [ -n "$platform_ver" ]; then
        platform_line="${platform} ${platform_ver}"
    fi
    local arch
    arch=$(uname -m)

    load_script_names

    echo ""
    echo "hop version ${HOP_VERSION}"
    echo "Platform: ${platform_line}"
    echo "Architecture: ${arch}"
    echo "Scripts dir: ${SCRIPTS_DIR}"
    echo "Scripts: ${#SCRIPT_NAMES[@]}"
    echo ""
}
