#!/bin/bash
# hop - AI error explanation
# Builds a bounded, readable failure context from a session log or a failed
# connection test, shows it to the user for confirmation, then asks the
# configured AI provider to explain the likely cause.

set -euo pipefail

AI_EXPLAIN_CONTEXT=""
AI_EXPLAIN_LABEL=""
AI_EXPLAIN_LINES=()

# Append at most max_lines lines from stdin, trimming long lines to max_chars
# and removing control characters so the payload is predictable and bounded.
ai_explain_append_output() {
    local max_lines=$1 max_chars=$2
    local line count=0 trimmed
    while IFS= read -r line || [ -n "$line" ]; do
        if [ "$count" -ge "$max_lines" ]; then
            AI_EXPLAIN_LINES+=("... (output truncated after ${max_lines} lines)")
            break
        fi
        line=${line%$'\r'}
        line=$(printf '%s' "$line" | tr -d '\000-\010\013\014\016-\037\177')
        if [ "${#line}" -gt "$max_chars" ]; then
            line="${line:0:$max_chars}..."
        fi
        AI_EXPLAIN_LINES+=("$line")
        count=$((count + 1))
    done
}

ai_explain_build_log_context() {
    local input=$1 id dir log terminal rendered rc=0
    if ! load_record_entries; then
        die "$RECORD_ERROR"
    fi
    if ! record_resolve_input "$input"; then
        die "$RECORD_ERROR"
    fi
    id=$RECORD_RESOLVED_ID
    dir="${HOP_RECORDS_DIR}/${id}"
    log="${dir}/connection.log"
    terminal="${dir}/terminal.log"
    if [ ! -f "$terminal" ] || [ ! -r "$terminal" ]; then
        die "Session log terminal transcript not readable: ${terminal}"
    fi
    if ! command -v python3 > /dev/null 2>&1; then
        die "python3 is required to render session log content"
    fi

    AI_EXPLAIN_LINES=()
    AI_EXPLAIN_LINES+=("Session log context (hop)")
    AI_EXPLAIN_LINES+=("Connection metadata:")
    local line
    while IFS= read -r line || [ -n "$line" ]; do
        line=${line%$'\r'}
        case "$line" in
            '' | '#'*) continue ;;
        esac
        AI_EXPLAIN_LINES+=("  ${line}")
    done < "$log"
    AI_EXPLAIN_LINES+=("")
    AI_EXPLAIN_LINES+=("Terminal output (tail):")

    rendered=$(python3 "$HOP_LIB_DIR/core/record_text.py" "$terminal" 120 2> /dev/null) || rc=$?
    if [ "$rc" -ne 0 ]; then
        die "Failed to render terminal transcript for log ${id}"
    fi
    ai_explain_append_output 100 200 <<< "$rendered"
    AI_EXPLAIN_CONTEXT=$(printf '%s\n' "${AI_EXPLAIN_LINES[@]}")
    AI_EXPLAIN_LABEL="log ${id} (${RECORD_ENTRY_NAME})"
}

ai_explain_build_test_context() {
    local target=$1 timeout=$2 name rc=0 work output err_file
    resolve_script "$target"
    name=$RESOLVED_NAME
    local script_file="${SCRIPTS_DIR}/ssh-${name}"
    profile_load_from_script "$script_file"
    if ! profile_validate; then
        die "Invalid profile ${name}: ${PROFILE_ERROR}"
    fi
    work=$(mktemp -d "${TMPDIR:-/tmp}/hop-ai-explain.XXXXXX") || die "Failed to create work directory"
    HOP_TEMP_DIRS+=("$work")
    err_file="${work}/err"

    AI_EXPLAIN_LINES=()
    AI_EXPLAIN_LINES+=("Failed connection test context (hop)")
    AI_EXPLAIN_LINES+=("Server: ${name}")
    AI_EXPLAIN_LINES+=("Target: ${PROFILE_USER}@${PROFILE_HOST}:${PROFILE_PORT}")
    AI_EXPLAIN_LINES+=("Auth mode: ${PROFILE_AUTH}")
    if [ -n "$PROFILE_PROXY_JUMP" ]; then
        AI_EXPLAIN_LINES+=("ProxyJump: ${PROFILE_PROXY_JUMP}")
    fi
    if [ -n "$PROFILE_CONNECT_TIMEOUT" ]; then
        AI_EXPLAIN_LINES+=("ConnectTimeout profile setting: ${PROFILE_CONNECT_TIMEOUT}")
    fi
    AI_EXPLAIN_LINES+=("Test command: true (non-interactive, strict host-key checking)")
    AI_EXPLAIN_LINES+=("Timeout: ${timeout}s")

    output=$(remote_exec "$name" "true" "$timeout" 2> "$err_file") || rc=$?
    if [ "$rc" -eq 0 ]; then
        AI_EXPLAIN_CONTEXT=""
        AI_EXPLAIN_LABEL="${name}"
        return 2
    fi
    local detail=""
    detail=$(status_error_message "$rc" "$name" "$work")
    AI_EXPLAIN_LINES+=("Exit status: ${rc}")
    AI_EXPLAIN_LINES+=("Classification: ${detail}")
    AI_EXPLAIN_LINES+=("")
    AI_EXPLAIN_LINES+=("Captured client output (tail):")
    if [ -n "$output" ] || [ -s "$err_file" ]; then
        local combined="${work}/combined"
        {
            printf '%s\n' "$output"
            if [ -s "$err_file" ]; then
                cat "$err_file"
            fi
        } > "$combined"
        ai_explain_append_output 80 200 < "$combined"
    else
        AI_EXPLAIN_LINES+=("(no client output captured)")
    fi
    AI_EXPLAIN_CONTEXT=$(printf '%s\n' "${AI_EXPLAIN_LINES[@]}")
    AI_EXPLAIN_LABEL="${name}"
    return 1
}

ai_explain_command() {
    local mode="" arg="" yes=0 dry_run=0 timeout=10 target_arg="" arg_count=0
    local value arg_mode=""
    while [ $# -gt 0 ]; do
        arg=$1
        case "$arg" in
            -h | --help)
                show_ai_help
                return 0
                ;;
            --yes)
                yes=1
                ;;
            --dry-run)
                dry_run=1
                ;;
            --log)
                [ $# -ge 2 ] || die "--log requires a log id or index"
                mode="log"
                target_arg=$2
                shift
                ;;
            --log=*)
                mode="log"
                target_arg=${arg#--log=}
                ;;
            --test)
                [ $# -ge 2 ] || die "--test requires a profile name or index"
                mode="test"
                target_arg=$2
                shift
                ;;
            --test=*)
                mode="test"
                target_arg=${arg#--test=}
                ;;
            --timeout)
                [ $# -ge 2 ] || die "--timeout requires a value"
                timeout=$2
                shift
                ;;
            --timeout=*)
                timeout=${arg#--timeout=}
                ;;
            -*)
                die "Unknown option for ai explain: ${arg} (run 'hop ai --help')"
                ;;
            *)
                arg_count=$((arg_count + 1))
                if [ -z "$mode" ]; then
                    mode="log"
                    target_arg=$arg
                else
                    die "Usage: hop ai explain (--log <id|index> | --test <name|index>) [--yes] [--dry-run]"
                fi
                ;;
        esac
        shift
    done
    if [ -z "$mode" ] || [ -z "$target_arg" ]; then
        die "Usage: hop ai explain (--log <id|index> | --test <name|index>) [--yes] [--dry-run]"
    fi
    if [[ ! "$timeout" =~ ^[0-9]+$ ]] || [ "${#timeout}" -gt 3 ] ||
        [ "$((10#$timeout))" -lt 1 ] || [ "$((10#$timeout))" -gt 120 ]; then
        die "Invalid timeout: ${timeout} (expected 1-120 seconds)"
    fi
    timeout=$((10#$timeout))

    AI_EXPLAIN_CONTEXT=""
    AI_EXPLAIN_LINES=()
    if [ "$mode" = "log" ]; then
        ai_explain_build_log_context "$target_arg"
    else
        local rc=0
        ai_explain_build_test_context "$target_arg" "$timeout" || rc=$?
        if [ "$rc" -eq 2 ]; then
            log_success "Connection test succeeded; no failure to explain for ${AI_EXPLAIN_LABEL}"
            return 0
        fi
    fi
    if [ -z "$AI_EXPLAIN_CONTEXT" ]; then
        die "Could not build error context for AI explanation"
    fi

    if [ "$dry_run" -eq 1 ]; then
        printf 'Context that would be sent to the AI provider (%s):\n\n' "$AI_EXPLAIN_LABEL"
        printf '%s\n' "${AI_EXPLAIN_LINES[@]}"
        return 0
    fi

    if [ "$yes" -ne 1 ]; then
        if [ ! -t 0 ]; then
            die "Confirmation required: pass --yes to send error context to the AI provider in a non-interactive run"
        fi
        printf 'Context to send to the AI provider (%s):\n\n' "$AI_EXPLAIN_LABEL"
        printf '%s\n' "${AI_EXPLAIN_LINES[@]}"
        printf '\nSend this context to the configured AI provider? (y/N): '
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

    local output_file
    output_file=$(mktemp "${TMPDIR:-/tmp}/hop-ai-explain.XXXXXX") || die "Failed to create temporary AI output file"
    HOP_TEMP_FILES+=("$output_file")
    if ! ai_call_helper explain "$AI_EXPLAIN_CONTEXT" "$output_file"; then
        die "$AI_ERROR"
    fi
    if [ ! -s "$output_file" ]; then
        die "AI helper did not write an explanation"
    fi
    local text
    text=$(cat -- "$output_file")
    if [ -z "$text" ]; then
        die "AI returned an empty explanation"
    fi

    local term_width content_width line
    term_width=$(visual_term_width)
    content_width=$((term_width - 4))
    if [ "$content_width" -lt 1 ]; then
        content_width=1
    fi
    ai_diagnose_wrap_lines "$text" "$content_width"
    printf '\n'
    visual_screen_title "AI Explanation" "$AI_EXPLAIN_LABEL"
    printf '%s\n' "$(visual_rule)"
    for line in ${AI_DIAG_LINES[@]+"${AI_DIAG_LINES[@]}"}; do
        printf '  %s\n' "$line"
    done
    printf '\n'
}
