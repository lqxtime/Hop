#!/bin/bash
# hop installer: symlink hop into ~/.local/bin so it is on PATH.

set -euo pipefail

HOP_SOURCE_DIR="$(cd -P "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
TARGET_DIR="${HOP_INSTALL_DIR:-$HOME/.local/bin}"

if [[ ! -f "$HOP_SOURCE_DIR/lib/core/common.sh" ]]; then
    echo "Error: $HOP_SOURCE_DIR does not look like a hop checkout (missing lib/core/common.sh)" >&2
    exit 1
fi

mkdir -p "$TARGET_DIR"
ln -sfn "$HOP_SOURCE_DIR/hop" "$TARGET_DIR/hop"

echo "Installed: $TARGET_DIR/hop -> $HOP_SOURCE_DIR/hop"

case ":$PATH:" in
    *":$TARGET_DIR:"*) ;;
    *)
        echo "Note: $TARGET_DIR is not on PATH. Add this to your shell profile (~/.zshrc or ~/.bashrc):"
        echo "  export PATH=\"$TARGET_DIR:\$PATH\""
        ;;
esac
