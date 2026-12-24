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
    commands="create list ls show cat edit vi nano delete rm del comment note backup bak restore help version completion"

    if [ "$COMP_CWORD" -eq 1 ]; then
        COMPREPLY=($(compgen -W "$commands" -- "$cur"))
        return 0
    fi

    case "${COMP_WORDS[1]}" in
        show | cat | edit | vi | nano | delete | rm | del | comment | note)
            if [[ "$cur" == -* ]]; then
                COMPREPLY=($(compgen -W "--reveal --help" -- "$cur"))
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
        'show:Show script content'
        'edit:Edit a script'
        'delete:Delete a script and its stored credential'
        'comment:Show or set a script description'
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
        show|cat|edit|vi|nano|delete|rm|del|comment|note)
            _hop_script_names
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
complete -c hop -f -n "__fish_use_subcommand" -a show -d 'Show script content'
complete -c hop -f -n "__fish_use_subcommand" -a edit -d 'Edit a script'
complete -c hop -f -n "__fish_use_subcommand" -a delete -d 'Delete a script and its stored credential'
complete -c hop -f -n "__fish_use_subcommand" -a comment -d 'Show or set a script description'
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

complete -c hop -f -n "__fish_seen_subcommand_from show cat edit vi nano delete rm del comment note" -a "(__hop_script_names)"
complete -c hop -f -n "__fish_seen_subcommand_from show cat" -l reveal -d 'Show raw content without masking'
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
