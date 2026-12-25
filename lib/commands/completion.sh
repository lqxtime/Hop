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
    commands="create list ls edit vi nano delete rm del comment note status monitor doctor settings ai backup bak restore help version completion"

    if [ "$COMP_CWORD" -eq 1 ]; then
        COMPREPLY=($(compgen -W "$commands" -- "$cur"))
        return 0
    fi

    case "${COMP_WORDS[1]}" in
        settings)
            if [ "$COMP_CWORD" -eq 2 ]; then
                COMPREPLY=($(compgen -W "show set reset" -- "$cur"))
            elif [ "$COMP_CWORD" -eq 3 ] && [ "${COMP_WORDS[2]}" = "set" ]; then
                COMPREPLY=($(compgen -W "status_parallel probe_timeout monitor_interval warn_pct crit_pct ai_provider ai_endpoint ai_model" -- "$cur"))
            fi
            ;;
        ai)
            if [ "$COMP_CWORD" -eq 2 ]; then
                COMPREPLY=($(compgen -W "create plan diagnose status key" -- "$cur"))
            elif [ "$COMP_CWORD" -eq 3 ] && [ "${COMP_WORDS[2]}" = "diagnose" ]; then
                scripts=""
                for file in "$HOME"/.ssh/scripts/ssh-*; do
                    [ -f "$file" ] || continue
                    scripts="$scripts ${file##*/ssh-}"
                done
                COMPREPLY=($(compgen -W "$scripts" -- "$cur"))
            elif [ "$COMP_CWORD" -eq 3 ] && [ "${COMP_WORDS[2]}" = "key" ]; then
                COMPREPLY=($(compgen -W "set clear status" -- "$cur"))
            fi
            ;;
        edit | vi | nano | delete | rm | del | comment | note | status | monitor)
            if [[ "$cur" == -* ]]; then
                COMPREPLY=($(compgen -W "--help" -- "$cur"))
                return 0
            fi
            scripts=""
            for file in "$HOME"/.ssh/scripts/ssh-*; do
                [ -f "$file" ] || continue
                scripts="$scripts ${file##*/ssh-}"
            done
            COMPREPLY=($(compgen -W "$scripts" -- "$cur"))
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
        'create:Create an SSH connection script'
        'list:List scripts and connect'
        'edit:Edit a script'
        'delete:Delete a script and its stored credential'
        'comment:Show or set a script description'
        'status:Show server health dashboard'
        'monitor:Open the live server monitor'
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
        edit|vi|nano|delete|rm|del|comment|note|status|monitor)
            _hop_script_names
            ;;
        settings)
            if (( CURRENT == 3 )); then
                _values 'action' show set reset
            elif (( CURRENT == 4 )) && [[ "${words[3]}" == "set" ]]; then
                _values 'key' status_parallel probe_timeout monitor_interval warn_pct crit_pct ai_provider ai_endpoint ai_model
            fi
            ;;
        ai)
            if (( CURRENT == 3 )); then
                _values 'action' create plan diagnose status key
            elif (( CURRENT == 4 )) && [[ "${words[3]}" == "diagnose" ]]; then
                _hop_script_names
            elif (( CURRENT == 4 )) && [[ "${words[3]}" == "key" ]]; then
                _values 'action' set clear status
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
complete -c hop -f -n "__fish_use_subcommand" -a create -d 'Create an SSH connection script'
complete -c hop -f -n "__fish_use_subcommand" -a list -d 'List scripts and connect'
complete -c hop -f -n "__fish_use_subcommand" -a edit -d 'Edit a script'
complete -c hop -f -n "__fish_use_subcommand" -a delete -d 'Delete a script and its stored credential'
complete -c hop -f -n "__fish_use_subcommand" -a comment -d 'Show or set a script description'
complete -c hop -f -n "__fish_use_subcommand" -a status -d 'Show server health dashboard'
complete -c hop -f -n "__fish_use_subcommand" -a monitor -d 'Open the live server monitor'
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

complete -c hop -f -n "__fish_seen_subcommand_from edit vi nano delete rm del comment note status monitor" -a "(__hop_script_names)"
complete -c hop -f -n "__fish_seen_subcommand_from settings; and test (count (commandline -opc)) -eq 2" -a "show set reset"
complete -c hop -f -n "__fish_seen_subcommand_from settings; and test (count (commandline -opc)) -eq 3; and test (commandline -opc)[3] = set" -a "status_parallel probe_timeout monitor_interval warn_pct crit_pct ai_provider ai_endpoint ai_model"
complete -c hop -f -n "__fish_seen_subcommand_from ai; and test (count (commandline -opc)) -eq 2" -a "create plan diagnose status key"
complete -c hop -f -n "__fish_seen_subcommand_from ai; and test (count (commandline -opc)) -eq 3; and test (commandline -opc)[3] = key" -a "set clear status"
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
