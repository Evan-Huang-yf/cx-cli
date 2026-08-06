#!/usr/bin/env bash
# cx-cli 卸载脚本
set -euo pipefail

GREEN='\033[0;32m'; YELLOW='\033[1;33m'; BOLD='\033[1m'; NC='\033[0m'
BIN="$HOME/.local/bin/cx"
PROFILES_DIR="$HOME/.cx-profiles"

echo -e "${BOLD}卸载 cx-cli${NC}"

[ -f "$BIN" ] && rm -f "$BIN" && echo -e "  ${GREEN}✓${NC} 已删除 $BIN"
[ -f "$PROFILES_DIR/shell-wrapper.sh" ] && rm -f "$PROFILES_DIR/shell-wrapper.sh"

# 清理 shell wrapper
for RCFILE in "$HOME/.bashrc" "$HOME/.zshrc"; do
    [ -f "$RCFILE" ] || continue
    if grep -qF '# cx-cli: Codex 中转站切换工具' "$RCFILE" 2>/dev/null; then
        tmp=$(mktemp)
        awk '
            /^# cx-cli: Codex 中转站切换工具$/ { pending=1; next }
            pending {
                if (/shell-wrapper\.sh/) { pending=0; next }
                pending=0; legacy=1; next
            }
            legacy {
                if (/^}$/) legacy=0
                next
            }
            { print }
        ' "$RCFILE" > "$tmp"
        mv "$tmp" "$RCFILE"
        echo -e "  ${GREEN}✓${NC} 已从 $(basename "$RCFILE") 移除 wrapper"
    fi
done

echo
echo -e "  ${YELLOW}!${NC} 配置目录保留在 $PROFILES_DIR"
echo -e "     如需彻底删除：${BOLD}rm -rf $PROFILES_DIR${NC}"
echo -e "  ${YELLOW}!${NC} ~/.codex/config.toml 未改动，codex 仍可正常使用"
echo
