#!/usr/bin/env bash
# cx-cli 安装脚本
set -euo pipefail

GREEN='\033[0;32m'; YELLOW='\033[1;33m'; BOLD='\033[1m'; NC='\033[0m'
SRC_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
BIN_DIR="$HOME/.local/bin"

mkdir -p "$BIN_DIR"
install -m 755 "$SRC_DIR/cx" "$BIN_DIR/cx"
echo -e "  ${GREEN}✓${NC} 已安装 cx → $BIN_DIR/cx"

# 安装 bash 补全
if [ -f "$SRC_DIR/completions/cx.bash" ]; then
    mkdir -p "$HOME/.bash_completion.d"
    install -m 644 "$SRC_DIR/completions/cx.bash" "$HOME/.bash_completion.d/cx"
    echo -e "  ${GREEN}✓${NC} 已安装 bash 补全"
fi

# 选择 rc 文件
if [ -n "${ZSH_VERSION:-}" ] || [[ "${SHELL:-}" == *zsh ]]; then
    RCFILE="$HOME/.zshrc"; USER_SHELL="zsh"
else
    RCFILE="$HOME/.bashrc"; USER_SHELL="bash"
fi

MARKER="# cx-cli: Codex 中转站切换工具"
if grep -qF "$MARKER" "$RCFILE" 2>/dev/null; then
    echo -e "  ${GREEN}✓${NC} shell wrapper 已存在于 $(basename "$RCFILE")"
else
    cat >> "$RCFILE" << 'RCBLOCK'

# cx-cli: Codex 中转站切换工具
[ -f "$HOME/.cx-profiles/env.sh" ] && source "$HOME/.cx-profiles/env.sh"
[ -f "$HOME/.bash_completion.d/cx" ] && source "$HOME/.bash_completion.d/cx"
cx() {
    command cx "$@"
    local ret=$?
    # 切换后立刻把新变量注入当前 shell —— 无需手动 source
    [ -f "$HOME/.cx-profiles/env.sh" ] && source "$HOME/.cx-profiles/env.sh"
    return $ret
}
RCBLOCK
    echo -e "  ${GREEN}✓${NC} 已添加 cx wrapper 到 $(basename "$RCFILE")"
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
