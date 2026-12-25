#!/bin/bash
# hop - Base Definitions and Utilities
# Core constants, palette, icons and shared helpers used by all modules.

set -euo pipefail
# An inherited noclobber would break `>` into files mktemp already created.
set +C

if [[ -n "${HOP_BASE_LOADED:-}" ]]; then
    return 0
fi
readonly HOP_BASE_LOADED=1

# ============================================================================
# Constants
# ============================================================================

readonly HOP_VERSION="1.7.0"
readonly HOP_TAGLINE="Smarter SSH, one hop away."

SCRIPTS_DIR="${HOP_SCRIPTS_DIR:-$HOME/.ssh/scripts}"
SSH_DIR="${HOP_SSH_DIR:-$HOME/.ssh}"
HOP_CONFIG_FILE="${HOP_CONFIG_FILE:-${XDG_CONFIG_HOME:-$HOME/.config}/hop/config}"
HOP_STATE_DIR="${HOP_STATE_DIR:-$(dirname "$HOP_CONFIG_FILE")}"
HOP_RECORDS_DIR="${HOP_RECORDS_DIR:-${HOP_STATE_DIR}/records}"
readonly EXPECT_BIN="${HOP_EXPECT_BIN:-/usr/bin/expect}"
readonly SSH_BIN="${HOP_SSH_BIN:-/usr/bin/ssh}"
readonly SFTP_BIN="${HOP_SFTP_BIN:-/usr/bin/sftp}"
readonly SCP_BIN="${HOP_SCP_BIN:-/usr/bin/scp}"

# Terminal recorder used by session recording; resolved at startup so the path
# is stable, with an explicit error when a recording cannot find it.
RECORD_SCRIPT_BIN="${HOP_RECORD_SCRIPT_BIN:-}"
if [ -z "$RECORD_SCRIPT_BIN" ] && command -v script > /dev/null 2>&1; then
    RECORD_SCRIPT_BIN="$(command -v script)"
fi
readonly RECORD_SCRIPT_BIN

# Platform: macOS reads credentials from the built-in Keychain via security(1);
# Linux and Windows WSL use the Secret Service via secret-tool(1) from libsecret.
case "$(uname -s)" in
    Darwin) HOP_OS="macos" ;;
    Linux) HOP_OS="linux" ;;
    *)
        printf 'hop: unsupported platform: %s (supported: macOS, Linux, Windows via WSL)\n' "$(uname -s)" >&2
        exit 1
        ;;
esac
readonly HOP_OS

readonly SECURITY_BIN="${HOP_SECURITY_BIN:-/usr/bin/security}"
SECRET_TOOL_BIN="${HOP_SECRET_TOOL_BIN:-}"
if [ -z "$SECRET_TOOL_BIN" ] && [ "$HOP_OS" = "linux" ] && command -v secret-tool > /dev/null 2>&1; then
    SECRET_TOOL_BIN="$(command -v secret-tool)"
fi
readonly SECRET_TOOL_BIN
readonly KEYRING_SERVICE_PREFIX="hop:"

# ============================================================================
# Color Definitions
# ANSI escapes are emitted only when nothing rules them out:
#   1. NO_COLOR non-empty disables them (https://no-color.org).
#   2. TERM=dumb cannot render them.
#   3. stdout that is not a terminal would carry them into a pipe or a file.
# The decision is made once here because the variables are readonly.
# ============================================================================
hop_color=0
if [[ -n "${NO_COLOR:-}" ]]; then
    hop_color=0
elif [[ "${TERM:-}" != "dumb" ]] && [[ -t 1 ]]; then
    hop_color=1
fi

if [[ "$hop_color" == "0" ]]; then
    readonly ESC=""
    readonly GREEN=""
    readonly BLUE=""
    readonly CYAN=""
    readonly YELLOW=""
    readonly PURPLE=""
    readonly RED=""
    readonly GRAY=""
    readonly BOLD=""
    readonly NC=""
else
    readonly ESC=$'\033'
    readonly GREEN="${ESC}[0;32m"
    readonly BLUE="${ESC}[1;34m"
    readonly CYAN="${ESC}[0;36m"
    readonly YELLOW="${ESC}[0;33m"
    readonly PURPLE="${ESC}[0;35m"
    readonly RED="${ESC}[0;31m"
    readonly GRAY="${ESC}[0;2m"
    readonly BOLD="${ESC}[1m"
    readonly NC="${ESC}[0m"
fi
unset hop_color

# ============================================================================
# Icon Definitions
# ============================================================================
# Write UTF-8 icons as bytes so Bash 3.2 parses this file in any locale.
readonly ICON_SUCCESS=$'\342\234\223' # ✓
readonly ICON_ERROR=$'\342\232\240'   # ⚠
readonly ICON_WARNING=$'\342\227\216' # ◎
readonly ICON_EMPTY=$'\342\227\213'   # ○
readonly ICON_LIST=$'\342\200\242'    # •
readonly ICON_SUBLIST=$'\342\206\263' # ↳

shopt -s nullglob

# Global state written by load_script_names / resolve_script
SCRIPT_NAMES=()
RESOLVED_NAME=''

# Scratch files registered by commands; the entrypoint's EXIT trap removes them
# so an interrupted command never leaves a half-written script behind.
HOP_TEMP_FILES=()
HOP_TEMP_DIRS=()

cleanup_temp_files() {
    local file dir
    for file in ${HOP_TEMP_FILES[@]+"${HOP_TEMP_FILES[@]}"}; do
        [ -n "$file" ] && rm -f -- "$file"
    done
    for dir in ${HOP_TEMP_DIRS[@]+"${HOP_TEMP_DIRS[@]}"}; do
        [ -n "$dir" ] && rm -rf -- "$dir"
    done
}

# ============================================================================
# Validation
# ============================================================================

# Script name: starts with alphanumeric, then alphanumeric, dot, underscore, dash.
is_valid_name() {
    local name=$1
    [[ "$name" =~ ^[A-Za-z0-9][A-Za-z0-9._-]*$ ]]
}

# SSH port: decimal digits only, 1-65535.
is_valid_port() {
    local port=$1
    [[ "$port" =~ ^[0-9]+$ ]] || return 1
    [ "${#port}" -le 5 ] || return 1
    port=$((10#$port))
    [ "$port" -ge 1 ] && [ "$port" -le 65535 ]
}

# Login user: alphanumeric, dot, underscore, dash.
is_valid_user() {
    local user=$1
    [[ "$user" =~ ^[A-Za-z0-9._-]+$ ]]
}

# Host name or IPv4: no spaces or slashes, never starts with '-'.
# Rejecting a leading '-' keeps the address from being parsed as an ssh option
# such as -o ProxyCommand=...
is_valid_host() {
    local host=$1
    [ "${#host}" -ge 1 ] && [ "${#host}" -le 253 ] || return 1
    [[ "$host" =~ ^[A-Za-z0-9][A-Za-z0-9.-]*$ ]]
}

# ============================================================================
# Script Discovery
# ============================================================================

# Load all ssh-* script names (without the ssh- prefix) into SCRIPT_NAMES.
# Relies on nullglob so an empty directory yields zero iterations.
load_script_names() {
    local file
    SCRIPT_NAMES=()
    for file in "${SCRIPTS_DIR}"/ssh-*; do
        [ -f "$file" ] || continue
        SCRIPT_NAMES+=("${file##*/ssh-}")
    done
}

# Resolve a name, index or ssh-<name> input to a script name in RESOLVED_NAME.
# Exact name match wins; all-digit input is then treated as the list index
# (10# keeps 08/09 from being read as octal).
resolve_script() {
    local input=$1
    local index

    if [[ "$input" == ssh-* ]] && [ -f "${SCRIPTS_DIR}/${input}" ]; then
        RESOLVED_NAME=${input#ssh-}
        return 0
    fi

    if is_valid_name "$input" && [ -f "${SCRIPTS_DIR}/ssh-${input}" ]; then
        RESOLVED_NAME=$input
        return 0
    fi

    if [[ "$input" =~ ^[0-9]+$ ]]; then
        load_script_names
        index=$((10#${input} - 1))
        if [ "$index" -ge 0 ] && [ "$index" -lt "${#SCRIPT_NAMES[@]}" ]; then
            RESOLVED_NAME=${SCRIPT_NAMES[$index]}
            return 0
        fi
        if [ "${#SCRIPT_NAMES[@]}" -eq 0 ]; then
            die "Invalid index: ${input} (no scripts found)"
        fi
        die "Invalid index: ${input} (valid range: 1-${#SCRIPT_NAMES[@]})"
    fi

    die "Script not found: ssh-${input}"
}

# Ensure the script directory exists with mode 700.
ensure_scripts_dir() {
    if [ -d "$SCRIPTS_DIR" ]; then
        return 0
    fi
    if ! mkdir -p -- "$SCRIPTS_DIR"; then
        die "Failed to create scripts directory: ${SCRIPTS_DIR}"
    fi
    # BSD chmod on macOS does not accept '--', so pass the path directly.
    if ! chmod 700 "$SCRIPTS_DIR"; then
        die "Failed to set directory permissions 700: ${SCRIPTS_DIR}"
    fi
}

# ============================================================================
# Script Metadata
# ============================================================================

# Parse the ssh target from a script into SCRIPT_TARGET_USER,
# SCRIPT_TARGET_HOST and SCRIPT_TARGET_PORT. Structured scripts read the
# `# hop-*` metadata block; legacy scripts parse their spawn/exec ssh line.
load_script_target() {
    local file=$1
    SCRIPT_TARGET_USER=""
    SCRIPT_TARGET_HOST=""
    SCRIPT_TARGET_PORT=""
    [ -f "$file" ] || return 0

    if grep -q '^# hop-profile: 1$' "$file"; then
        local parsed
        parsed=$(awk '
            /^# hop-user: / { sub(/^# hop-user: /, ""); user = $0 }
            /^# hop-host: / { sub(/^# hop-host: /, ""); host = $0 }
            /^# hop-port: / { sub(/^# hop-port: /, ""); port = $0 }
            END { printf "%s\n%s\n%s\n.\n", user, host, port }
        ' "$file")
        local sentinel=""
        {
            IFS= read -r SCRIPT_TARGET_USER
            IFS= read -r SCRIPT_TARGET_HOST
            IFS= read -r SCRIPT_TARGET_PORT
            IFS= read -r sentinel
        } <<< "$parsed"
        return 0
    fi

    local parsed
    parsed=$(awk '
        host == "" && /^[[:space:]]*(spawn|exec)[[:space:]]+/ {
            # Tokens 1 and 2 are "spawn"/"exec" and the ssh binary path.
            for (i = 3; i <= NF; i++) {
                if ($i == "-p" || $i == "-P") {
                    port = $(i + 1)
                    i++
                    continue
                }
                if ($i == "-l") {
                    user = $(i + 1)
                    i++
                    continue
                }
                if ($i == "-o" || $i == "-i" || $i == "-F" || $i == "-J" || $i == "-L" || $i == "-R" || $i == "-D") {
                    i++
                    continue
                }
                if ($i ~ /@/ && $i !~ /^-/) {
                    split($i, parts, "@")
                    if (user == "") {
                        user = parts[1]
                    }
                    host = parts[2]
                    break
                }
                if ($i !~ /^-/ && host == "") {
                    # A bare host is valid when -l supplied the user.
                    host = $i
                    break
                }
            }
        }
        END {
            # The sentinel preserves empty fields when command substitution
            # strips trailing newlines.
            printf "%s\n%s\n%s\n.\n", user, host, port
        }
    ' "$file")
    local sentinel=""
    {
        IFS= read -r SCRIPT_TARGET_USER
        IFS= read -r SCRIPT_TARGET_HOST
        IFS= read -r SCRIPT_TARGET_PORT
        IFS= read -r sentinel
    } <<< "$parsed"
}

# Parse a script into SCRIPT_HOST and SCRIPT_NOTE.
# SCRIPT_HOST is the target host (with a non-default port appended) from the
# ssh spawn/exec line; SCRIPT_NOTE is the `# hop-comment:` metadata line.
load_script_metadata() {
    local file=$1
    SCRIPT_HOST=""
    SCRIPT_NOTE=""
    [ -f "$file" ] || return 0

    load_script_target "$file"
    if [ -n "$SCRIPT_TARGET_HOST" ]; then
        SCRIPT_HOST="$SCRIPT_TARGET_HOST"
        if [ -n "$SCRIPT_TARGET_PORT" ] && [ "$SCRIPT_TARGET_PORT" != "22" ]; then
            SCRIPT_HOST="${SCRIPT_HOST}:${SCRIPT_TARGET_PORT}"
        fi
    fi

    SCRIPT_NOTE=$(awk '
        /^# hop-comment: / {
            sub(/^# hop-comment: /, "")
            print
            exit
        }
    ' "$file")
}

# Print "host - comment" (or whichever part exists) for a script file.
script_summary() {
    local file=$1
    load_script_metadata "$file"
    local summary="$SCRIPT_HOST"
    if [ -n "$SCRIPT_NOTE" ]; then
        if [ -n "$summary" ]; then
            summary="${summary} - ${SCRIPT_NOTE}"
        else
            summary="${SCRIPT_NOTE}"
        fi
    fi
    printf '%s\n' "$summary"
}

# Print the width of the longest script name among SCRIPT_NAMES.
script_label_width() {
    local width=0 name len
    for name in "${SCRIPT_NAMES[@]}"; do
        len=${#name}
        if [ "$len" -gt "$width" ]; then
            width=$len
        fi
    done
    echo "$width"
}
