#!/bin/bash
# hop - list command
# Lists ssh-* scripts numbered in the same order edit/delete use.
# On a terminal the list is an interactive connect picker.

set -euo pipefail

show_list_help() {
    cat << 'EOF'
Usage: hop list [--filter QUERY] [--sort MODE] [--group NAME] [--tag TAG] [--json]

List SSH connection scripts. On a terminal, select a script with the arrow
keys and press Enter to connect; type to filter, press Tab to pin/unpin
favorites, or press / to focus search. Number keys connect directly by original
index when not searching, and Esc returns.

Query tokens: plain text matches across name, host, user, port, proxy jump,
comment, group, and tags. Structured tokens include tag:NAME, group:NAME,
user:NAME, host:TEXT, port:N, proxy:TEXT, auth:MODE, and name:TEXT; all tokens
must match. With --filter QUERY, the picker preloads QUERY, or piped output
prints only matching rows.

Picker actions: Enter connects, Ctrl+K opens the full action palette, and
direct shortcuts remain: Ctrl+E edit, Ctrl+T test, Ctrl+F forwards, Ctrl+O
SFTP, Ctrl+L logs, Ctrl+Y copy ssh command. The action palette also runs
commands, clones profiles, checks or deploys keys, and opens tunnel controls.

Options:
      --filter QUERY   Show only scripts matching QUERY
      --sort MODE      Order by name, recent, or status (default: built-in)
      --group NAME     Only scripts in this group
      --tag TAG        Only scripts with this tag
      --json           Print machine-readable JSON (non-interactive)
  -h, --help           Show this help

When connecting interactively, record_sessions on (default) writes a
connection log and terminal transcript to the hop records directory; view them
with hop logs.
EOF
}

# Pause after an action that prints plain output so the picker does not
# immediately clear it.
list_pause() {
    local _unused=""
    printf 'Press Enter to return to the list...'
    IFS= read -r _unused || true
    printf '\n'
}

# Copy the generated ssh command to the system clipboard when a supported
# clipboard helper is available; always print the command.
list_copy_ssh_command() {
    local name=$1 script_file="${SCRIPTS_DIR}/ssh-${name}" cmd="" copied=0
    profile_load_from_script "$script_file"
    if ! profile_validate; then
        log_error "Invalid profile ssh-${name}: ${PROFILE_ERROR}"
        return 1
    fi
    cmd=$(profile_ssh_command)
    if [ "$HOP_OS" = "macos" ] && command -v pbcopy > /dev/null 2>&1; then
        if printf '%s' "$cmd" | pbcopy; then copied=1; fi
    elif [ "$HOP_OS" = "linux" ] && command -v wl-copy > /dev/null 2>&1; then
        if printf '%s' "$cmd" | wl-copy; then copied=1; fi
    elif [ "$HOP_OS" = "linux" ] && command -v xclip > /dev/null 2>&1; then
        if printf '%s' "$cmd" | xclip -selection clipboard; then copied=1; fi
    fi
    printf '%s\n' "$cmd"
    if [ "$copied" -eq 1 ]; then
        log_success "Copied ssh command for ${name} to the clipboard"
    else
        log_info "No clipboard helper available; command printed above"
    fi
}

# Open the session-log browser prefiltered to one profile.
list_open_logs_browser() {
    local name=$1 rc=0
    if ! record_parse_options list --server "$name"; then
        log_error "${RECORD_ERROR}"
        return 1
    fi
    if ! load_record_entries; then
        log_error "${RECORD_ERROR}"
        return 1
    fi
    record_build_filtered_indexes
    if [ "${#RECORD_IDS[@]}" -eq 0 ]; then
        RECORD_LIST_EMPTY_MESSAGE="No session logs yet"
    else
        RECORD_LIST_EMPTY_MESSAGE="No logs match the filter"
    fi
    if [ "$RECORD_FILTER_ACTIVE" -eq 1 ]; then
        RECORD_LIST_SUBTITLE="${#RECORD_LIST_INDEXES[@]} of ${#RECORD_IDS[@]} logs"
    fi
    record_browse || rc=$?
    return "$rc"
}

# Interactive list: connect directly, or run one picker action and return to
# the list. Only the connect action exits the process.
interactive_connect_list() {
    local initial_query=$PICKER_INIT_QUERY
    local sort_mode=${LIST_SORT_MODE:-}
    local name script_file action rc
    while true; do
        load_script_names
        PICKER_INIT_QUERY=$initial_query
        PICKER_ACTIONS_ENABLED=1
        PICKER_SORT_MODE=$sort_mode
        PICKER_ALLOW_EMPTY=1
        PICKER_SCREEN_TITLE="Connect"
        PICKER_EMPTY_MESSAGE="No servers yet · press ^K Actions for Quick connect or Add server"
        PICKER_ITEM_LABEL="servers"
        PICKER_ITEM_SINGULAR="server"
        if ! script_picker_run "Connect"; then
            return 0
        fi
        name=$PICKER_SELECTED_NAME
        action=$PICKER_ACTION
        rc=0
        if [ "$action" = "quick" ]; then
            menu_quick_flow || rc=$?
            if [ "$rc" -ne 0 ] && [ "$rc" -ne 2 ]; then
                log_warning "Quick connect failed (exit ${rc})"
            fi
            initial_query=""
            continue
        fi
        if [ "$action" = "add" ]; then
            menu_add_flow || rc=$?
            if [ "$rc" -ne 0 ] && [ "$rc" -ne 2 ]; then
                log_warning "Add server failed (exit ${rc})"
            fi
            initial_query=""
            continue
        fi
        script_file="${SCRIPTS_DIR}/ssh-${name}"
        if [ ! -x "$script_file" ]; then
            log_error "Script is not executable: ${script_file}"
            return 1
        fi
        case "$action" in
            connect)
                if ! prefs_record_recent "$name"; then
                    log_warning "Could not save recent connection: ${PREFS_ERROR}"
                fi
                rc=0
                connect_session "$name" || rc=$?
                exit "$rc"
                ;;
            edit)
                rc=0
                menu_edit_flow "$name" || rc=$?
                if [ "$rc" -eq 2 ]; then
                    rc=0
                fi
                ;;
            test)
                rc=0
                test_connection "$name" --timeout 10 || rc=$?
                list_pause
                ;;
            forward)
                rc=0
                forward_command "$name" || rc=$?
                list_pause
                ;;
            sftp)
                rc=0
                sftp_command "$name" || rc=$?
                ;;
            logs)
                rc=0
                list_open_logs_browser "$name" || rc=$?
                ;;
            copy)
                rc=0
                list_copy_ssh_command "$name" || rc=$?
                list_pause
                ;;
            run)
                visual_screen_header "Run command" "$name"
                printf 'Command to run on %s: ' "$name"
                local remote_command=""
                IFS= read -r remote_command || remote_command=""
                if [ -n "$remote_command" ]; then
                    rc=0
                    ( run_command "$name" -- "$remote_command" ) || rc=$?
                    list_pause
                fi
                ;;
            clone)
                visual_screen_header "Clone profile" "$name"
                printf 'New profile name: '
                local clone_name=""
                IFS= read -r clone_name || clone_name=""
                if [ -n "$clone_name" ]; then
                    rc=0
                    ( clone_command "$name" "$clone_name" ) || rc=$?
                    list_pause
                fi
                ;;
            key-check)
                visual_screen_header "Key check" "$name"
                printf 'Private key path (blank to use profile or agent): '
                local check_identity=""
                IFS= read -r check_identity || check_identity=""
                rc=0
                if [ -n "$check_identity" ]; then
                    ( key_command check "$name" --identity "$check_identity" ) || rc=$?
                else
                    ( key_command check "$name" ) || rc=$?
                fi
                list_pause
                ;;
            key-deploy)
                visual_screen_header "Key deploy" "$name"
                printf 'Public key path (blank to use the profile key .pub): '
                local deploy_identity=""
                IFS= read -r deploy_identity || deploy_identity=""
                rc=0
                if [ -n "$deploy_identity" ]; then
                    ( key_command deploy "$name" --identity "$deploy_identity" ) || rc=$?
                else
                    ( key_command deploy "$name" ) || rc=$?
                fi
                list_pause
                ;;
            tunnel)
                rc=0
                menu_tunnel_manager "$name" || rc=$?
                ;;
        esac
        if [ "$rc" -ne 0 ] && [ "$rc" -ne 2 ]; then
            log_warning "Action failed for ${name} (exit ${rc})"
        fi
        initial_query=""
    done
}

list_print_rows() {
    local total=$1
    shift
    local -a indexes=("$@")
    local i
    local name_width
    name_width=$(script_label_width)
    for i in ${indexes[@]+"${indexes[@]}"}; do
        local label="${SCRIPT_NAMES[$i]}"
        local summary
        summary=$(script_summary "${SCRIPTS_DIR}/ssh-${label}")
        printf '  %s%s%s %d. %-*s' "$CYAN" "$VISUAL_CARET" "$NC" "$((i + 1))" "$name_width" "$label"
        if [ -n "$summary" ]; then
            printf '  %s' "$summary"
        fi
        if status_cache_read "$label"; then
            printf '  %s[%s]%s' "$GRAY" "$STATUS_CACHE_LEVEL" "$NC"
        fi
        printf '\n'
    done
    echo ""
    echo -e "  ${GRAY}${ICON_LIST} Total: ${total} script(s)${NC}"
}

list_sort_indexes() {
    local mode=$1
    shift
    local -a input=("$@")
    local i name rank
    local -a recent=()
    local item
    if [ "$mode" = "recent" ]; then
        if prefs_load_recent; then
            recent=(${PREFS_RECENT[@]+"${PREFS_RECENT[@]}"})
        fi
        local -a ordered=()
        for item in ${recent[@]+"${recent[@]}"}; do
            for i in "${!input[@]}"; do
                [ -n "${input[$i]}" ] || continue
                if [ "${SCRIPT_NAMES[${input[$i]}]}" = "$item" ]; then
                    ordered+=("${input[$i]}")
                    input[$i]=""
                fi
            done
        done
        for i in "${!input[@]}"; do
            if [ -n "${input[$i]}" ]; then
                ordered+=("${input[$i]}")
            fi
        done
        printf '%s\n' "${ordered[@]+"${ordered[@]}"}"
        return 0
    fi
    if [ "$mode" = "status" ]; then
        local -a ranks=()
        for i in "${!input[@]}"; do
            name=${SCRIPT_NAMES[${input[$i]}]}
            if status_cache_read "$name"; then
                case "$STATUS_CACHE_LEVEL" in
                    critical) rank=0 ;;
                    offline) rank=1 ;;
                    warning) rank=2 ;;
                    ok) rank=3 ;;
                    *) rank=4 ;;
                esac
            else
                rank=4
            fi
            ranks[$i]=$rank
        done
        local count=${#input[@]} n=0 best best_pos
        while [ "$n" -lt "$count" ]; do
            best_pos=-1
            best=99
            for i in "${!input[@]}"; do
                [ -n "${input[$i]}" ] || continue
                if [ "${ranks[$i]}" -lt "$best" ]; then
                    best=${ranks[$i]}
                    best_pos=$i
                elif [ "${ranks[$i]}" -eq "$best" ] && [ "$best_pos" -ge 0 ]; then
                    if [[ "${SCRIPT_NAMES[${input[$i]}]}" < "${SCRIPT_NAMES[${input[$best_pos]}]}" ]]; then
                        best_pos=$i
                    fi
                fi
            done
            [ "$best_pos" -ge 0 ] || break
            printf '%s\n' "${input[$best_pos]}"
            input[$best_pos]=""
            n=$((n + 1))
        done
        return 0
    fi
    printf '%s\n' "${input[@]+"${input[@]}"}"
}

list_print_json() {
    local filter=$1
    local i name script_file first=1
    local status_level="unknown" health="null" updated="null"
    printf '['
    for i in "${!SCRIPT_NAMES[@]}"; do
        name=${SCRIPT_NAMES[$i]}
        script_file="${SCRIPTS_DIR}/ssh-${name}"
        if [ -n "$filter" ]; then
            if ! script_matches_filter "$script_file" "$name" "$filter"; then
                continue
            fi
        fi
        profile_load_from_script "$script_file"
        status_level="unknown"
        health="null"
        updated="null"
        if status_cache_read "$name"; then
            status_level=$STATUS_CACHE_LEVEL
            health=${STATUS_CACHE_SCORE:-null}
            updated=${STATUS_CACHE_TS:-null}
        fi
        if [ "$first" -eq 0 ]; then printf ','; fi
        first=0
        printf '{"index":%d,"name":"%s","user":"%s","host":"%s","port":%s,"auth":"%s","identity":"%s","certificate":"%s","proxy_jump":"%s","connect_timeout":"%s","keepalive":"%s","compression":"%s","agent_forward":"%s","group":"%s","tags":"%s","comment":"%s","status":"%s","health":%s,"status_updated_at":%s}' \
            "$((i + 1))" \
            "$(status_json_escape "$name")" \
            "$(status_json_escape "$PROFILE_USER")" \
            "$(status_json_escape "$PROFILE_HOST")" \
            "${PROFILE_PORT:-22}" \
            "$(status_json_escape "$PROFILE_AUTH")" \
            "$(status_json_escape "$PROFILE_IDENTITY")" \
            "$(status_json_escape "$PROFILE_CERTIFICATE")" \
            "$(status_json_escape "$PROFILE_PROXY_JUMP")" \
            "$(status_json_escape "$PROFILE_CONNECT_TIMEOUT")" \
            "$(status_json_escape "$PROFILE_KEEPALIVE")" \
            "$(status_json_escape "$PROFILE_COMPRESSION")" \
            "$(status_json_escape "$PROFILE_AGENT_FORWARD")" \
            "$(status_json_escape "$PROFILE_GROUP")" \
            "$(status_json_escape "$PROFILE_TAGS")" \
            "$(status_json_escape "$PROFILE_COMMENT")" \
            "$(status_json_escape "$status_level")" "$health" "$updated"
    done
    printf ']\n'
}

list_scripts() {
    local filter="" have_filter=0 sort_mode="" group_filter="" tag_filter="" json=0 arg
    while [ $# -gt 0 ]; do
        arg=$1
        case "$arg" in
            -h | --help)
                show_list_help
                return 0
                ;;
            --filter)
                [ $# -ge 2 ] || die "--filter requires a query (run 'hop list --help')"
                have_filter=1
                filter=$2
                shift
                ;;
            --filter=*)
                have_filter=1
                filter=${arg#--filter=}
                ;;
            --sort)
                [ $# -ge 2 ] || die "--sort requires name, recent, or status (run 'hop list --help')"
                sort_mode=$2
                shift
                ;;
            --sort=*)
                sort_mode=${arg#--sort=}
                ;;
            --group)
                [ $# -ge 2 ] || die "--group requires a value (run 'hop list --help')"
                group_filter=$2
                shift
                ;;
            --group=*)
                group_filter=${arg#--group=}
                ;;
            --tag)
                [ $# -ge 2 ] || die "--tag requires a value (run 'hop list --help')"
                tag_filter=$2
                shift
                ;;
            --tag=*)
                tag_filter=${arg#--tag=}
                ;;
            --json)
                json=1
                ;;
            -*)
                die "Unknown option for list: ${arg} (run 'hop list --help')"
                ;;
            *)
                die "list takes no positional arguments: ${arg} (run 'hop list --help')"
                ;;
        esac
        shift
    done
    if [ "$have_filter" -eq 1 ] && [ -z "$filter" ]; then
        die "--filter requires a non-empty query"
    fi
    case "$sort_mode" in
        '' | name | recent | status) ;;
        *) die "Invalid --sort mode: ${sort_mode} (use name, recent, or status)" ;;
    esac
    if [ -n "$group_filter" ] && [[ "$group_filter" == *[[:space:]]* ]]; then
        die "--group must not contain whitespace"
    fi
    if [ -n "$tag_filter" ] && [[ "$tag_filter" == *[[:space:]]* ]]; then
        die "--tag must not contain whitespace"
    fi
    if [ -n "$group_filter" ]; then
        filter="${filter:+${filter} }group:${group_filter}"
        have_filter=1
    fi
    if [ -n "$tag_filter" ]; then
        filter="${filter:+${filter} }tag:${tag_filter}"
        have_filter=1
    fi
    [ -d "$SCRIPTS_DIR" ] || die "Scripts directory not found: ${SCRIPTS_DIR}"

    load_script_names

    if [ "$json" -eq 0 ] && [[ -t 0 && -t 1 ]]; then
        PICKER_INIT_QUERY=$filter
        LIST_SORT_MODE=$sort_mode
        interactive_connect_list
        return 0
    fi

    if [ "${#SCRIPT_NAMES[@]}" -eq 0 ]; then
        echo ""
        log_info "SSH Scripts (0)"
        echo ""
        echo -e "  ${GRAY}${ICON_EMPTY} No ssh-* scripts in ${SCRIPTS_DIR}${NC}"
        echo ""
        return 0
    fi

    if [ "$json" -eq 1 ]; then
        list_print_json "$filter"
        return 0
    fi

    local -a matched=()
    local i
    for i in "${!SCRIPT_NAMES[@]}"; do
        if [ -n "$filter" ]; then
            if ! script_matches_filter "${SCRIPTS_DIR}/ssh-${SCRIPT_NAMES[$i]}" "${SCRIPT_NAMES[$i]}" "$filter"; then
                continue
            fi
        fi
        matched+=("$i")
    done
    if [ -n "$sort_mode" ] && [ "${#matched[@]}" -gt 0 ]; then
        local sorted_output
        sorted_output=$(list_sort_indexes "$sort_mode" ${matched[@]+"${matched[@]}"})
        matched=()
        while IFS= read -r i; do
            [ -n "$i" ] || continue
            matched+=("$i")
        done <<< "$sorted_output"
    fi

    echo ""
    if [ -n "$filter" ]; then
        log_info "SSH Scripts (${#matched[@]} of ${#SCRIPT_NAMES[@]})"
    else
        log_info "SSH Scripts (${#SCRIPT_NAMES[@]})"
    fi
    echo ""

    if [ "${#matched[@]}" -eq 0 ]; then
        printf '  %s%s No scripts match "%s"%s\n' "$GRAY" "$ICON_EMPTY" "$filter" "$NC"
        echo ""
        return 0
    fi

    list_print_rows "${#matched[@]}" ${matched[@]+"${matched[@]}"}
}
