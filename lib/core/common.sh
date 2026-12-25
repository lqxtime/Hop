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
source "$HOP_LIB_DIR/core/settings.sh"
settings_load
source "$HOP_LIB_DIR/core/prefs.sh"
source "$HOP_LIB_DIR/core/keyring.sh"
source "$HOP_LIB_DIR/core/format.sh"
source "$HOP_LIB_DIR/core/visual.sh"
source "$HOP_LIB_DIR/core/input.sh"
source "$HOP_LIB_DIR/core/remote.sh"
source "$HOP_LIB_DIR/core/status_data.sh"
source "$HOP_LIB_DIR/core/status_async.sh"
source "$HOP_LIB_DIR/core/diag_async.sh"
source "$HOP_LIB_DIR/core/status_parse.sh"
source "$HOP_LIB_DIR/core/status_health.sh"
source "$HOP_LIB_DIR/core/status_lanes.sh"
source "$HOP_LIB_DIR/core/status_workload.sh"
source "$HOP_LIB_DIR/core/status_render.sh"
source "$HOP_LIB_DIR/core/status_detail_header.sh"
source "$HOP_LIB_DIR/core/status_detail.sh"
source "$HOP_LIB_DIR/core/ui.sh"

source "$HOP_LIB_DIR/commands/create.sh"
source "$HOP_LIB_DIR/commands/ai.sh"
source "$HOP_LIB_DIR/commands/ai_diagnose.sh"
source "$HOP_LIB_DIR/commands/picker.sh"
source "$HOP_LIB_DIR/commands/list.sh"
source "$HOP_LIB_DIR/commands/edit.sh"
source "$HOP_LIB_DIR/commands/delete.sh"
source "$HOP_LIB_DIR/commands/comment.sh"
source "$HOP_LIB_DIR/commands/backup.sh"
source "$HOP_LIB_DIR/commands/restore.sh"
source "$HOP_LIB_DIR/commands/completion.sh"
source "$HOP_LIB_DIR/commands/status.sh"
source "$HOP_LIB_DIR/commands/monitor.sh"
source "$HOP_LIB_DIR/commands/doctor.sh"
source "$HOP_LIB_DIR/commands/form.sh"
source "$HOP_LIB_DIR/commands/form_render.sh"
source "$HOP_LIB_DIR/commands/form_flow.sh"
source "$HOP_LIB_DIR/commands/settings.sh"
source "$HOP_LIB_DIR/commands/menu.sh"
