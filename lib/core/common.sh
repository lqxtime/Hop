#!/bin/bash
# hop - Common Functions Library
# Main entry point that loads all core and command modules.

set -euo pipefail

if [[ -n "${HOP_COMMON_LOADED:-}" ]]; then
    return 0
fi
readonly HOP_COMMON_LOADED=1

_hop_src="${BASH_SOURCE[0]}"
_hop_core_dir="$(cd "$(dirname "$_hop_src")" && pwd -P)"
HOP_LIB_DIR="$(cd "$_hop_core_dir/.." && pwd -P)"
unset _hop_src _hop_core_dir

source "$HOP_LIB_DIR/core/base.sh"
source "$HOP_LIB_DIR/core/log.sh"
source "$HOP_LIB_DIR/core/keyring.sh"
source "$HOP_LIB_DIR/core/ui.sh"

source "$HOP_LIB_DIR/commands/create.sh"
source "$HOP_LIB_DIR/commands/list.sh"
source "$HOP_LIB_DIR/commands/show.sh"
source "$HOP_LIB_DIR/commands/edit.sh"
source "$HOP_LIB_DIR/commands/delete.sh"
source "$HOP_LIB_DIR/commands/comment.sh"
source "$HOP_LIB_DIR/commands/backup.sh"
source "$HOP_LIB_DIR/commands/restore.sh"
source "$HOP_LIB_DIR/commands/completion.sh"
source "$HOP_LIB_DIR/commands/menu.sh"
