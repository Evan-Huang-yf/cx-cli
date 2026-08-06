# cx-cli

> Codex CLI 中转站 / API Key 快速切换工具 —— 并彻底修复切换后 `/resume` 历史会话消失的问题。

[![License: MIT](https://img.shields.io/badge/License-MIT-yellow.svg)](./LICENSE)
[![Shell: Bash](https://img.shields.io/badge/Shell-Bash-green.svg)](https://www.gnu.org/software/bash/)

## 这个工具解决什么问题

如果你用 Codex CLI 接第三方中转站，大概遇到过这个现象：

> 换了一个中转站（或换了登录的 GPT 账号），再进 `/resume`，**之前的历史会话全没了**。

很多人以为会话被删了。**其实一条都没丢** —— 是被过滤掉看不见了。

### 根因

Codex 把会话索引存在 `~/.codex/state_5.sqlite` 的 `threads` 表，每条会话记录了创建时所用的 `model_provider`。`/resume` 的列表查询里有这么一段（硬编码在官方二进制中）：

```sql
SELECT ... FROM threads
WHERE 1 = 1
  AND threads.archived = 0
  AND threads.model_provider IN (...)   -- ← 元凶
  AND threads.cwd IN (...)
```

官方甚至为它建了专用索引：

```sql
CREATE INDEX idx_threads_provider ON threads(model_provider);
```

这说明按 provider 隔离会话是**刻意的产品设计**，不是 bug —— 大概是担心跨 provider 恢复会话时消息格式不兼容（比如 `wire_api` 从 `responses` 换成 `chat`，reasoning item 无法回放）。

对官方用户没问题，因为他们一辈子只有一个 `openai` provider。但如果你在多个中转站之间切换，每个中转站一个 provider id，**会话就被切成了互不可见的若干个桶**。

实测某台机器上的分布：

| model_provider | 会话数 |
|---|---|
| openai | 21 |
| relay-a | 8 |
| relay-b | 6 |
| relay-c | 5 |

当前 provider 是 `relay-a` 时，`/resume` 只能看到 8 条，另外 32 条"消失"了。

### 解法

既然 `model_provider` 是分区键，那就**让它永远只有一个值**。

`cx` 把 provider id 恒定为 `cx`，切换中转站时只改 `base_url` 和 API Key，provider id 永不变动：

```toml
model_provider = "cx"          # 永远不变

[model_providers.cx]
name = "cx"
base_url = "https://xxx.com/v1"   # 只改这里
wire_api = "responses"
requires_openai_auth = true
```

同时 `cx use` 会自动把历史会话的 `model_provider` 归一到 `cx`。于是：

- 全部历史会话在任何中转站下都可见
- 以后新增任何中转站，都不会再分桶

## 安装

依赖：`bash` `jq` `python3` `curl`，可选 `fzf`（交互选择）、`git`（自更新）。

```bash
git clone https://github.com/Evan-Huang-yf/cx-cli.git
cd cx-cli
./install.sh
source ~/.bashrc     # 或 ~/.zshrc
```

安装脚本会做三件事：把 `cx` 装到 `~/.local/bin/`、安装 bash 补全、向 shell rc 注入一个 wrapper 函数。

## 快速开始

```bash
# 把当前 codex 配置导入为第一个 profile
cx import relay-a

# 添加更多中转站
cx add relay-b --key sk-xxx --url https://relay-b.example.com/v1 --tag prod

# 切换（立即生效，无需 source）
cx use relay-b

# 检查会话可见性
cx doctor
```

`cx doctor` 输出应该是：

```
── cx 体检 ──
✓ config.toml 存在
✓ model_provider = cx（正确）
✓ 全部 46 条会话均可 /resume
```

## 命令

| 命令 | 说明 |
|---|---|
| `cx list [--tag <TAG>]` | 列出所有 profile（可按标签过滤） |
| `cx current` | 查看当前激活的 profile 与会话可见性 |
| `cx add <名称> --key <KEY> --url <URL> [--tag <TAG>] [--wire <API>]` | 添加中转站 |
| `cx use [名称]` | 切换（无参数时用 fzf 交互选择） |
| `cx edit <名称> --key\|--url\|--tag\|--wire <值>` | 就地修改属性 |
| `cx test [名称]` | 测试连通性 |
| `cx exec <名称> -- <命令>` | 临时使用某 profile 执行命令，不改全局配置 |
| `cx rm <名称>` | 删除 |
| `cx rename <旧名> <新名>` | 重命名 |
| `cx show <名称>` | 查看详情 |
| `cx export [--file <路径>]` | 导出 profiles |
| `cx import-file <路径>` | 从文件导入（合并模式） |
| `cx import [名称]` | 把当前 codex 配置导入为 profile |
| `cx backup` | 备份配置与会话数据库 |
| `cx doctor` | 体检 + 会话可见性检查 |
| `cx fix` | 归一历史会话，修复 `/resume` 看不到的问题 |
| `cx update` | 从 GitHub 更新 |

### 示例

```bash
cx add relay-b --key sk-xxx --url https://relay-b.example.com/v1 --tag prod
cx add relay-a   --key sk-yyy --url https://relay-a.example.com/v1   --tag dev

cx use                          # fzf 交互选择
cx list --tag dev               # 按标签过滤
cx edit relay-b --key sk-new  # 换 key（若是当前 profile 会自动重新应用）
cx exec relay-a -- codex "你好" # 临时用另一个中转站，不改全局
cx export --file backup.json    # 备份
```

## 从旧配置迁移

如果你之前已经用过多个 provider，历史会话已经分桶了，跑一次：

```bash
cx fix        # 自动备份后，把所有历史会话归一到 provider=cx
cx doctor     # 复查
```

`cx fix` 在修改前会自动备份 `state_5.sqlite` 到 `~/.codex/_cx_backup_<时间戳>/`。

## 工作原理

`cx use <名称>` 做四件事：

1. **改写 `~/.codex/config.toml`** —— 只替换 `[model_providers.cx]` 段里的 `base_url` / `wire_api`，其余配置（`features` / `projects` / `tui` 等）原样保留
2. **改写 `~/.codex/auth.json`** —— 写入该 profile 的 API Key
3. **写 `~/.cx-profiles/env.sh`** —— 导出 `OPENAI_API_KEY` / `OPENAI_BASE_URL`，由 shell wrapper 立即 source
4. **归一历史会话** —— 把 `threads.model_provider` 统一为 `cx`

### 为什么切换后立即生效

安装时向 shell rc 注入了一个 wrapper 函数：

```bash
cx() {
    command cx "$@"
    local ret=$?
    # 切换后立刻把新变量注入当前 shell —— 无需手动 source
    [ -f "$HOME/.cx-profiles/env.sh" ] && source "$HOME/.cx-profiles/env.sh"
    return $ret
}
```

调用真正的 `cx` 二进制后立即 `source env.sh`，所以环境变量落在**当前 shell**，不用新开终端。

## 已知限制：运行中的 codex 进程不会自动切换

**切换后，已经在运行的 codex 进程仍会使用旧的中转站，必须重启才生效。**

这不是本工具偷懒，而是 Codex 的架构决定的。实测验证过程（用两个本地假上游服务器，按端口区分配置来源）：

| 实验 | 结果 |
|---|---|
| 进程启动时 `base_url` 指向 A，运行中改成 B | 后续重试**仍打 A** |
| 同一 TUI 存活，切换配置后**发起新一轮对话** | **仍打 A** |

`base_url` 在进程启动时读入内存后就固化了，新一轮对话也不会重读 `config.toml`（进程也不持有该文件的 fd，读完即关）。

二进制里虽然存在 `reload_user_config` 这个内部 Op，但 TUI **没有暴露任何触发入口**（没有 `/reload` 斜杠命令），也不监听 `SIGHUP`。所以"改文件让运行中的进程热切换"这条路在当前版本走不通。

因此 `cx use` 检测到有 codex 在运行时，会明确提示你重启：

```
! 检测到 2 个正在运行的 codex 进程
  base_url 在进程启动时已固化，需重启 codex 才会使用新中转站
  重启后用 /resume 可继续原会话（历史不会丢失）
```

好消息是：因为 provider 恒定，**重启后 `/resume` 能看到全部历史**，直接续上原来的对话即可。

## 次要限制：cwd 也参与过滤

`/resume` 的查询里还有 `AND threads.cwd IN (...)` —— 会话列表也按**工作目录**隔离。这同样是官方设计，`cx` 不改变这个行为。所以在 A 目录看不到 B 目录的会话属于正常现象，与中转站切换无关。

## 安全说明

- `~/.cx-profiles/` 权限 `700`，`profiles.json` 与 `env.sh` 权限 `600`
- **API Key 以明文存储**在 `profiles.json` 中（与 codex 自己的 `auth.json` 一致）
- `cx export` 导出的文件包含明文 Key，注意不要提交到版本库
- 多终端并发写入用 `mkdir` 原子锁保护（兼容 macOS，无需 `flock`）

## 文件位置

| 路径 | 说明 |
|---|---|
| `~/.cx-profiles/profiles.json` | profile 数据 |
| `~/.cx-profiles/env.sh` | 由 cx 生成的环境变量，供 shell wrapper source |
| `~/.cx-profiles/backups/` | `cx backup` 的备份 |
| `~/.codex/config.toml` | codex 主配置（cx 只改 provider 段） |
| `~/.codex/auth.json` | codex 认证 |
| `~/.codex/state_5.sqlite` | codex 会话索引 |

## 卸载

```bash
./uninstall.sh
```

会删除 `cx` 二进制和 shell wrapper。配置目录 `~/.cx-profiles/` 与 `~/.codex/config.toml` 保留，codex 仍可正常使用。

## 兼容性

- 已在 Codex CLI **v0.146.0** 上验证
- Linux / macOS（bash 与 zsh）
- 表结构 `state_5.sqlite` 与过滤逻辑可能随 codex 版本变化，升级后如遇异常请先跑 `cx doctor`

## 致谢

姊妹项目：[cc-cli](https://github.com/Evan-Huang-yf/cc-cli) —— Claude Code 的账号切换工具，`cx` 的命令设计与之对齐。

## License

[MIT](./LICENSE)
