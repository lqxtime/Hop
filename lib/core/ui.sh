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
    printf '%sUsage:%s hop <command> [options]\n' "$BOLD" "$NC"
    printf '\n'
    printf 'Manage ~/.ssh/scripts/ssh-<name> connection scripts. Passwords are stored\n'
    printf 'in the system keyring (macOS Keychain; Linux Secret Service via secret-tool).\n'
    printf '\n'

    visual_section_heading "$VISUAL_DOT" "Connections"
    printf '  %-51s  %s\n' "create <name> <user> <host> [comment] [--port N]" "Create a connection script"
    printf '  %-51s  %s\n' "list" "List scripts and connect (alias: ls)"
    printf '  %-51s  %s\n' "edit <index|name>" "Edit a connection script in \$EDITOR"
    printf '  %-51s  %s\n' "delete <index|name>" "Delete a script and its credential"
    printf '  %-51s  %s\n' "comment <index|name> [text]" "Show or set a script description"
    printf '\n'

    visual_section_heading "$VISUAL_DOT" "Monitoring"
    printf '  %-51s  %s\n' "status [--json] [name|index]" "Show server health dashboard"
    printf '  %-51s  %s\n' "monitor [--interval N] [name|index]" "Open the live server monitor"
    printf '  %-51s  %s\n' "doctor" "Check environment, keyring, settings"
    printf '\n'

    visual_section_heading "$VISUAL_DOT" "Workspace"
    printf '  %-51s  %s\n' "(no arguments)" "Open the interactive menu"
    printf '  %s\n' "(Link / Add / Monitor / Edit / Settings)"
    printf '  %-51s  %s\n' "settings [show|set <key> <value>|reset]" "Show or update persistent settings"
    printf '  %-51s  %s\n' "ai <create|plan|diagnose|status|key>" "Draft connections or diagnose a host"
    printf '  %-51s  %s\n' "backup" "Back up all scripts (alias: bak)"
    printf '  %-51s  %s\n' "restore <backup-dir>" "Restore scripts from a backup"
    printf '  %-51s  %s\n' "completion <bash|zsh|fish>" "Print shell completion script"
    printf '  %-51s  %s\n' "help [command]" "Show help for a command"
    printf '\n'

    visual_section_heading "$VISUAL_DOT" "Options"
    printf '  %-51s  %s\n' "-h, --help" "Show help"
    printf '  %-51s  %s\n' "-V, --version" "Show version"
    printf '\n'

    visual_section_heading "$VISUAL_DOT" "Examples"
    printf '  hop create myserver user 192.168.1.100\n'
    printf '  hop monitor\n'
    printf '  hop settings set status_parallel 4\n'
    printf '  hop ai plan "A100 at 10.1.4.103, user root, name a100"\n'
    printf '  hop edit aliyun\n'
    printf '  hop completion zsh\n'
    printf '\n'
}

# Usage page for one subcommand; the per-command help functions live in
# lib/commands/<name>.sh.
show_command_help() {
    local command=$1
    case "$command" in
        create) show_create_help ;;
        list | ls) show_list_help ;;
        edit | vi | nano) show_edit_help ;;
        delete | rm | del) show_delete_help ;;
        comment | note) show_comment_help ;;
        status) show_status_help ;;
        monitor) show_monitor_help ;;
        doctor) show_doctor_help ;;
        settings) show_settings_help ;;
        ai) show_ai_help ;;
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
