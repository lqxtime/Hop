#!/bin/bash
# hop - completion command
# Prints shell completion scripts for bash, zsh and fish.

set -euo pipefail

show_completion_help() {
    cat << 'EOF'
Usage: hop completion <bash|zsh|fish>

Print the shell completion script.

zsh:  echo 'eval "$(hop completion zsh)"' >> ~/.zshrc
bash: echo 'eval "$(hop completion bash)"' >> ~/.bashrc
fish: hop completion fish > ~/.config/fish/completions/hop.fish

Options:
  -h, --help       Show this help
EOF
}

print_bash_completion() {
    cat << 'EOF'
_hop_completion() {
    local cur commands scripts file name
    cur="${COMP_WORDS[COMP_CWORD]}"
    commands="create list ls tmux screen quick sftp scp forward forwards edit vi nano delete rm del comment note status monitor logs doctor settings ai backup bak restore help version completion show test import export run key trust web tunnel batch bundle clone"

    if [ "$COMP_CWORD" -eq 1 ]; then
        COMPREPLY=($(compgen -W "$commands" -- "$cur"))
        return 0
    fi

    case "${COMP_WORDS[1]}" in
        settings)
            if [ "$COMP_CWORD" -eq 2 ]; then
                COMPREPLY=($(compgen -W "show set reset" -- "$cur"))
            elif [ "$COMP_CWORD" -eq 3 ] && [ "${COMP_WORDS[2]}" = "set" ]; then
                COMPREPLY=($(compgen -W "status_parallel probe_timeout monitor_interval warn_pct crit_pct ai_provider ai_endpoint ai_model record_sessions log_retention_days log_max_mb alert_command" -- "$cur"))
            fi
            ;;
        ai)
            if [ "$COMP_CWORD" -eq 2 ]; then
                COMPREPLY=($(compgen -W "create plan diagnose explain status key" -- "$cur"))
            elif [ "$COMP_CWORD" -eq 3 ] && [ "${COMP_WORDS[2]}" = "diagnose" ]; then
                scripts=""
                for file in "$HOME"/.ssh/scripts/ssh-*; do
                    [ -f "$file" ] || continue
                    scripts="$scripts ${file##*/ssh-}"
                done
                COMPREPLY=($(compgen -W "$scripts" -- "$cur"))
            elif [ "$COMP_CWORD" -eq 3 ] && [ "${COMP_WORDS[2]}" = "key" ]; then
                COMPREPLY=($(compgen -W "set clear status" -- "$cur"))
            elif [ "$COMP_CWORD" -eq 3 ] && [ "${COMP_WORDS[2]}" = "explain" ]; then
                COMPREPLY=($(compgen -W "--log --test --yes --dry-run --timeout --help" -- "$cur"))
            fi
            ;;
        logs | log)
            if [ "$COMP_CWORD" -eq 2 ]; then
                COMPREPLY=($(compgen -W "list show export prune remove" -- "$cur"))
            else
                COMPREPLY=($(compgen -W "--server --grep --exit --failed --since --until --limit --format --json --redact --older-than --max-mb --dry-run --yes --force --output --help" -- "$cur"))
            fi
            ;;
        tmux | screen)
            if [[ "$cur" == -* ]]; then
                COMPREPLY=($(compgen -W "--session --help" -- "$cur"))
                return 0
            fi
            scripts=""
            for file in "$HOME"/.ssh/scripts/ssh-*; do
                [ -f "$file" ] || continue
                scripts="$scripts ${file##*/ssh-}"
            done
            COMPREPLY=($(compgen -W "$scripts" -- "$cur"))
            ;;
        sftp)
            if [ "$COMP_CWORD" -eq 3 ]; then
                COMPREPLY=($(compgen -W "ls get put mkdir rmdir rm --help" -- "$cur"))
                return 0
            fi
            scripts=""
            for file in "$HOME"/.ssh/scripts/ssh-*; do
                [ -f "$file" ] || continue
                scripts="$scripts ${file##*/ssh-}"
            done
            COMPREPLY=($(compgen -W "$scripts" -- "$cur"))
            ;;
        scp)
            if [[ "$cur" == -* ]]; then
                COMPREPLY=($(compgen -W "--recursive --help" -- "$cur"))
            fi
            ;;
        forward | forwards)
            if [[ "$cur" == -* ]]; then
                COMPREPLY=($(compgen -W "--add-local --add-remote --add-dynamic --remove-local --remove-remote --remove-dynamic --clear --list --help" -- "$cur"))
            else
                scripts=""
                for file in "$HOME"/.ssh/scripts/ssh-*; do
                    [ -f "$file" ] || continue
                    scripts="$scripts ${file##*/ssh-}"
                done
                COMPREPLY=($(compgen -W "$scripts" -- "$cur"))
            fi
            ;;
        quick)
            if [[ "$cur" == -* ]]; then
                COMPREPLY=($(compgen -W "--port --auth --identity --certificate --proxy-jump --connect-timeout --keepalive --compression --agent-forward --local-forward --remote-forward --dynamic-forward --ssh-option --warn-pct --crit-pct --history --promote --help" -- "$cur"))
            fi
            ;;
        key)
            if [ "$COMP_CWORD" -eq 2 ]; then
                COMPREPLY=($(compgen -W "list deploy check" -- "$cur"))
            else
                COMPREPLY=($(compgen -W "--identity --timeout --json --help" -- "$cur"))
            fi
            ;;
        trust)
            if [ "$COMP_CWORD" -eq 2 ]; then
                COMPREPLY=($(compgen -W "list show scan trust forget" -- "$cur"))
            elif [ "$COMP_CWORD" -eq 3 ]; then
                scripts=""
                for file in "$HOME"/.ssh/scripts/ssh-*; do
                    [ -f "$file" ] || continue
                    scripts="$scripts ${file##*/ssh-}"
                done
                COMPREPLY=($(compgen -W "$scripts --json" -- "$cur"))
            else
                COMPREPLY=($(compgen -W "--timeout --yes --help" -- "$cur"))
            fi
            ;;
        web)
            COMPREPLY=($(compgen -W "--port --no-open --help" -- "$cur"))
            ;;
        tunnel)
            if [ "$COMP_CWORD" -eq 2 ]; then
                COMPREPLY=($(compgen -W "list start stop restart status logs" -- "$cur"))
            else
                COMPREPLY=($(compgen -W "--lines --help" -- "$cur"))
            fi
            ;;
        run | batch | bundle)
            if [ "$COMP_CWORD" -eq 2 ] && [ "${COMP_WORDS[1]}" = "bundle" ]; then
                COMPREPLY=($(compgen -W "export import" -- "$cur"))
            elif [ "$COMP_CWORD" -eq 2 ] && [ "${COMP_WORDS[1]}" = "batch" ]; then
                COMPREPLY=($(compgen -W "--hosts --all --filter --group --tag --timeout --dry-run --yes --continue-on-error --help" -- "$cur"))
            elif [ "$COMP_CWORD" -eq 3 ] && [ "${COMP_WORDS[1]}" = "bundle" ]; then
                COMPREPLY=($(compgen -W "--all --force --help" -- "$cur"))
            else
                COMPREPLY=($(compgen -W "--timeout --yes --dry-run --help" -- "$cur"))
            fi
            ;;
        clone | doctor)
            scripts=""
            for file in "$HOME"/.ssh/scripts/ssh-*; do
                [ -f "$file" ] || continue
                scripts="$scripts ${file##*/ssh-}"
            done
            if [[ "$cur" == -* ]]; then
                COMPREPLY=($(compgen -W "--json --help" -- "$cur"))
            else
                COMPREPLY=($(compgen -W "$scripts" -- "$cur"))
            fi
            ;;
        edit | vi | nano | delete | rm | del | comment | note | status | monitor | show | test)
            if [[ "$cur" == -* ]]; then
                COMPREPLY=($(compgen -W "--help --raw --port --user --host --auth --identity --certificate --proxy-jump --connect-timeout --keepalive --compression --agent-forward --local-forward --remote-forward --dynamic-forward --ssh-option --group --tags --comment --warn-pct --crit-pct --set --clear-forwards --clear-options" -- "$cur"))
                return 0
            fi
            scripts=""
            for file in "$HOME"/.ssh/scripts/ssh-*; do
                [ -f "$file" ] || continue
                scripts="$scripts ${file##*/ssh-}"
            done
            COMPREPLY=($(compgen -W "$scripts" -- "$cur"))
            ;;
        import)
            if [[ "$cur" == -* ]]; then
                COMPREPLY=($(compgen -W "--overwrite --dry-run --help" -- "$cur"))
            else
                COMPREPLY=($(compgen -f -- "$cur"))
            fi
            ;;
        export)
            if [[ "$cur" == -* ]]; then
                COMPREPLY=($(compgen -W "--output --force --help" -- "$cur"))
            else
                scripts=""
                for file in "$HOME"/.ssh/scripts/ssh-*; do
                    [ -f "$file" ] || continue
                    scripts="$scripts ${file##*/ssh-}"
                done
                COMPREPLY=($(compgen -W "$scripts" -- "$cur"))
            fi
            ;;
        restore)
            COMPREPLY=($(compgen -W "$(printf '%s\n' "$HOME"/.ssh/scripts_backup_*)" -- "$cur"))
            ;;
        completion)
            COMPREPLY=($(compgen -W "bash zsh fish" -- "$cur"))
            ;;
    esac
    return 0
}
complete -F _hop_completion hop
EOF
}

print_zsh_completion() {
    cat << 'EOF'
_hop_script_names() {
    local -a names
    names=(${${(f)"$(print -l ~/.ssh/scripts/ssh-*(N:t))"}#ssh-})
    _describe 'script' names
}

_hop() {
    local -a commands
    commands=(
        'create:Create an SSH connection profile'
        'list:List scripts and connect'
        'tmux:Attach or create a remote tmux session'
        'screen:Attach or create a remote screen session'
        'quick:Connect once without saving a profile'
        'sftp:Open SFTP or run a batch file operation'
        'scp:Copy files over a profile'
        'forward:List or manage saved port forwards'
        'run:Run a command on a saved server'
        'key:Manage, deploy, or verify SSH public-key authentication'
        'trust:Show and manage host keys in known_hosts'
        'web:Open the local HTML console'
        'tunnel:Manage background port-forward tunnels'
        'batch:Run one command on selected hosts'
        'bundle:Export or import encrypted profile bundles'
        'clone:Duplicate a profile and its credential'
        'show:Show a connection profile and ssh command'
        'test:Test a connection with a short remote command'
        'edit:Edit a connection profile'
        'delete:Delete a script and its stored credential'
        'comment:Show or set a script description'
        'import:Import OpenSSH client config hosts'
        'export:Export profiles as OpenSSH config'
        'status:Show server health dashboard'
        'monitor:Open the live server monitor'
        'logs:Browse session logs'
        'doctor:Check environment and script health'
        'settings:Show or update persistent settings'
        'ai:Draft connections and diagnose hosts with AI'
        'backup:Back up all scripts'
        'restore:Restore from a backup'
        'help:Show help'
        'version:Show version'
        'completion:Print shell completion script'
    )

    if (( CURRENT == 2 )); then
        _describe 'command' commands
        return
    fi

    case "${words[2]}" in
        edit|vi|nano|delete|rm|del|comment|note|status|monitor|show|test|tmux|screen|sftp|forward|forwards|run|key|trust|clone|doctor)
            if [[ "${words[2]}" == "key" || "${words[2]}" == "trust" ]] && (( CURRENT == 3 )); then
                if [[ "${words[2]}" == "key" ]]; then
                    _values 'action' list deploy check
                else
                    _values 'action' list show scan trust forget
                fi
                return
            fi
            _hop_script_names
            ;;
        import)
            _files
            ;;
        settings)
            if (( CURRENT == 3 )); then
                _values 'action' show set reset
            elif (( CURRENT == 4 )) && [[ "${words[3]}" == "set" ]]; then
                _values 'key' status_parallel probe_timeout monitor_interval warn_pct crit_pct ai_provider ai_endpoint ai_model record_sessions log_retention_days log_max_mb alert_command
            fi
            ;;
        ai)
            if (( CURRENT == 3 )); then
                _values 'action' create plan diagnose explain status key
            elif (( CURRENT == 4 )) && [[ "${words[3]}" == "diagnose" ]]; then
                _hop_script_names
            elif (( CURRENT == 4 )) && [[ "${words[3]}" == "key" ]]; then
                _values 'action' set clear status
            fi
            ;;
        logs|log)
            if (( CURRENT == 3 )); then
                _values 'action' list show export prune remove
            fi
            ;;
        restore)
            _files -/
            ;;
        completion)
            _values 'shell' bash zsh fish
            ;;
    esac
}

if (( $+functions[compdef] )); then
    compdef _hop hop
fi
EOF
}

print_fish_completion() {
    cat << 'EOF'
complete -c hop -f -n "__fish_use_subcommand" -a create -d 'Create an SSH connection profile'
complete -c hop -f -n "__fish_use_subcommand" -a list -d 'List scripts and connect'
complete -c hop -f -n "__fish_use_subcommand" -a tmux -d 'Attach or create a remote tmux session'
complete -c hop -f -n "__fish_use_subcommand" -a screen -d 'Attach or create a remote screen session'
complete -c hop -f -n "__fish_use_subcommand" -a quick -d 'Connect once without saving a profile'
complete -c hop -f -n "__fish_use_subcommand" -a sftp -d 'Open an SFTP session over a profile'
complete -c hop -f -n "__fish_use_subcommand" -a scp -d 'Copy files over a profile'
complete -c hop -f -n "__fish_use_subcommand" -a forward -d 'List or manage saved port forwards'
complete -c hop -f -n "__fish_use_subcommand" -a run -d 'Run a command on a saved server'
complete -c hop -f -n "__fish_use_subcommand" -a key -d 'Manage, deploy, or verify SSH public-key authentication'
complete -c hop -f -n "__fish_use_subcommand" -a trust -d 'Show and manage host keys in known_hosts'
complete -c hop -f -n "__fish_use_subcommand" -a web -d 'Open the local HTML console'
complete -c hop -f -n "__fish_use_subcommand" -a tunnel -d 'Manage background port-forward tunnels'
complete -c hop -f -n "__fish_use_subcommand" -a batch -d 'Run one command on selected hosts'
complete -c hop -f -n "__fish_use_subcommand" -a bundle -d 'Export or import encrypted profile bundles'
complete -c hop -f -n "__fish_use_subcommand" -a clone -d 'Duplicate a profile and its credential'
complete -c hop -f -n "__fish_use_subcommand" -a show -d 'Show a connection profile and ssh command'
complete -c hop -f -n "__fish_use_subcommand" -a test -d 'Test a connection with a short remote command'
complete -c hop -f -n "__fish_use_subcommand" -a edit -d 'Edit a connection profile'
complete -c hop -f -n "__fish_use_subcommand" -a delete -d 'Delete a script and its stored credential'
complete -c hop -f -n "__fish_use_subcommand" -a comment -d 'Show or set a script description'
complete -c hop -f -n "__fish_use_subcommand" -a import -d 'Import OpenSSH client config hosts'
complete -c hop -f -n "__fish_use_subcommand" -a export -d 'Export profiles as OpenSSH config'
complete -c hop -f -n "__fish_use_subcommand" -a status -d 'Show server health dashboard'
complete -c hop -f -n "__fish_use_subcommand" -a monitor -d 'Open the live server monitor'
complete -c hop -f -n "__fish_use_subcommand" -a logs -d 'Browse session logs'
complete -c hop -f -n "__fish_use_subcommand" -a doctor -d 'Check environment and script health'
complete -c hop -f -n "__fish_use_subcommand" -a settings -d 'Show or update persistent settings'
complete -c hop -f -n "__fish_use_subcommand" -a ai -d 'Draft connections and diagnose hosts with AI'
complete -c hop -f -n "__fish_use_subcommand" -a backup -d 'Back up all scripts'
complete -c hop -f -n "__fish_use_subcommand" -a restore -d 'Restore from a backup'
complete -c hop -f -n "__fish_use_subcommand" -a help -d 'Show help'
complete -c hop -f -n "__fish_use_subcommand" -a version -d 'Show version'
complete -c hop -f -n "__fish_use_subcommand" -a completion -d 'Print shell completion script'

function __hop_script_names
    for file in $HOME/.ssh/scripts/ssh-*
        string replace 'ssh-' '' (string split '/' -- $file)[-1]
    end
end

function __hop_backup_dirs
    for dir in $HOME/.ssh/scripts_backup_*
        echo $dir
    end
end

complete -c hop -f -n "__fish_seen_subcommand_from edit vi nano delete rm del comment note status monitor show test tmux screen sftp forward forwards run key clone doctor" -a "(__hop_script_names)"
complete -c hop -f -n "__fish_seen_subcommand_from import" -a "(__fish_complete_path)"
complete -c hop -f -n "__fish_seen_subcommand_from settings; and test (count (commandline -opc)) -eq 2" -a "show set reset"
complete -c hop -f -n "__fish_seen_subcommand_from settings; and test (count (commandline -opc)) -eq 3; and test (commandline -opc)[3] = set" -a "status_parallel probe_timeout monitor_interval warn_pct crit_pct ai_provider ai_endpoint ai_model record_sessions log_retention_days log_max_mb alert_command"
complete -c hop -f -n "__fish_seen_subcommand_from logs; and test (count (commandline -opc)) -eq 2" -a "list show export prune remove"
complete -c hop -f -n "__fish_seen_subcommand_from ai; and test (count (commandline -opc)) -eq 2" -a "create plan diagnose explain status key"
complete -c hop -f -n "__fish_seen_subcommand_from ai; and test (count (commandline -opc)) -eq 3; and test (commandline -opc)[3] = key" -a "set clear status"
complete -c hop -f -n "__fish_seen_subcommand_from key; and test (count (commandline -opc)) -eq 2" -a "list deploy check"
complete -c hop -f -n "__fish_seen_subcommand_from trust; and test (count (commandline -opc)) -eq 2" -a "list show scan trust forget"
complete -c hop -f -n "__fish_seen_subcommand_from sftp; and test (count (commandline -opc)) -eq 2" -a "ls get put mkdir rmdir rm"
complete -c hop -f -n "__fish_seen_subcommand_from tunnel; and test (count (commandline -opc)) -eq 2" -a "list start stop restart status logs"
complete -c hop -f -n "__fish_seen_subcommand_from bundle; and test (count (commandline -opc)) -eq 2" -a "export import"
complete -c hop -f -n "__fish_seen_subcommand_from restore" -a "(__hop_backup_dirs)"
complete -c hop -f -n "__fish_seen_subcommand_from completion" -a "bash zsh fish"
EOF
}

completion_script() {
    if [[ "${1:-}" == "-h" || "${1:-}" == "--help" ]]; then
        show_completion_help
        return 0
    fi
    if [ $# -ne 1 ]; then
        die "Usage: hop completion <bash|zsh|fish>"
    fi
    case "$1" in
        bash) print_bash_completion ;;
        zsh) print_zsh_completion ;;
        fish) print_fish_completion ;;
        *) die "Unsupported shell: $1 (supported: bash, zsh, fish)" ;;
    esac
}
