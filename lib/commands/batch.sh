#!/bin/bash
# hop - batch command execution
# Runs one remote command sequentially on an explicitly selected set of saved
# hosts, with dry-run and confirmation before any mutation.

set -euo pipefail

show_batch_help() {
    cat << 'EOF'
Usage: hop batch <selector> [options] -- <command...>

Run one remote shell command sequentially on an explicitly selected set of
profiles. Selection is required: use --hosts, --all, --filter, --group, --tag,
or positional host names before '--'. Exactly one selector is allowed.
Without --yes, an interactive confirmation lists every host before running.
Each host uses strict host-key checking and never accepts new keys.

Selectors:
      --hosts A,B,C    Comma-separated profile names or indices
      --all            Every saved profile
      --filter QUERY   Profiles matching the structured filter syntax
      --group NAME     Profiles in group NAME
      --tag TAG        Profiles with tag TAG
      (positional)     One or more profile names or indices before '--'

Options:
      --timeout N          Per-host command timeout in seconds (default: 30, 1-86400)
      --dry-run            Print selected hosts and command without connecting
      --yes                Skip the confirmation prompt
      --continue-on-error  Keep going after a host fails (default: stop)
  -h, --help               Show this help

Examples:
  hop batch --hosts web,db -- uptime
  hop batch web db -- df -h
  hop batch --group prod --dry-run -- systemctl restart nginx
  hop batch --filter 'tag:gpu' --yes -- nvidia-smi -L
EOF
}

batch_target_label() {
    local name=$1 file="${SCRIPTS_DIR}/ssh-${name}" target port
    profile_load_from_script "$file"
    target="${PROFILE_USER}@${PROFILE_HOST}"
    port=$PROFILE_PORT
    if [ "$port" != "22" ]; then
        target="${target}:${port}"
    fi
    printf '%s' "$target"
}

batch_add_name() {
    local input=$1 name
    resolve_script "$input"
    name=$RESOLVED_NAME
    local existing
    for existing in ${BATCH_NAMES[@]+"${BATCH_NAMES[@]}"}; do
        if [ "$existing" = "$name" ]; then
            die "Duplicate host in batch selection: ${name}"
        fi
    done
    BATCH_NAMES+=("$name")
}

batch_command() {
    local hosts_arg="" all=0 filter_arg="" group_arg="" tag_arg=""
    local timeout=30 dry_run=0 yes=0 continue_on_error=0
    local -a positional=() command_args=()
    local arg saw_separator=0
    BATCH_NAMES=()

    while [ $# -gt 0 ]; do
        arg=$1
        if [ "$saw_separator" -eq 1 ]; then
            command_args+=("$arg")
            shift
            continue
        fi
        case "$arg" in
            -h | --help)
                show_batch_help
                return 0
                ;;
            --)
                saw_separator=1
                ;;
            --hosts)
                [ $# -ge 2 ] || die "--hosts requires a comma-separated list"
                hosts_arg=$2
                shift
                ;;
            --hosts=*)
                hosts_arg=${arg#--hosts=}
                ;;
            --all)
                all=1
                ;;
            --filter)
                [ $# -ge 2 ] || die "--filter requires a query"
                filter_arg=$2
                shift
                ;;
            --filter=*)
                filter_arg=${arg#--filter=}
                ;;
            --group)
                [ $# -ge 2 ] || die "--group requires a value"
                group_arg=$2
                shift
                ;;
            --group=*)
                group_arg=${arg#--group=}
                ;;
            --tag)
                [ $# -ge 2 ] || die "--tag requires a value"
                tag_arg=$2
                shift
                ;;
            --tag=*)
                tag_arg=${arg#--tag=}
                ;;
            --timeout)
                [ $# -ge 2 ] || die "--timeout requires a value"
                timeout=$2
                shift
                ;;
            --timeout=*)
                timeout=${arg#--timeout=}
                ;;
            --dry-run)
                dry_run=1
                ;;
            -y | --yes)
                yes=1
                ;;
            --continue-on-error)
                continue_on_error=1
                ;;
            -*)
                die "Unknown option for batch: ${arg} (run 'hop batch --help')"
                ;;
            *)
                positional+=("$arg")
                ;;
        esac
        shift
    done

    if [ "$saw_separator" -eq 0 ]; then
        die "hop batch requires '--' before the remote command (run 'hop batch --help')"
    fi
    if [ "${#command_args[@]}" -eq 0 ]; then
        die "hop batch requires a remote command after '--'"
    fi
    if [[ ! "$timeout" =~ ^[0-9]+$ ]] || [ "${#timeout}" -gt 5 ] ||
        [ "$((10#$timeout))" -lt 1 ] || [ "$((10#$timeout))" -gt 86400 ]; then
        die "Invalid timeout: ${timeout} (expected 1-86400 seconds)"
    fi
    timeout=$((10#$timeout))

    local selector_count=0
    [ -n "$hosts_arg" ] && selector_count=$((selector_count + 1))
    [ "$all" -eq 1 ] && selector_count=$((selector_count + 1))
    [ -n "$filter_arg" ] && selector_count=$((selector_count + 1))
    [ -n "$group_arg" ] && selector_count=$((selector_count + 1))
    [ -n "$tag_arg" ] && selector_count=$((selector_count + 1))
    [ "${#positional[@]}" -gt 0 ] && selector_count=$((selector_count + 1))
    if [ "$selector_count" -eq 0 ]; then
        die "hop batch requires an explicit selector (--hosts, --all, --filter, --group, --tag, or host names)"
    fi
    if [ "$selector_count" -gt 1 ]; then
        die "Choose exactly one batch selector, not several"
    fi

    local i name item
    if [ -n "$hosts_arg" ]; then
        local -a host_items=()
        local rest=$hosts_arg
        while true; do
            item=${rest%%,*}
            if [ -z "$item" ]; then
                die "--hosts contains an empty entry"
            fi
            host_items+=("$item")
            if [ "$item" = "$rest" ]; then
                break
            fi
            rest=${rest#*,}
        done
        for item in "${host_items[@]}"; do
            batch_add_name "$item"
        done
    elif [ "$all" -eq 1 ]; then
        load_script_names
        if [ "${#SCRIPT_NAMES[@]}" -eq 0 ]; then
            die "No saved profiles to select"
        fi
        for name in "${SCRIPT_NAMES[@]}"; do
            BATCH_NAMES+=("$name")
        done
    elif [ -n "$filter_arg" ] || [ -n "$group_arg" ] || [ -n "$tag_arg" ]; then
        local query=$filter_arg
        if [ -n "$group_arg" ]; then
            if [[ "$group_arg" == *[[:space:]]* ]]; then
                die "--group must not contain whitespace"
            fi
            query="${query:+${query} }group:${group_arg}"
        fi
        if [ -n "$tag_arg" ]; then
            if [[ "$tag_arg" == *[[:space:]]* ]]; then
                die "--tag must not contain whitespace"
            fi
            query="${query:+${query} }tag:${tag_arg}"
        fi
        load_script_names
        for name in ${SCRIPT_NAMES[@]+"${SCRIPT_NAMES[@]}"}; do
            if script_matches_filter "${SCRIPTS_DIR}/ssh-${name}" "$name" "$query"; then
                BATCH_NAMES+=("$name")
            fi
        done
        if [ "${#BATCH_NAMES[@]}" -eq 0 ]; then
            die "No profiles match the batch selection"
        fi
    else
        for item in "${positional[@]}"; do
            batch_add_name "$item"
        done
    fi

    local command="" part
    for part in "${command_args[@]}"; do
        command="${command:+${command} }${part}"
    done

    local total=${#BATCH_NAMES[@]}
    if [ "$dry_run" -eq 1 ]; then
        printf 'Dry run: %d host(s), command: %s\n' "$total" "$command"
        for name in "${BATCH_NAMES[@]}"; do
            printf '  %-20s %s\n' "$name" "$(batch_target_label "$name")"
        done
        return 0
    fi

    if [ "$yes" -ne 1 ]; then
        if [ ! -t 0 ]; then
            die "Confirmation required: pass --yes to run on ${total} host(s) in a non-interactive run"
        fi
        printf 'Run on %d host(s):\n' "$total"
        for name in "${BATCH_NAMES[@]}"; do
            printf '  %-20s %s\n' "$name" "$(batch_target_label "$name")"
        done
        printf 'Command: %s\n' "$command"
        printf 'This executes the command on every listed host. Proceed? (y/N): '
        local confirm=""
        if ! IFS= read -r confirm; then
            confirm=""
        fi
        case "$confirm" in
            y | Y) ;;
            *)
                echo "Cancelled"
                return 0
                ;;
        esac
    fi

    local succeeded=0 failed=0 skipped=0 rc stopped=0
    for name in "${BATCH_NAMES[@]}"; do
        if [ "$stopped" -eq 1 ]; then
            skipped=$((skipped + 1))
            continue
        fi
        printf '\n==> %s (%s) <==\n' "$name" "$(batch_target_label "$name")"
        rc=0
        remote_exec "$name" "$command" "$timeout" || rc=$?
        if [ "$rc" -eq 0 ]; then
            succeeded=$((succeeded + 1))
        else
            failed=$((failed + 1))
            log_error "Command failed on ${name} (exit ${rc})"
            if [ "$continue_on_error" -ne 1 ]; then
                stopped=1
            fi
        fi
    done

    printf '\nBatch summary: %d succeeded, %d failed, %d skipped\n' "$succeeded" "$failed" "$skipped"
    if [ "$failed" -gt 0 ]; then
        return 1
    fi
    return 0
}
