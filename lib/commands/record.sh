#!/bin/bash
# hop - logs command
# Lists, filters, shows, exports, prunes, and removes session logs, and opens
# the interactive log browser when run on a terminal.

set -euo pipefail

show_logs_help() {
    cat << 'EOF'
Usage: hop logs [list [filters] | show <id|index> [--redact] | remove <id|index>]
       hop logs export [filters] [--format text|html|json] [--redact]
                       [--output FILE] [--force]
       hop logs prune [--older-than DAYS] [--dry-run] [--yes]

Browse session logs. Interactive connections opened from hop are recorded when
record_sessions is on (default). Each log stores connection.log (server,
target, timing, and exit code) and terminal.log (raw terminal output) under
~/.config/hop/records (override with HOP_RECORDS_DIR).

With no arguments on a terminal, hop logs opens the interactive browser:
↑/↓ select, Enter views the connection log and terminal content, Esc returns.
Press / to search log content (fixed string, case-insensitive; Enter applies,
Esc cancels, an empty search clears the content filter) and A to explain the
selected or viewed log with AI after showing the bounded context. Inside the
viewer, ↑/↓ scroll, A explains the log, and Esc returns to the list.
Non-terminal runs print the session list.

Commands:
  list                Print session logs newest first
  show <id|index>     Print one connection log and terminal transcript
  export              Export matching logs as readable text
  remove <id|index>   Delete one log after confirmation
  prune               Delete logs older than a retention age

Output options:
      --format FMT    list: text or json; export: text, html, or json
      --json          Shorthand for --format json on list and export
      --redact        Mask common secret patterns in shown/exported content
                      (best effort; review before sharing)

Filters (list and export):
      --server NAME   Only logs for this saved connection name
      --grep TEXT     Only logs whose connection or terminal content contains TEXT
      --exit N        Only logs with this exit code
      --failed        Only logs with a non-zero exit code
      --since DATE    Started at or after DATE (YYYY-MM-DD or "YYYY-MM-DD HH:MM:SS")
      --until DATE    Started at or before DATE (same formats)
      --limit N       Keep at most N newest matching logs

  Content search is fixed-string and case-insensitive. As a shortcut,
  'hop logs NAME [filters]' is the same as 'hop logs list --server NAME' for a
  saved connection NAME. 'hop logs show ID --grep TEXT' filters displayed lines.

Export options:
  -o, --output FILE   Write exported text to FILE ("-" for stdout)
      --force         Overwrite FILE when it already exists

Prune options:
      --older-than DAYS  Delete logs older than DAYS days (defaults to log_retention_days)
      --max-mb MB        Delete oldest logs until total size is at most MB megabytes
      --dry-run          Report matching logs without deleting
  -y, --yes              Skip the confirmation prompt (required when not a terminal)
  -h, --help             Show this help

Examples:
  hop logs
  hop logs web --failed
  hop logs list --grep "Connection refused"
  hop logs list --since "2026-01-01 00:00:00" --limit 10
  hop logs list --json --limit 10
  hop logs show 1
  hop logs show 1 --redact
  hop logs export --since 2026-01-01 --output logs.txt
  hop logs export --format html --output logs.html
  hop logs prune --older-than 30 --dry-run
  hop logs prune --older-than 30 --yes

Session logs may contain sensitive command output. Set record_sessions off to
stop recording new sessions, and log_retention_days / log_max_mb to prune old
logs automatically when new sessions start:
  hop settings set record_sessions off
  hop settings set log_retention_days 30
  hop settings set log_max_mb 500
EOF
}

# Resolve an exact recording id or a 1-based index from the newest-first list.
record_resolve_input() {
    local input=$1 i
    RECORD_RESOLVED_ID=""
    RECORD_RESOLVED_INDEX=-1
    RECORD_ERROR=""
    if [ -z "$input" ]; then
        RECORD_ERROR="Log id or index is required"
        return 1
    fi
    for i in "${!RECORD_IDS[@]}"; do
        if [ "${RECORD_IDS[$i]}" = "$input" ]; then
            RECORD_RESOLVED_ID=$input
            RECORD_RESOLVED_INDEX=$i
            return 0
        fi
    done
    if [[ "$input" =~ ^[0-9]+$ ]]; then
        i=$((10#$input - 1))
        if [ "$i" -ge 0 ] && [ "$i" -lt "${#RECORD_IDS[@]}" ]; then
            RECORD_RESOLVED_ID=${RECORD_IDS[$i]}
            RECORD_RESOLVED_INDEX=$i
            return 0
        fi
        if [ "${#RECORD_IDS[@]}" -eq 0 ]; then
            RECORD_ERROR="No logs found"
        else
            RECORD_ERROR="Invalid log index: ${input} (valid range: 1-${#RECORD_IDS[@]})"
        fi
        return 1
    fi
    RECORD_ERROR="Log not found: ${input}"
    return 1
}

RECORD_FILTER_NAME=""
RECORD_FILTER_GREP=""
RECORD_FILTER_GREP_ACTIVE=0
RECORD_FILTER_EXIT=""
RECORD_FILTER_EXIT_ACTIVE=0
RECORD_FILTER_FAILED=0
RECORD_FILTER_SINCE=""
RECORD_FILTER_UNTIL=""
RECORD_FILTER_SINCE_EPOCH=""
RECORD_FILTER_UNTIL_EPOCH=""
RECORD_FILTER_LIMIT=""
RECORD_FILTER_ACTIVE=0
RECORD_FILTER_POSITIONAL=()
RECORD_PARSE_HELP=0
RECORD_OUTPUT="-"
RECORD_EXPORT_FORCE=0
RECORD_LIST_SUBTITLE=""
RECORD_LIST_EMPTY_MESSAGE=""
RECORD_PARSED_EPOCH=""

record_filters_reset() {
    RECORD_FILTER_NAME=""
    RECORD_FILTER_GREP=""
    RECORD_FILTER_GREP_ACTIVE=0
    RECORD_FILTER_EXIT=""
    RECORD_FILTER_EXIT_ACTIVE=0
    RECORD_FILTER_FAILED=0
    RECORD_FILTER_SINCE=""
    RECORD_FILTER_UNTIL=""
    RECORD_FILTER_SINCE_EPOCH=""
    RECORD_FILTER_UNTIL_EPOCH=""
    RECORD_FILTER_LIMIT=""
    RECORD_FILTER_ACTIVE=0
    RECORD_FILTER_POSITIONAL=()
    RECORD_PARSE_HELP=0
    RECORD_OUTPUT="-"
    RECORD_EXPORT_FORCE=0
    RECORD_LIST_SUBTITLE=""
    RECORD_LIST_EMPTY_MESSAGE=""
    RECORD_FORMAT="text"
    RECORD_JSON=0
    RECORD_REDACT=0
    RECORD_ERROR=""
}

# Parse a local date/time into epoch seconds. Returns 1 and sets RECORD_ERROR
# when the format is invalid or the date cannot be represented.
record_parse_datetime() {
    local input=$1 epoch=""
    RECORD_ERROR=""
    RECORD_PARSED_EPOCH=""
    if [[ ! "$input" =~ ^[0-9]{4}-[0-9]{2}-[0-9]{2}([[:space:]][0-9]{2}:[0-9]{2}:[0-9]{2})?$ ]]; then
        RECORD_ERROR="Invalid date: ${input} (use YYYY-MM-DD or 'YYYY-MM-DD HH:MM:SS')"
        return 1
    fi
    if [ "$HOP_OS" = "macos" ]; then
        if [[ "$input" == *[[:space:]]* ]]; then
            epoch=$(date -j -f "%Y-%m-%d %H:%M:%S" "$input" "+%s" 2> /dev/null) || epoch=""
        else
            epoch=$(date -j -f "%Y-%m-%d" "$input" "+%s" 2> /dev/null) || epoch=""
        fi
    else
        epoch=$(date -d "$input" "+%s" 2> /dev/null) || epoch=""
    fi
    if ! [[ "$epoch" =~ ^[0-9]+$ ]]; then
        RECORD_ERROR="Invalid date: ${input} (use YYYY-MM-DD or 'YYYY-MM-DD HH:MM:SS')"
        return 1
    fi
    local roundtrip=""
    if [ "$HOP_OS" = "macos" ]; then
        if [[ "$input" == *[[:space:]]* ]]; then
            roundtrip=$(date -r "$epoch" "+%Y-%m-%d %H:%M:%S" 2> /dev/null) || roundtrip=""
        else
            roundtrip=$(date -r "$epoch" "+%Y-%m-%d" 2> /dev/null) || roundtrip=""
        fi
    else
        if [[ "$input" == *[[:space:]]* ]]; then
            roundtrip=$(date -d "@${epoch}" "+%Y-%m-%d %H:%M:%S" 2> /dev/null) || roundtrip=""
        else
            roundtrip=$(date -d "@${epoch}" "+%Y-%m-%d" 2> /dev/null) || roundtrip=""
        fi
    fi
    if [ "$roundtrip" != "$input" ]; then
        RECORD_ERROR="Invalid date: ${input} (use YYYY-MM-DD or 'YYYY-MM-DD HH:MM:SS')"
        return 1
    fi
    RECORD_PARSED_EPOCH=$epoch
    return 0
}

# Parse list/export options into RECORD_FILTER_* and RECORD_OUTPUT globals.
# mode is "list" or "export". Sets RECORD_PARSE_HELP=1 for -h/--help.
record_parse_options() {
    local mode=$1
    shift
    record_filters_reset
    RECORD_PARSE_HELP=0

    local arg value
    while [ $# -gt 0 ]; do
        arg=$1
        case "$arg" in
            -h | --help)
                RECORD_PARSE_HELP=1
                shift
                continue
                ;;
            --server | --name)
                [ $# -ge 2 ] || { RECORD_ERROR="${arg} requires a value"; return 1; }
                RECORD_FILTER_NAME=$2
                shift
                ;;
            --server=* | --name=*)
                value=${arg#*=}
                RECORD_FILTER_NAME=$value
                ;;
            --grep)
                [ $# -ge 2 ] || { RECORD_ERROR="--grep requires a value"; return 1; }
                RECORD_FILTER_GREP=$2
                RECORD_FILTER_GREP_ACTIVE=1
                shift
                ;;
            --grep=*)
                RECORD_FILTER_GREP=${arg#--grep=}
                RECORD_FILTER_GREP_ACTIVE=1
                ;;
            --exit)
                [ $# -ge 2 ] || { RECORD_ERROR="--exit requires a value"; return 1; }
                RECORD_FILTER_EXIT=$2
                RECORD_FILTER_EXIT_ACTIVE=1
                shift
                ;;
            --exit=*)
                RECORD_FILTER_EXIT=${arg#--exit=}
                RECORD_FILTER_EXIT_ACTIVE=1
                ;;
            --failed)
                RECORD_FILTER_FAILED=1
                ;;
            --since)
                [ $# -ge 2 ] || { RECORD_ERROR="--since requires a date"; return 1; }
                RECORD_FILTER_SINCE=$2
                shift
                ;;
            --since=*)
                RECORD_FILTER_SINCE=${arg#--since=}
                ;;
            --until)
                [ $# -ge 2 ] || { RECORD_ERROR="--until requires a date"; return 1; }
                RECORD_FILTER_UNTIL=$2
                shift
                ;;
            --until=*)
                RECORD_FILTER_UNTIL=${arg#--until=}
                ;;
            --limit)
                [ $# -ge 2 ] || { RECORD_ERROR="--limit requires a count"; return 1; }
                RECORD_FILTER_LIMIT=$2
                shift
                ;;
            --limit=*)
                RECORD_FILTER_LIMIT=${arg#--limit=}
                ;;
            --format)
                [ $# -ge 2 ] || { RECORD_ERROR="--format requires a value"; return 1; }
                RECORD_FORMAT=$2
                shift
                ;;
            --format=*)
                RECORD_FORMAT=${arg#--format=}
                ;;
            --json)
                RECORD_JSON=1
                ;;
            --redact)
                RECORD_REDACT=1
                ;;
            -o | --output)
                if [ "$mode" != "export" ]; then
                    RECORD_ERROR="--output is only supported by hop logs export"
                    return 1
                fi
                [ $# -ge 2 ] || { RECORD_ERROR="--output requires a file path"; return 1; }
                RECORD_OUTPUT=$2
                shift
                ;;
            --output=*)
                if [ "$mode" != "export" ]; then
                    RECORD_ERROR="--output is only supported by hop logs export"
                    return 1
                fi
                RECORD_OUTPUT=${arg#--output=}
                ;;
            --force)
                if [ "$mode" != "export" ]; then
                    RECORD_ERROR="--force is only supported by hop logs export"
                    return 1
                fi
                RECORD_EXPORT_FORCE=1
                ;;
            -*)
                RECORD_ERROR="Unknown option for logs ${mode}: ${arg} (run 'hop logs --help')"
                return 1
                ;;
            *)
                RECORD_FILTER_POSITIONAL+=("$arg")
                ;;
        esac
        shift
    done

    if [ "$RECORD_PARSE_HELP" -eq 1 ]; then
        return 0
    fi
    if [ "${#RECORD_FILTER_POSITIONAL[@]}" -gt 0 ]; then
        RECORD_ERROR="Unexpected argument for logs ${mode}: ${RECORD_FILTER_POSITIONAL[0]} (run 'hop logs --help')"
        return 1
    fi
    if [ "$RECORD_JSON" -eq 1 ]; then
        if [ "$RECORD_FORMAT" != "text" ] && [ "$RECORD_FORMAT" != "json" ]; then
            RECORD_ERROR="--json cannot be combined with --format ${RECORD_FORMAT}"
            return 1
        fi
        RECORD_FORMAT="json"
    fi
    case "$mode" in
        list)
            case "$RECORD_FORMAT" in
                text | json) ;;
                *) RECORD_ERROR="Unsupported format for logs list: ${RECORD_FORMAT} (use text or json)"; return 1 ;;
            esac
            ;;
        export)
            case "$RECORD_FORMAT" in
                text | html | json) ;;
                *) RECORD_ERROR="Unsupported format for logs export: ${RECORD_FORMAT} (use text, html, or json)"; return 1 ;;
            esac
            ;;
    esac
    if [ -n "$RECORD_FILTER_NAME" ] && [[ "$RECORD_FILTER_NAME" == *$'\n'* || "$RECORD_FILTER_NAME" == *$'\r'* ]]; then
        RECORD_ERROR="--server must be a single line"
        return 1
    fi
    if [ "$RECORD_FILTER_GREP_ACTIVE" -eq 1 ]; then
        if [ -z "$RECORD_FILTER_GREP" ]; then
            RECORD_ERROR="--grep requires a non-empty search string"
            return 1
        fi
        if [[ "$RECORD_FILTER_GREP" == *$'\n'* || "$RECORD_FILTER_GREP" == *$'\r'* ]]; then
            RECORD_ERROR="--grep must be a single line"
            return 1
        fi
    fi
    if [ "$RECORD_FILTER_EXIT_ACTIVE" -eq 1 ] && ! [[ "$RECORD_FILTER_EXIT" =~ ^[0-9]+$ ]]; then
        RECORD_ERROR="--exit requires a non-negative exit code: ${RECORD_FILTER_EXIT}"
        return 1
    fi
    if [ -n "$RECORD_FILTER_LIMIT" ]; then
        if ! [[ "$RECORD_FILTER_LIMIT" =~ ^[1-9][0-9]*$ ]] || [ "${#RECORD_FILTER_LIMIT}" -gt 6 ]; then
            RECORD_ERROR="--limit requires a whole number from 1 to 999999"
            return 1
        fi
    fi
    if [ -n "$RECORD_FILTER_SINCE" ]; then
        if ! record_parse_datetime "$RECORD_FILTER_SINCE"; then
            return 1
        fi
        RECORD_FILTER_SINCE_EPOCH=$RECORD_PARSED_EPOCH
    fi
    if [ -n "$RECORD_FILTER_UNTIL" ]; then
        if ! record_parse_datetime "$RECORD_FILTER_UNTIL"; then
            return 1
        fi
        RECORD_FILTER_UNTIL_EPOCH=$RECORD_PARSED_EPOCH
    fi
    if [ -n "$RECORD_FILTER_SINCE_EPOCH" ] && [ -n "$RECORD_FILTER_UNTIL_EPOCH" ] &&
        [ "$RECORD_FILTER_SINCE_EPOCH" -gt "$RECORD_FILTER_UNTIL_EPOCH" ]; then
        RECORD_ERROR="--since must not be later than --until"
        return 1
    fi
    if [ -n "$RECORD_FILTER_NAME" ] || [ "$RECORD_FILTER_GREP_ACTIVE" -eq 1 ] || [ "$RECORD_FILTER_EXIT_ACTIVE" -eq 1 ] ||
        [ "$RECORD_FILTER_FAILED" -eq 1 ] || [ -n "$RECORD_FILTER_SINCE" ] ||
        [ -n "$RECORD_FILTER_UNTIL" ] || [ -n "$RECORD_FILTER_LIMIT" ]; then
        RECORD_FILTER_ACTIVE=1
    fi
    return 0
}

# Build RECORD_LIST_INDEXES from the loaded record arrays according to the
# active filter globals. Indices stay in newest-first order.
record_build_filtered_indexes() {
    RECORD_LIST_INDEXES=()
    local i include count=0 epoch
    for i in "${!RECORD_IDS[@]}"; do
        include=1
        if [ -n "$RECORD_FILTER_NAME" ] && [ "${RECORD_NAMES[$i]}" != "$RECORD_FILTER_NAME" ]; then
            include=0
        fi
        if [ "$include" -eq 1 ] && [ "$RECORD_FILTER_EXIT_ACTIVE" -eq 1 ] &&
            [ "${RECORD_EXITS[$i]}" != "$RECORD_FILTER_EXIT" ]; then
            include=0
        fi
        if [ "$include" -eq 1 ] && [ "$RECORD_FILTER_FAILED" -eq 1 ]; then
            if [ -z "${RECORD_EXITS[$i]}" ] || [ "${RECORD_EXITS[$i]}" = "0" ]; then
                include=0
            fi
        fi
        epoch=${RECORD_STARTED_EPOCHS[$i]}
        if [ "$include" -eq 1 ] && [ -n "$RECORD_FILTER_SINCE_EPOCH" ] &&
            [ "$epoch" -lt "$RECORD_FILTER_SINCE_EPOCH" ]; then
            include=0
        fi
        if [ "$include" -eq 1 ] && [ -n "$RECORD_FILTER_UNTIL_EPOCH" ] &&
            [ "$epoch" -gt "$RECORD_FILTER_UNTIL_EPOCH" ]; then
            include=0
        fi
        if [ "$include" -eq 1 ] && [ "$RECORD_FILTER_GREP_ACTIVE" -eq 1 ]; then
            local dir="${HOP_RECORDS_DIR}/${RECORD_IDS[$i]}"
            if ! grep -F -i -a -q -e "$RECORD_FILTER_GREP" -- "$dir/connection.log" "$dir/terminal.log" 2> /dev/null; then
                include=0
            fi
        fi
        if [ "$include" -eq 1 ]; then
            RECORD_LIST_INDEXES+=("$i")
            count=$((count + 1))
            if [ -n "$RECORD_FILTER_LIMIT" ] && [ "$count" -ge "$RECORD_FILTER_LIMIT" ]; then
                break
            fi
        fi
    done
}

record_list_command() {
    if ! record_parse_options list "$@"; then
        die "$RECORD_ERROR"
    fi
    if [ "$RECORD_PARSE_HELP" -eq 1 ]; then
        show_logs_help
        return 0
    fi
    if ! load_record_entries; then
        die "$RECORD_ERROR"
    fi
    if [ "$RECORD_FILTER_ACTIVE" -eq 1 ]; then
        record_build_filtered_indexes
        RECORD_LIST_SUBTITLE="${#RECORD_LIST_INDEXES[@]} of ${#RECORD_IDS[@]} logs"
        if [ "${#RECORD_IDS[@]}" -eq 0 ]; then
            RECORD_LIST_EMPTY_MESSAGE="No session logs yet"
        else
            RECORD_LIST_EMPTY_MESSAGE="No logs match the filter"
        fi
    fi
    if [ "$RECORD_FORMAT" = "json" ]; then
        if ! command -v python3 > /dev/null 2>&1; then
            die "python3 is required for JSON log output"
        fi
        local -a json_ids=()
        local idx
        for idx in ${RECORD_LIST_INDEXES[@]+"${RECORD_LIST_INDEXES[@]}"}; do
            json_ids+=("${RECORD_IDS[$idx]}")
        done
        if ! python3 "$HOP_LIB_DIR/core/log_export.py" json "$HOP_RECORDS_DIR" -- ${json_ids[@]+"${json_ids[@]}"}; then
            die "Failed to serialize session logs as JSON"
        fi
        return 0
    fi
    _record_render_list 0
}

record_show_command() {
    local input="" grep_text="" grep_active=0 format="text" json=0 redact=0 arg i
    while [ $# -gt 0 ]; do
        arg=$1
        case "$arg" in
            -h | --help)
                show_logs_help
                return 0
                ;;
            --grep)
                [ $# -ge 2 ] || die "--grep requires a value"
                grep_text=$2
                grep_active=1
                shift
                ;;
            --grep=*)
                grep_text=${arg#--grep=}
                grep_active=1
                ;;
            --redact)
                redact=1
                ;;
            --json)
                json=1
                ;;
            --format)
                [ $# -ge 2 ] || die "--format requires a value"
                format=$2
                shift
                ;;
            --format=*)
                format=${arg#--format=}
                ;;
            -*)
                die "Unknown option for logs show: ${arg} (run 'hop logs --help')"
                ;;
            *)
                if [ -n "$input" ]; then
                    die "Usage: hop logs show <id|index> [--grep TEXT] [--redact] [--json]"
                fi
                input=$arg
                ;;
        esac
        shift
    done
    if [ -z "$input" ]; then
        die "Usage: hop logs show <id|index> [--grep TEXT] [--redact] [--json]"
    fi
    if [ "$grep_active" -eq 1 ] && [ -z "$grep_text" ]; then
        die "--grep requires a non-empty search string"
    fi
    if [ "$json" -eq 1 ]; then
        if [ "$format" != "text" ] && [ "$format" != "json" ]; then
            die "--json cannot be combined with --format ${format}"
        fi
        format="json"
    fi
    case "$format" in
        text | json) ;;
        *) die "Unsupported format for logs show: ${format} (use text or json)" ;;
    esac
    RECORD_RESOLVED_ID=""
    RECORD_RESOLVED_INDEX=-1
    if ! load_record_entries; then
        die "$RECORD_ERROR"
    fi
    if ! record_resolve_input "$input"; then
        die "$RECORD_ERROR"
    fi
    if [ "$format" = "json" ]; then
        if [ "$grep_active" -eq 1 ]; then
            die "--grep is not supported with --json"
        fi
        if ! command -v python3 > /dev/null 2>&1; then
            die "python3 is required for JSON log output"
        fi
        local -a show_args=(json "$HOP_RECORDS_DIR" --terminal)
        if [ "$redact" -eq 1 ]; then
            show_args+=(--redact)
        fi
        show_args+=(-- "$RECORD_RESOLVED_ID")
        if ! python3 "$HOP_LIB_DIR/core/log_export.py" "${show_args[@]}"; then
            die "Failed to serialize log ${RECORD_RESOLVED_ID} as JSON"
        fi
        return 0
    fi
    if [ "$redact" -eq 1 ] && ! command -v python3 > /dev/null 2>&1; then
        die "python3 is required for --redact"
    fi
    if ! record_prepare_viewer "$RECORD_RESOLVED_ID" 0; then
        die "$RECORD_VIEW_ERROR"
    fi
    {
        for i in "${!RECORD_VIEW_LINES[@]}"; do
            if [ "$grep_active" -eq 1 ]; then
                if ! printf '%s\n' "${RECORD_VIEW_LINES[$i]}" | grep -F -i -q -e "$grep_text" --; then
                    continue
                fi
            fi
            printf '%s\n' "${RECORD_VIEW_LINES[$i]}"
        done
    } | if [ "$redact" -eq 1 ]; then
        python3 "$HOP_LIB_DIR/core/log_export.py" redact
    else
        cat
    fi
}

record_remove_command() {
    local input=$1 confirm="" dir
    RECORD_RESOLVED_ID=""
    RECORD_RESOLVED_INDEX=-1
    if ! load_record_entries; then
        die "$RECORD_ERROR"
    fi
    if ! record_resolve_input "$input"; then
        die "$RECORD_ERROR"
    fi
    dir="${HOP_RECORDS_DIR}/${RECORD_RESOLVED_ID}"
    if [ ! -d "$dir" ]; then
        die "Log directory not found: ${dir}"
    fi
    printf 'Delete log %s (%s, %s)? (y/N): ' \
        "$RECORD_RESOLVED_ID" "${RECORD_NAMES[$RECORD_RESOLVED_INDEX]}" \
        "${RECORD_STARTED[$RECORD_RESOLVED_INDEX]}"
    if IFS= read -r confirm; then
        :
    else
        confirm=""
    fi
    case "$confirm" in
        y | Y) ;;
        *)
            echo "Cancelled"
            return 0
            ;;
    esac
    if ! rm -rf -- "$dir"; then
        die "Failed to delete log: ${dir}"
    fi
    log_success "Deleted log: ${RECORD_RESOLVED_ID}"
}

record_export_command() {
    if ! record_parse_options export "$@"; then
        die "$RECORD_ERROR"
    fi
    if [ "$RECORD_PARSE_HELP" -eq 1 ]; then
        show_logs_help
        return 0
    fi
    if ! load_record_entries; then
        die "$RECORD_ERROR"
    fi
    record_build_filtered_indexes
    if [ "${#RECORD_LIST_INDEXES[@]}" -eq 0 ]; then
        if [ "${#RECORD_IDS[@]}" -eq 0 ]; then
            die "No session logs to export"
        fi
        die "No logs match the filter"
    fi

    if [ "$RECORD_OUTPUT" != "-" ]; then
        if [ -e "$RECORD_OUTPUT" ] && [ "$RECORD_EXPORT_FORCE" -ne 1 ]; then
            die "Output file already exists: ${RECORD_OUTPUT} (use --force to overwrite)"
        fi
        local output_dir
        output_dir=$(dirname -- "$RECORD_OUTPUT")
        if [ ! -d "$output_dir" ]; then
            die "Output directory not found: ${output_dir}"
        fi
    fi

    local tmp=''
    if [ "$RECORD_OUTPUT" = "-" ]; then
        if ! tmp=$(mktemp "${TMPDIR:-/tmp}/hop-logs-export.XXXXXX"); then
            die "Failed to create a temp file for log export"
        fi
    else
        local output_dir
        output_dir=$(dirname -- "$RECORD_OUTPUT")
        if ! tmp=$(mktemp "${output_dir}/.hop-logs-export.XXXXXX"); then
            die "Failed to create a temp file in ${output_dir}"
        fi
    fi
    HOP_TEMP_FILES+=("$tmp")
    : > "$tmp" || die "Failed to initialize export temp file: ${tmp}"

    local idx id count=0 first=1 line
    local -a export_ids=()
    for idx in "${RECORD_LIST_INDEXES[@]}"; do
        export_ids+=("${RECORD_IDS[$idx]}")
    done
    if [ "$RECORD_FORMAT" != "text" ]; then
        if ! command -v python3 > /dev/null 2>&1; then
            die "python3 is required for ${RECORD_FORMAT} log export"
        fi
        local -a export_args=("$RECORD_FORMAT" "$HOP_RECORDS_DIR")
        if [ "$RECORD_REDACT" -eq 1 ]; then
            export_args+=(--redact)
        fi
        if [ "$RECORD_FORMAT" = "json" ]; then
            export_args+=(--terminal)
        fi
        export_args+=(-- ${export_ids[@]+"${export_ids[@]}"})
        if ! python3 "$HOP_LIB_DIR/core/log_export.py" "${export_args[@]}" > "$tmp"; then
            die "Failed to export logs as ${RECORD_FORMAT}"
        fi
        count=${#export_ids[@]}
    else
        for id in ${export_ids[@]+"${export_ids[@]}"}; do
            if ! record_prepare_viewer "$id" 0; then
                die "Cannot export log ${id}: ${RECORD_VIEW_ERROR}"
            fi
            if [ "$first" -eq 0 ]; then
                printf '\n================================================================================\n\n' >> "$tmp"
            fi
            first=0
            for line in "${RECORD_VIEW_LINES[@]}"; do
                printf '%s\n' "$line" >> "$tmp"
            done
            count=$((count + 1))
        done
        if [ "$RECORD_REDACT" -eq 1 ]; then
            if ! command -v python3 > /dev/null 2>&1; then
                die "python3 is required for --redact"
            fi
            local redacted="${tmp}.redacted"
            if ! python3 "$HOP_LIB_DIR/core/log_export.py" redact < "$tmp" > "$redacted"; then
                rm -f -- "$redacted"
                die "Failed to redact exported logs"
            fi
            mv -f -- "$redacted" "$tmp" || die "Failed to finalize redacted export"
        fi
    fi

    if ! chmod 600 "$tmp"; then
        die "Failed to set permissions on export temp file: ${tmp}"
    fi
    if [ "$RECORD_OUTPUT" = "-" ]; then
        cat "$tmp"
        return 0
    fi
    if ! mv -f -- "$tmp" "$RECORD_OUTPUT"; then
        die "Failed to write log export file: ${RECORD_OUTPUT}"
    fi
    log_success "Exported ${count} log(s) to ${RECORD_OUTPUT}"
    return 0
}

record_prune_command() {
    local days="" max_mb="" dry_run=0 yes=0 arg now cutoff confirm="" mode=""
    while [ $# -gt 0 ]; do
        arg=$1
        case "$arg" in
            -h | --help)
                show_logs_help
                return 0
                ;;
            --older-than)
                [ $# -ge 2 ] || die "--older-than requires a number of days"
                days=$2
                shift
                ;;
            --older-than=*) days=${arg#--older-than=} ;;
            --max-mb)
                [ $# -ge 2 ] || die "--max-mb requires a size in megabytes"
                max_mb=$2
                shift
                ;;
            --max-mb=*) max_mb=${arg#--max-mb=} ;;
            --dry-run) dry_run=1 ;;
            -y | --yes) yes=1 ;;
            -*)
                die "Unknown option for logs prune: ${arg} (run 'hop logs --help')"
                ;;
            *)
                die "Unexpected argument for logs prune: ${arg}"
                ;;
        esac
        shift
    done
    if [ -n "$days" ] && [ -n "$max_mb" ]; then
        die "Use either --older-than or --max-mb, not both"
    fi
    if [ -n "$max_mb" ]; then
        if ! [[ "$max_mb" =~ ^[1-9][0-9]*$ ]] || [ "${#max_mb}" -gt 7 ] || [ "$max_mb" -gt 1048576 ]; then
            die "Invalid --max-mb: ${max_mb} (enter 1-1048576 MB)"
        fi
        max_mb=$((10#$max_mb))
        if ! record_prune_over_size_mb "$max_mb" 1; then
            die "$RECORD_ERROR"
        fi
        if [ "$RECORD_PRUNE_MATCHED" -eq 0 ]; then
            log_info "Logs already fit within ${max_mb} MB"
            return 0
        fi
        if [ "$dry_run" -eq 1 ]; then
            log_info "Would delete ${RECORD_PRUNE_MATCHED} oldest log(s) to stay within ${max_mb} MB (total ${RECORD_PRUNE_TOTAL_KB} KB)"
            return 0
        fi
        if [ "$yes" -ne 1 ]; then
            if [ ! -t 0 ]; then
                die "Confirmation required: pass --yes to delete in a non-interactive run"
            fi
            printf 'Delete %s oldest log(s) to stay within %s MB? (y/N): ' "$RECORD_PRUNE_MATCHED" "$max_mb"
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
        if ! record_prune_over_size_mb "$max_mb" 0; then
            die "$RECORD_ERROR"
        fi
        log_success "Deleted ${RECORD_PRUNE_COUNT} oldest log(s) to stay within ${max_mb} MB"
        return 0
    fi
    if [ -z "$days" ]; then
        if ! days=$(settings_get log_retention_days); then
            die "$SETTING_ERROR"
        fi
        if [ "$days" = "0" ]; then
            die "Specify --older-than DAYS, --max-mb MB, or set log_retention_days first"
        fi
    fi
    if ! [[ "$days" =~ ^[1-9][0-9]*$ ]] || [ "${#days}" -gt 5 ] || [ "$days" -gt 36500 ]; then
        die "Invalid --older-than: ${days} (enter 1-36500 days)"
    fi
    days=$((10#$days))
    now=$(date +%s)
    cutoff=$((now - days * 86400))

    if ! record_prune_older_than_epoch "$cutoff" 1; then
        die "$RECORD_ERROR"
    fi
    if [ "$RECORD_PRUNE_MATCHED" -eq 0 ]; then
        log_info "No logs older than ${days} day(s)"
        return 0
    fi
    if [ "$dry_run" -eq 1 ]; then
        log_info "Would delete ${RECORD_PRUNE_MATCHED} log(s) older than ${days} day(s)"
        return 0
    fi
    if [ "$yes" -ne 1 ]; then
        if [ ! -t 0 ]; then
            die "Confirmation required: pass --yes to delete in a non-interactive run"
        fi
        printf 'Delete %s log(s) older than %s day(s)? (y/N): ' "$RECORD_PRUNE_MATCHED" "$days"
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
    if ! record_prune_older_than_epoch "$cutoff" 0; then
        die "$RECORD_ERROR"
    fi
    log_success "Deleted ${RECORD_PRUNE_COUNT} log(s) older than ${days} day(s)"
}

logs_scripts() {
    if [ $# -gt 0 ]; then
        case "$1" in
            -h | --help)
                show_logs_help
                return 0
                ;;
            list)
                shift
                record_list_command "$@"
                return 0
                ;;
            show)
                shift
                record_show_command "$@"
                return 0
                ;;
            export)
                shift
                record_export_command "$@"
                return 0
                ;;
            prune)
                shift
                record_prune_command "$@"
                return 0
                ;;
            remove | rm | delete)
                if [ $# -ne 2 ]; then
                    die "Usage: hop logs remove <id|index>"
                fi
                record_remove_command "$2"
                return 0
                ;;
            *)
                if is_valid_name "$1" && [ -f "${SCRIPTS_DIR}/ssh-$1" ]; then
                    local server_name=$1
                    shift
                    record_list_command --server "$server_name" "$@"
                    return 0
                fi
                die "Unknown logs command: $1 (run 'hop logs --help')"
                ;;
        esac
    fi

    if ! load_record_entries; then
        die "$RECORD_ERROR"
    fi
    if [[ -t 0 && -t 1 ]]; then
        record_browse
        return $?
    fi
    _record_render_list 0
}
