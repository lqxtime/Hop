#!/bin/bash
# hop - port forwarding manager
# Lists, adds, removes or clears saved LocalForward, RemoteForward and
# DynamicForward rules for a profile and regenerates its ssh script.

set -euo pipefail

show_forward_help() {
    cat << 'EOF'
Usage: hop forward <index|name> [options]

Manage saved port forwards for a connection profile. With no change options
the current local, remote and dynamic forwards are listed. Changes are applied
in this order: --clear, then --remove-*, then --add-*; the ssh-<name> script is
regenerated afterwards and existing credentials are kept.

Local and remote specs use [bind:]port:host:hostport. Dynamic specs use port
or bind_address:port. --remove-local, --remove-remote and --remove-dynamic
take 1-based positions from the listed order (repeatable).

Options:
      --add-local SPEC       Add a LocalForward (-L) rule; repeatable
      --add-remote SPEC      Add a RemoteForward (-R) rule; repeatable
      --add-dynamic SPEC     Add a DynamicForward (-D) rule; repeatable
      --remove-local N       Remove local forward at position N; repeatable
      --remove-remote N      Remove remote forward at position N; repeatable
      --remove-dynamic N     Remove dynamic forward at position N; repeatable
      --clear                Remove every forward
      --list                 List forwards (default when no changes are given)
  -h, --help                 Show this help

Examples:
  hop forward web
  hop forward web --add-local 8080:127.0.0.1:80 --add-dynamic 1080
  hop forward web --remove-local 1
  hop forward web --clear --add-local 5432:db.internal:5432
EOF
}

forward_print() {
    local name=$1 spec i
    local shown=0
    if [ "${#PROFILE_FORWARD_LOCAL[@]}" -gt 0 ]; then
        echo "Local forwards:"
        for i in "${!PROFILE_FORWARD_LOCAL[@]}"; do
            spec=${PROFILE_FORWARD_LOCAL[$i]}
            printf '  %d. %s\n' "$((i + 1))" "$spec"
        done
        shown=1
    fi
    if [ "${#PROFILE_FORWARD_REMOTE[@]}" -gt 0 ]; then
        echo "Remote forwards:"
        for i in "${!PROFILE_FORWARD_REMOTE[@]}"; do
            spec=${PROFILE_FORWARD_REMOTE[$i]}
            printf '  %d. %s\n' "$((i + 1))" "$spec"
        done
        shown=1
    fi
    if [ "${#PROFILE_FORWARD_DYNAMIC[@]}" -gt 0 ]; then
        echo "Dynamic forwards:"
        for i in "${!PROFILE_FORWARD_DYNAMIC[@]}"; do
            spec=${PROFILE_FORWARD_DYNAMIC[$i]}
            printf '  %d. %s\n' "$((i + 1))" "$spec"
        done
        shown=1
    fi
    if [ "$shown" -eq 0 ]; then
        echo "No port forwards configured for ssh-${name}."
    fi
}

# Remove 1-based positions from one forward type. Positions refer to the list
# before any removals in this command.
forward_remove_positions() {
    local kind=$1
    shift
    local -a positions=("$@")
    local -a current=()
    local -a result=()
    local pos i skip duplicate seen
    case "$kind" in
        local) current=(${PROFILE_FORWARD_LOCAL[@]+"${PROFILE_FORWARD_LOCAL[@]}"}) ;;
        remote) current=(${PROFILE_FORWARD_REMOTE[@]+"${PROFILE_FORWARD_REMOTE[@]}"}) ;;
        dynamic) current=(${PROFILE_FORWARD_DYNAMIC[@]+"${PROFILE_FORWARD_DYNAMIC[@]}"}) ;;
    esac
    for pos in ${positions[@]+"${positions[@]}"}; do
        if [[ ! "$pos" =~ ^[1-9][0-9]*$ ]] || [ "${#pos}" -gt 4 ]; then
            die "Invalid ${kind} forward position: ${pos} (expected a positive integer)"
        fi
        pos=$((10#$pos))
        if [ "$pos" -gt "${#current[@]}" ]; then
            die "Invalid ${kind} forward position: ${pos} (${#current[@]} ${kind} forward(s) configured)"
        fi
        duplicate=0
        for seen in ${result[@]+"${result[@]}"}; do
            if [ "$seen" = "$pos" ]; then duplicate=1; fi
        done
        if [ "$duplicate" -eq 1 ]; then
            die "Duplicate ${kind} forward position: ${pos}"
        fi
        result+=("$pos")
    done
    result=(${result[@]+"${result[@]}"})
    local -a remaining=()
    for i in "${!current[@]}"; do
        skip=0
        for pos in ${result[@]+"${result[@]}"}; do
            if [ "$((i + 1))" -eq "$pos" ]; then
                skip=1
            fi
        done
        if [ "$skip" -eq 0 ]; then
            remaining+=("${current[$i]}")
        fi
    done
    case "$kind" in
        local) PROFILE_FORWARD_LOCAL=(${remaining[@]+"${remaining[@]}"}) ;;
        remote) PROFILE_FORWARD_REMOTE=(${remaining[@]+"${remaining[@]}"}) ;;
        dynamic) PROFILE_FORWARD_DYNAMIC=(${remaining[@]+"${remaining[@]}"}) ;;
    esac
}

forward_command() {
    local target="" list_only=0 clear=0 arg value
    local -a add_local=() add_remote=() add_dynamic=()
    local -a remove_local=() remove_remote=() remove_dynamic=()

    while [ $# -gt 0 ]; do
        arg=$1
        value=""
        local had_equals=0
        case "$arg" in
            --add-local=* | --add-remote=* | --add-dynamic=* | \
                --remove-local=* | --remove-remote=* | --remove-dynamic=*)
                value=${arg#*=}
                arg=${arg%%=*}
                had_equals=1
                ;;
        esac
        case "$arg" in
            -h | --help)
                show_forward_help
                return 0
                ;;
            --list)
                list_only=1
                ;;
            --clear)
                clear=1
                ;;
            --add-local | --add-remote | --add-dynamic | \
                --remove-local | --remove-remote | --remove-dynamic)
                if [ "$had_equals" -eq 1 ]; then
                    [ -n "$value" ] || die "${arg} requires a value (run 'hop forward --help')"
                else
                    [ $# -ge 2 ] || die "${arg} requires a value (run 'hop forward --help')"
                    value=$2
                    shift
                fi
                case "$arg" in
                    --add-local) add_local+=("$value") ;;
                    --add-remote) add_remote+=("$value") ;;
                    --add-dynamic) add_dynamic+=("$value") ;;
                    --remove-local) remove_local+=("$value") ;;
                    --remove-remote) remove_remote+=("$value") ;;
                    --remove-dynamic) remove_dynamic+=("$value") ;;
                esac
                ;;
            --)
                shift
                if [ $# -gt 1 ] || { [ $# -eq 1 ] && [ -n "$target" ]; }; then
                    die "forward takes exactly one profile (run 'hop forward --help')"
                fi
                if [ $# -eq 1 ]; then target=$1; fi
                break
                ;;
            --*)
                die "Unknown option for forward: ${arg} (run 'hop forward --help')"
                ;;
            -?*)
                die "Unknown option for forward: ${arg} (run 'hop forward --help')"
                ;;
            *)
                if [ -n "$target" ]; then
                    die "forward takes exactly one profile (run 'hop forward --help')"
                fi
                target=$arg
                ;;
        esac
        shift
    done

    if [ -z "$target" ]; then
        die "Usage: hop forward <index|name> [options] (run 'hop forward --help')"
    fi
    local has_changes=0
    if [ "$clear" -eq 1 ] || [ "${#add_local[@]}" -gt 0 ] || [ "${#add_remote[@]}" -gt 0 ] ||
        [ "${#add_dynamic[@]}" -gt 0 ] || [ "${#remove_local[@]}" -gt 0 ] ||
        [ "${#remove_remote[@]}" -gt 0 ] || [ "${#remove_dynamic[@]}" -gt 0 ]; then
        has_changes=1
    fi
    if [ "$list_only" -eq 1 ] && [ "$has_changes" -eq 1 ]; then
        die "--list cannot be combined with change options"
    fi
    if [ "$clear" -eq 1 ] && { [ "${#remove_local[@]}" -gt 0 ] || [ "${#remove_remote[@]}" -gt 0 ] || [ "${#remove_dynamic[@]}" -gt 0 ]; }; then
        die "--clear cannot be combined with --remove-local, --remove-remote, or --remove-dynamic"
    fi

    resolve_script "$target"
    local name=$RESOLVED_NAME
    local script_file="${SCRIPTS_DIR}/ssh-${name}"
    if [ ! -f "$script_file" ]; then
        die "Script not found: ssh-${name}"
    fi
    profile_load_from_script "$script_file"
    PROFILE_NAME=$name

    if [ "$has_changes" -eq 0 ]; then
        forward_print "$name"
        return 0
    fi

    if [ "$clear" -eq 1 ]; then
        PROFILE_FORWARD_LOCAL=()
        PROFILE_FORWARD_REMOTE=()
        PROFILE_FORWARD_DYNAMIC=()
    fi
    if [ "${#remove_local[@]}" -gt 0 ]; then
        forward_remove_positions local ${remove_local[@]+"${remove_local[@]}"}
    fi
    if [ "${#remove_remote[@]}" -gt 0 ]; then
        forward_remove_positions remote ${remove_remote[@]+"${remove_remote[@]}"}
    fi
    if [ "${#remove_dynamic[@]}" -gt 0 ]; then
        forward_remove_positions dynamic ${remove_dynamic[@]+"${remove_dynamic[@]}"}
    fi
    local spec
    for spec in ${add_local[@]+"${add_local[@]}"}; do
        PROFILE_FORWARD_LOCAL+=("$spec")
    done
    for spec in ${add_remote[@]+"${add_remote[@]}"}; do
        PROFILE_FORWARD_REMOTE+=("$spec")
    done
    for spec in ${add_dynamic[@]+"${add_dynamic[@]}"}; do
        PROFILE_FORWARD_DYNAMIC+=("$spec")
    done

    if ! profile_validate; then
        die "$PROFILE_ERROR"
    fi
    if ! update_profile_from_form "$name" ""; then
        die "$UPDATE_ERROR"
    fi
    forward_print "$name"
}
