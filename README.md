# cx-cli

> Codex CLI 中转站 / API Key 快速切换工具 —— 并彻底修复切换后 `/resume` 历史会话消失的问题。

[![License: MIT](https://img.shields.io/badge/License-MIT-yellow.svg)](./LICENSE)
[![Shell: Bash](https://img.shields.io/badge/Shell-Bash-green.svg)](https://www.gnu.org/software/bash/)

## 这个工具解决什么问题

如果你用 Codex CLI 接第三方中转站，大概遇到过这个现象：

> 换了一个中转站（或换了登录的 GPT 账号），再进 `/resume`，**之前的历史会话全没了**。

很多人以为会话被删了。**其实一条都没丢** —— 是被过滤掉看不见了。

### 根因

Codex 把会话 rollout 存在 `~/.codex/sessions/**/*.jsonl`，并在
`~/.codex/state_5.sqlite` 的 `threads` 表维护索引。每条会话都记录创建时的
`model_provider`。在 Codex CLI 0.146.0 中，resume picker 实测会同时按
provider 和 cwd 过滤：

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

对应源码可见 [thread list 的默认 provider filter](https://github.com/openai/codex/blob/rust-v0.146.0/codex-rs/app-server/src/request_processors/thread_processor.rs#L4463-L4474)
和 [SQLite 查询构造](https://github.com/openai/codex/blob/rust-v0.146.0/codex-rs/state/src/runtime/threads.rs#L1289-L1300)。

如果每个中转站使用不同 provider id，会话就被切成互不可见的若干个桶。
另外，Codex 会从 JSONL rollout 修复 SQLite 索引，所以只执行
`UPDATE threads SET model_provider=...` 不是持久修复，下次扫描后旧值会回来。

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

同时 `cx use` 会原子更新 JSONL 中的 `session_meta.model_provider` 和 SQLite
索引；运行中仍被 Codex 打开的 rollout 会跳过，关闭后下次同步再处理。于是：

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

安装脚本会把 `cx` 装到 `~/.local/bin/`、安装 bash 补全和可更新的 shell
wrapper，并在 shell rc 中加入一条加载入口。

## 快速开始

```bash
# 把当前 codex 配置导入为第一个 profile
cx import relay-a

# 添加更多中转站
cx add relay-b --key sk-xxx --url https://relay-b.example.com/v1 --tag prod

# 切换默认 profile（当前 shell 与之后启动的新 Codex 立即生效）
cx use relay-b

# 检查会话可见性
cx doctor
```

`cx doctor` 输出应该是：

```
── cx 体检 ──
✓ config.toml 存在
✓ model_provider = cx（正确）
✓ rollout/SQLite 一致：46 条，provider=cx
```

## 命令

| 命令 | 说明 |
|---|---|
| `cx list [--tag <TAG>]` | 列出所有 profile（可按标签过滤） |
| `cx current` | 查看当前激活的 profile 与会话可见性 |
| `cx add <名称> --key <KEY> --url <URL> [--tag <TAG>] [--wire <API>]` | 添加中转站 |
| `cx use [名称] [--no-restart]` | 切换（无参数时用 fzf 交互选择）；默认同时重启 app-server daemon，`--no-restart` 跳过 |
| `cx edit <名称> --key\|--url\|--tag\|--wire <值>` | 就地修改属性 |
| `cx test [名称]` | 测试连通性 |
| `cx run <名称> [--resume] [-- <codex 参数>]` | 用指定 profile 启动独立 Codex，不改全局配置 |
| `cx exec <名称> -- <命令>` | 临时使用某 profile 执行命令，不改全局配置 |
| `cx ps` | 查看运行中的 Codex、启动 profile、session 和 cwd |
| `cx rm <名称>` | 删除（删除前自动备份到 `~/.cx-profiles/backups/rm-*.json`，可用 `cx import-file` 恢复） |
| `cx rename <旧名> <新名>` | 重命名 |
| `cx show <名称>` | 查看详情 |
| `cx export [--file <路径>]` | 导出 profiles |
| `cx import-file <路径>` | 从文件导入（合并模式） |
| `cx import [名称]` | 把当前 codex 配置导入为 profile |
| `cx backup` | 备份配置与会话数据库 |
| `cx doctor` | 体检 + 会话可见性检查 |
| `cx fix` | 归一历史会话，修复 `/resume` 看不到的问题 |
| `cx sync-history [--quiet]` | 按当前 provider 同步 rollout 与 SQLite |
| `cx update` | 从 GitHub 更新 |

### 示例

```bash
cx add relay-b --key sk-xxx --url https://relay-b.example.com/v1 --tag prod
cx add relay-a   --key sk-yyy --url https://relay-a.example.com/v1   --tag dev

cx use                          # fzf 交互选择
cx list --tag dev               # 按标签过滤
cx edit relay-b --key sk-new  # 换 key（若是当前 profile 会自动重新应用）
cx exec relay-a -- codex "你好" # 临时用另一个中转站，不改全局
cx run relay-a                 # 独立 Codex，适合多终端并行使用不同 API
cx run relay-b --resume        # 用 relay-b 打开跨目录历史 picker
cx ps                          # 查看每个运行中 Codex 启动时的 profile
cx export --file backup.json    # 备份
```

## 从旧配置迁移

如果你之前已经用过多个 provider，历史会话已经分桶了，跑一次：

```bash
cx fix        # 自动备份后，把所有历史会话归一到 provider=cx
cx doctor     # 复查
```

`cx fix` 在修改前会创建 SQLite 一致性快照和 rollout 快照到
`~/.codex/_cx_backup_<时间戳>/`，并把逐文件 provider 变更清单写到
`~/.cx-profiles/history-provider-backups/`。

## 工作原理

`cx use <名称>` 做五件事：

1. **改写 `~/.codex/config.toml`** —— 只替换 `[model_providers.cx]` 段里的 `base_url` / `wire_api`，其余配置（`features` / `projects` / `tui` 等）原样保留
2. **改写 `~/.codex/auth.json`** —— 写入该 profile 的 API Key
3. **写 `~/.cx-profiles/env.sh`** —— 导出 `OPENAI_API_KEY` / `OPENAI_BASE_URL`，由 shell wrapper 立即 source
4. **归一历史会话** —— 同时更新 rollout JSONL 与 `threads.model_provider`
5. **重启 app-server daemon（如在运行）** —— 见下文「app-server daemon」

### “立即生效”具体指什么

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

调用真正的 `cx` 后立即 `source env.sh`，所以当前 shell 和之后启动的 Codex
无需新开终端就会使用新 profile。已经运行的 Codex 是另一回事，见下一节。

## 运行中的 Codex 能否无缝热切换

结论：**不能在同一个运行中 Codex 会话里原地切换 provider/base URL。**
它可以继续稳定使用旧 profile；新启动的 Codex 才使用新 profile。

Codex 0.146.0 源码中，`ModelClient::new` 明确要求 provider 等参数在整个
session 生命周期内稳定；`refresh_runtime_config` 只刷新允许热更新的用户配置，
保留 `SessionConfiguration.provider`。App Server 的配置重载因此也不能完成
provider 热切换。参见 [session-scoped ModelClient](https://github.com/openai/codex/blob/rust-v0.146.0/codex-rs/core/src/client.rs#L420-L466)
与 [runtime config refresh](https://github.com/openai/codex/blob/rust-v0.146.0/codex-rs/core/src/session/mod.rs#L1638-L1686)。实测结果一致：

| 实验 | 结果 |
|---|---|
| 进程启动时 `base_url` 指向 A，运行中改成 B | 后续重试**仍打 A** |
| 同一 TUI 存活，切换配置后**发起新一轮对话** | **仍打 A** |

`base_url` 在进程启动时读入内存后就固化了，新一轮对话也不会重读 `config.toml`（进程也不持有该文件的 fd，读完即关）。

向进程发送 `SIGHUP` 也不是 reload：App Server 把它当作优雅关闭信号。
`cx` 不会杀用户自己启动的 codex 进程，也不会向另一个终端注入按键（app-server daemon 例外，见下节）。

### app-server daemon

新版 Codex（实测 0.177.4）的交互 TUI 不再自己请求模型，而是连到一个常驻的
`codex app-server --managed-daemon` 进程，由它发请求。这个 daemon 的
`OPENAI_API_KEY` 来自**它启动时的环境变量**，之后改 `config.toml` / `auth.json`
都不会刷新。若不重启，切换后的组合会变成「新 profile 的 `base_url` + 旧 profile 的 key」，
TUI 报 `Invalid token`，而 `codex exec`（不走 daemon）却正常，非常难排查。

因此 `cx use`（以及修改当前 profile 的 `cx edit`）在发现 daemon 的 key/base_url
与目标 profile 不一致时，会带着新 profile 的环境变量执行
`codex app-server daemon restart`，并校验新 daemon 进程确实拿到了新 key；一致时跳过。
重启会中断连在 daemon 上、正在进行中的交互 turn，已打开的 TUI 若报错，退出后
`codex resume` 即可。不想重启时用 `cx use <名称> --no-restart` 或设置
`CX_NO_DAEMON_RESTART=1`。`cx ps` 会单独显示 daemon 当前使用的 profile。

因此 `cx use` 检测到 Codex 在运行时，会明确区分旧进程和新进程：

```
! 检测到 2 个正在运行的 codex 进程
  它们会继续使用启动时的 profile，不会被本次切换打断或热切换。
  新启动的 codex 才会使用当前 profile；运行 cx ps 可查看进程。
```

两个终端需要同时使用不同 API 时，不要来回修改全局默认值，直接运行：

```bash
cx run relay-a
cx run relay-b
```

两个进程各自在启动时固定 profile，互不影响。要让**同一对话**换 API，安全流程是：

1. 等旧进程当前 turn 完成。
2. 退出旧 Codex。
3. 在新终端运行 `cx run relay-b --resume`，选择该会话继续。

不要让两个 Codex 进程同时 resume 并写入同一个 session JSONL。

## 次要限制：cwd 也参与过滤

`/resume` 的查询还会按 cwd 过滤。安装后的 shell wrapper 会让命令行
`codex resume` 默认添加 `--all`；在已打开 TUI 的 `/resume` picker 中，可用方向键
把 `Filter: Cwd` 切到 `All`。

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
| `~/.cx-profiles/shell-wrapper.sh` | 可随升级覆盖的 shell 集成 |
| `~/.cx-profiles/backups/` | `cx backup` 的备份 |
| `~/.cx-profiles/history-provider-backups/` | provider 归一变更清单 |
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
- `cx ps` 的 profile/session/cwd 详情需要 Linux `/proc`；macOS 仍可查看 PID/TTY
- 表结构 `state_5.sqlite` 与过滤逻辑可能随 codex 版本变化，升级后如遇异常请先跑 `cx doctor`

## 测试

```bash
tests/test.sh
```

集成测试使用临时 `HOME`，覆盖 rollout/SQLite 同步、幂等性、运行中 rollout
保护、独立 profile 参数注入，以及 `cx run --resume`。

## 致谢

姊妹项目：[cc-cli](https://github.com/Evan-Huang-yf/cc-cli) —— Claude Code 的账号切换工具，`cx` 的命令设计与之对齐。

## License

[MIT](./LICENSE)
