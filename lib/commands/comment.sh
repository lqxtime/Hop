#!/bin/bash
# hop - comment command
# Shows or updates the description stored as `# hop-comment: <text>` in a script.

set -euo pipefail

show_comment_help() {
    cat << 'EOF'
Usage: hop comment <index|name> [text]
       hop comment <index|name> --clear

Show or set the description displayed next to a script's host in pickers.
Use --clear (or an empty text) to remove the description.

Options:
  -h, --help       Show this help
EOF
}

comment_script() {
    if [[ "${1:-}" == "-h" || "${1:-}" == "--help" ]]; then
        show_comment_help
        return 0
    fi
    if [ $# -lt 1 ] || [ $# -gt 2 ]; then
        die "Usage: hop comment <index|name> [text]"
    fi

    resolve_script "$1"
    local name=$RESOLVED_NAME
    local script_file="${SCRIPTS_DIR}/ssh-${name}"

    if [ $# -eq 1 ]; then
        load_script_metadata "$script_file"
        if [ -n "$SCRIPT_NOTE" ]; then
            echo "$SCRIPT_NOTE"
        else
            echo "No comment set for ssh-${name}"
        fi
        return 0
    fi

    local comment=$2
    if [ "$comment" = "--clear" ]; then
        comment=""
    fi
    if [[ "$comment" == *$'\n'* || "$comment" == *$'\r'* ]]; then
        die "Comment must be a single line"
    fi

    local tmp_file=''
    if ! tmp_file=$(mktemp "${SCRIPTS_DIR}/.ssh-${name}.comment.XXXXXX"); then
        die "Failed to create a temp file in ${SCRIPTS_DIR}"
    fi
    HOP_TEMP_FILES+=("$tmp_file")

    if ! HOP_COMMENT="$comment" awk '
        BEGIN { inserted = 0; comment = ENVIRON["HOP_COMMENT"] }
        /^# hop-comment: / { next }
        NR == 1 && /^#!/ {
            print
            if (comment != "") {
                print "# hop-comment: " comment
                inserted = 1
            }
            next
        }
        {
            if (!inserted && comment != "" && NR == 1) {
                print "# hop-comment: " comment
                inserted = 1
            }
            print
        }
        END {
            if (!inserted && comment != "") {
                print "# hop-comment: " comment
            }
        }
    ' "$script_file" > "$tmp_file"; then
        rm -f -- "$tmp_file"
        die "Failed to update comment in ${script_file}"
    fi

    if ! chmod 700 "$tmp_file"; then
        rm -f -- "$tmp_file"
        die "Failed to set script permissions: ${tmp_file}"
    fi
    if ! mv -f -- "$tmp_file" "$script_file"; then
        rm -f -- "$tmp_file"
        die "Failed to install script: ${script_file}"
    fi

    if [ -n "$comment" ]; then
        log_success "Comment for ssh-${name}: ${comment}"
    else
        log_success "Cleared comment for ssh-${name}"
    fi
}
