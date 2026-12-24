#!/bin/bash
# Hopper - Logging
# Terminal message helpers. Errors go to stderr, status lines to stdout.

set -euo pipefail

if [[ -n "${HOP_LOG_LOADED:-}" ]]; then
    return 0
fi
readonly HOP_LOG_LOADED=1

log_info() {
    echo -e "${BLUE}$1${NC}"
}

log_success() {
    echo -e "  ${GREEN}${ICON_SUCCESS}${NC} $1"
}

log_warning() {
    echo -e "${YELLOW}$1${NC}"
}

log_error() {
    echo -e "${YELLOW}${ICON_ERROR}${NC} $1" >&2
}

# Report an error and stop the current command.
die() {
    log_error "$*"
    exit 1
}
