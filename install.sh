#!/bin/bash
# Hopper installer: symlink hop into ~/.local/bin so it is on PATH.

set -euo pipefail

HOP_SOURCE_DIR="$(cd -P "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
TARGET_DIR="${HOP_INSTALL_DIR:-$HOME/.local/bin}"

if [[ ! -f "$HOP_SOURCE_DIR/lib/core/common.sh" ]]; then
    echo "错误: $HOP_SOURCE_DIR 不像 Hopper 仓库目录（缺少 lib/core/common.sh）" >&2
    exit 1
fi

mkdir -p "$TARGET_DIR"
ln -sfn "$HOP_SOURCE_DIR/hop" "$TARGET_DIR/hop"

echo "已安装: $TARGET_DIR/hop -> $HOP_SOURCE_DIR/hop"

case ":$PATH:" in
    *":$TARGET_DIR:"*) ;;
    *)
        echo "提示: $TARGET_DIR 不在 PATH 中，请在 ~/.zshrc 中加入:"
        echo "  export PATH=\"$TARGET_DIR:\$PATH\""
        ;;
esac
