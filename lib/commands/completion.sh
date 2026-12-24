#!/bin/bash
# Hopper - completion command
# Prints shell completion scripts for bash, zsh and fish.

set -euo pipefail

show_completion_help() {
    cat << 'EOF'
用法: hop completion <bash|zsh|fish>

输出对应 shell 的补全脚本。

zsh:  echo 'eval "$(hop completion zsh)"' >> ~/.zshrc
bash: echo 'eval "$(hop completion bash)"' >> ~/.bashrc
fish: hop completion fish > ~/.config/fish/completions/hop.fish

选项:
  -h, --help       显示帮助信息
EOF
}

print_bash_completion() {
    cat << 'EOF'
_hop_completion() {
    local cur commands scripts file name
    cur="${COMP_WORDS[COMP_CWORD]}"
    commands="create list ls show cat edit vi nano delete rm del backup bak restore help version completion"

    if [ "$COMP_CWORD" -eq 1 ]; then
        COMPREPLY=($(compgen -W "$commands" -- "$cur"))
        return 0
    fi

    case "${COMP_WORDS[1]}" in
        show | cat | edit | vi | nano | delete | rm | del)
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
        'create:创建 SSH 连接脚本'
        'list:列出所有脚本'
        'show:查看脚本内容'
        'edit:编辑脚本'
        'delete:删除脚本及钥匙串凭据'
        'backup:备份所有脚本'
        'restore:从备份恢复'
        'help:显示帮助'
        'version:显示版本'
        'completion:输出补全脚本'
    )

    if (( CURRENT == 2 )); then
        _describe 'command' commands
        return
    fi

    case "${words[2]}" in
        show|cat|edit|vi|nano|delete|rm|del)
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
complete -c hop -f -n "__fish_use_subcommand" -a create -d '创建 SSH 连接脚本'
complete -c hop -f -n "__fish_use_subcommand" -a list -d '列出所有脚本'
complete -c hop -f -n "__fish_use_subcommand" -a show -d '查看脚本内容'
complete -c hop -f -n "__fish_use_subcommand" -a edit -d '编辑脚本'
complete -c hop -f -n "__fish_use_subcommand" -a delete -d '删除脚本及钥匙串凭据'
complete -c hop -f -n "__fish_use_subcommand" -a backup -d '备份所有脚本'
complete -c hop -f -n "__fish_use_subcommand" -a restore -d '从备份恢复'
complete -c hop -f -n "__fish_use_subcommand" -a help -d '显示帮助'
complete -c hop -f -n "__fish_use_subcommand" -a version -d '显示版本'
complete -c hop -f -n "__fish_use_subcommand" -a completion -d '输出补全脚本'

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

complete -c hop -f -n "__fish_seen_subcommand_from show cat edit vi nano delete rm del" -a "(__hop_script_names)"
complete -c hop -f -n "__fish_seen_subcommand_from show cat" -l reveal -d '显示原始内容'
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
        die "用法: hop completion <bash|zsh|fish>"
    fi
    case "$1" in
        bash) print_bash_completion ;;
        zsh) print_zsh_completion ;;
        fish) print_fish_completion ;;
        *) die "不支持的 shell: $1（仅支持 bash / zsh / fish）" ;;
    esac
}
