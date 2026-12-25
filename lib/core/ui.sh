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
    printf '  %-51s  %s\n' "create <name> <user> <host> [comment] [options]" "Create a connection profile"
    printf '  %-51s  %s\n' "list" "List scripts and connect (alias: ls)"
    printf '  %-51s  %s\n' "show <index|name>" "Show profile fields and ssh command"
    printf '  %-51s  %s\n' "test <index|name>" "Test a connection with a short command"
    printf '  %-51s  %s\n' "edit <index|name> [options]" "Edit a profile (--raw edits the script)"
    printf '  %-51s  %s\n' "logs [list|show|remove]" "Browse session logs"
    printf '  %-51s  %s\n' "delete <index|name>" "Delete a script and its credential"
    printf '  %-51s  %s\n' "comment <index|name> [text]" "Show or set a script description"
    printf '  %-51s  %s\n' "import [config-file]" "Import OpenSSH client config hosts"
    printf '  %-51s  %s\n' "export [--output FILE] [name...]" "Export profiles as OpenSSH config"
    printf '  %-51s  %s\n' "tmux <index|name> [--session NAME]" "Attach or create a remote tmux session"
    printf '  %-51s  %s\n' "screen <index|name> [--session NAME]" "Attach or create a remote screen session"
    printf '  %-51s  %s\n' "quick <user@host[:port]> [options]" "Connect once without saving a profile"
    printf '  %-51s  %s\n' "sftp <index|name> [ls|get|put|...]" "Open SFTP or run a batch file operation"
    printf '  %-51s  %s\n' "web [--port N] [--no-open]" "Open the local HTML console (servers, logs, files, keys)"
    printf '  %-51s  %s\n' "scp <index|name> [-r] <src> <dst>" "Copy files; prefix remote paths with :"
    printf '  %-51s  %s\n' "forward <index|name> [options]" "List or manage saved port forwards"
    printf '  %-51s  %s\n' "run <index|name> [--timeout N] -- <cmd>" "Run a command on a saved server"
    printf '  %-51s  %s\n' "key <deploy|check|list> <index|name>" "Manage SSH keys, deploy, or verify public-key auth"
    printf '  %-51s  %s\n' "trust <list|show|scan|trust|forget>" "Show and manage host keys in known_hosts"
    printf '  %-51s  %s\n' "tunnel <list|start|stop|status|logs>" "Manage background port-forward tunnels"
    printf '  %-51s  %s\n' "clone <index|name> <new-name>" "Duplicate a profile and credential"
    printf '  %-51s  %s\n' "batch <selector> -- <command>" "Run one command on selected hosts"
    printf '\n'

    visual_section_heading "$VISUAL_DOT" "Monitoring"
    printf '  %-51s  %s\n' "status [--json] [--history] [name|index]" "Show server health dashboard or history"
    printf '  %-51s  %s\n' "monitor [--interval N] [name|index]" "Open the live server monitor"
    printf '  %-51s  %s\n' "doctor [index|name] [--json]" "Check environment, profile, keyring, settings"
    printf '\n'

    visual_section_heading "$VISUAL_DOT" "Workspace"
    printf '  %-51s  %s\n' "(no arguments)" "Open the interactive menu"
    printf '  %s\n' "(Connect / Add / Monitor / Logs / Settings)"
    printf '  %-51s  %s\n' "settings [show|set <key> <value>|reset]" "Show or update persistent settings"
    printf '  %-51s  %s\n' "ai <create|plan|diagnose|explain|status|key>" "Draft connections, diagnose, explain errors"
    printf '  %-51s  %s\n' "bundle <export|import> <file>" "Encrypted profile bundle export/import"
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
    printf '  hop create gpu root 192.168.1.101 --auth key --identity ~/.ssh/id_ed25519\n'
    printf '  hop show myserver\n'
    printf '  hop test myserver\n'
    printf '  hop quick deploy@192.168.1.100\n'
    printf '  hop tmux myserver --session work\n'
    printf '  hop scp myserver -r ./dist :/srv/app\n'
    printf '  hop forward myserver --add-local 8080:127.0.0.1:80\n'
    printf '  hop monitor\n'
    printf '  hop logs\n'
    printf '  hop import ~/.ssh/config --dry-run\n'
    printf '  hop export --output ~/.ssh/hop_config\n'
    printf '  hop settings set status_parallel 4\n'
    printf '  hop ai plan "A100 at 10.1.4.103, user root, name a100"\n'
    printf '  hop edit aliyun --port 2222\n'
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
        tmux) show_tmux_help ;;
        screen) show_screen_help ;;
        quick) show_quick_help ;;
        sftp) show_sftp_help ;;
        web) show_web_help ;;
        scp) show_scp_help ;;
        forward | forwards) show_forward_help ;;
        run) show_run_help ;;
        key) show_key_help ;;
        trust) show_trust_help ;;
        tunnel) show_tunnel_help ;;
        clone) show_clone_help ;;
        batch) show_batch_help ;;
        bundle) show_bundle_help ;;
        logs | log) show_logs_help ;;
        edit | vi | nano) show_edit_help ;;
        delete | rm | del) show_delete_help ;;
        comment | note) show_comment_help ;;
        show) show_show_help ;;
        test) show_test_help ;;
        import) show_import_help ;;
        export) show_export_help ;;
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
