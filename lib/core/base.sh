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

readonly HOP_VERSION="1.0.0"
readonly HOP_TAGLINE="Smarter SSH, one hop away."

SCRIPTS_DIR="${HOP_SCRIPTS_DIR:-$HOME/.ssh/scripts}"
SSH_DIR="${HOP_SSH_DIR:-$HOME/.ssh}"
readonly EXPECT_BIN="${HOP_EXPECT_BIN:-/usr/bin/expect}"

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

readonly SECURITY_BIN="/usr/bin/security"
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
readonly ICON_ARROW=$'\342\236\244'   # ➤

shopt -s nullglob

# Global state written by load_script_names / resolve_script
SCRIPT_NAMES=()
RESOLVED_NAME=''

# Scratch files registered by commands; the entrypoint's EXIT trap removes them
# so an interrupted command never leaves a half-written script behind.
HOP_TEMP_FILES=()

cleanup_temp_files() {
    local file
    for file in ${HOP_TEMP_FILES[@]+"${HOP_TEMP_FILES[@]}"}; do
        [ -n "$file" ] && rm -f -- "$file"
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

# Parse a script into SCRIPT_HOST and SCRIPT_NOTE.
# SCRIPT_HOST is the target host (with a non-default port appended) from the
# ssh spawn/exec line; SCRIPT_NOTE is the `# hop-comment:` metadata line.
load_script_metadata() {
    local file=$1
    SCRIPT_HOST=""
    SCRIPT_NOTE=""
    [ -f "$file" ] || return 0

    local parsed
    parsed=$(awk '
        /^# hop-comment: / && note == "" {
            note = $0
            sub(/^# hop-comment: /, "", note)
        }
        host == "" && /^[[:space:]]*(spawn|exec)[[:space:]]+/ {
            for (i = 1; i <= NF; i++) {
                if ($i == "-p" || $i == "-P") {
                    port = $(i + 1)
                    i++
                    continue
                }
                if ($i ~ /@/ && $i !~ /^-/) {
                    split($i, parts, "@")
                    host = parts[2]
                    break
                }
            }
        }
        END {
            if (host != "" && port != "" && port != "22") {
                host = host ":" port
            }
            # The trailing sentinel keeps the empty note line when command
            # substitution strips trailing newlines.
            printf "%s\n%s\n.\n", host, note
        }
    ' "$file")
    local sentinel=""
    {
        IFS= read -r SCRIPT_HOST
        IFS= read -r SCRIPT_NOTE
        IFS= read -r sentinel
    } <<< "$parsed"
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

# Print the width of the longest ssh-<name> label among SCRIPT_NAMES.
script_label_width() {
    local width=0 name len
    for name in "${SCRIPT_NAMES[@]}"; do
        len=$(( ${#name} + 4 ))
        if [ "$len" -gt "$width" ]; then
            width=$len
        fi
    done
    echo "$width"
}
