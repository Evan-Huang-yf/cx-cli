#!/usr/bin/env bash
# cx-cli 安装脚本
set -euo pipefail

GREEN='\033[0;32m'; YELLOW='\033[1;33m'; BOLD='\033[1m'; NC='\033[0m'
SRC_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
BIN_DIR="$HOME/.local/bin"
PROFILES_DIR="$HOME/.cx-profiles"

mkdir -p "$BIN_DIR"
install -m 755 "$SRC_DIR/cx" "$BIN_DIR/cx"
echo -e "  ${GREEN}✓${NC} 已安装 cx → $BIN_DIR/cx"

# 安装 bash 补全
if [ -f "$SRC_DIR/completions/cx.bash" ]; then
    mkdir -p "$HOME/.bash_completion.d"
    install -m 644 "$SRC_DIR/completions/cx.bash" "$HOME/.bash_completion.d/cx"
    echo -e "  ${GREEN}✓${NC} 已安装 bash 补全"
fi

# Shell 集成单独安装，后续更新可直接覆盖，不必反复改写 rc 文件。
mkdir -p "$PROFILES_DIR"
chmod 700 "$PROFILES_DIR" 2>/dev/null || true
install -m 600 "$SRC_DIR/shell/cx-wrapper.sh" "$PROFILES_DIR/shell-wrapper.sh"
echo -e "  ${GREEN}✓${NC} 已安装可更新的 shell wrapper"

# 选择 rc 文件
if [ -n "${ZSH_VERSION:-}" ] || [[ "${SHELL:-}" == *zsh ]]; then
    RCFILE="$HOME/.zshrc"; USER_SHELL="zsh"
else
    RCFILE="$HOME/.bashrc"; USER_SHELL="bash"
fi

SOURCE_LINE='[ -f "$HOME/.cx-profiles/shell-wrapper.sh" ] && source "$HOME/.cx-profiles/shell-wrapper.sh"'
if grep -qF "$SOURCE_LINE" "$RCFILE" 2>/dev/null; then
    echo -e "  ${GREEN}✓${NC} shell wrapper 入口已存在于 $(basename "$RCFILE")"
else
    # 从旧版本迁移：旧安装把完整函数直接写进 rc，先移除旧块再添加可更新入口。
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
        echo -e "  ${GREEN}✓${NC} 已迁移旧版 shell wrapper"
    fi
    cat >> "$RCFILE" << 'RCBLOCK'

# cx-cli: Codex 中转站切换工具
[ -f "$HOME/.cx-profiles/shell-wrapper.sh" ] && source "$HOME/.cx-profiles/shell-wrapper.sh"
RCBLOCK
    echo -e "  ${GREEN}✓${NC} 已添加 shell wrapper 入口到 $(basename "$RCFILE")"
fi

# PATH 检查
case ":$PATH:" in
    *":$BIN_DIR:"*) ;;
    *) echo -e "  ${YELLOW}!${NC} $BIN_DIR 不在 PATH 中，请加入后重试" ;;
esac

echo
echo -e "  ${BOLD}安装完成${NC}，执行以下命令启用："
echo -e "     ${BOLD}source $RCFILE${NC}"
echo
echo -e "  快速开始："
echo -e "     cx import niuwa88      # 导入当前配置"
echo -e "     cx add mytokenpi https://mytokenpi.com/v1 sk-xxx"
echo -e "     cx use mytokenpi"
echo
