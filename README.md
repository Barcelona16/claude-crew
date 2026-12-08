# claude-crew

具名、可 attach、可持久化的 tmux Agent 会话管理器。默认使用 [Claude Code](https://claude.com/claude-code)，也支持 Codex CLI 和 ZCode TUI；模型与密钥路由按引擎分别配置。

## 安装 Crew

```bash
git clone <repo> && cd claude-crew
bash install.sh
crew --help
```

`install.sh` 只安装 Crew 命令并尝试为 Claude Code 配置 statusLine；不会安装 Claude、Codex 或 ZCode。

## 选择并安装引擎

Crew 本身需要 Bash 和 tmux（用于具名持久会话）；还需要安装你实际要运行的 Agent CLI。Claude 是默认引擎，Codex 和 ZCode 是可选项，不需要全部安装。

| 引擎 | 需要预先安装/配置 | Crew 启动方式 |
|---|---|---|
| Claude Code（默认） | Claude Code CLI；如需 Crew 的 CCR 模型路由，再按下文配置 CCR/crew-proxy | `crew my-claude` |
| Codex | Codex CLI、可用的 Codex 登录/认证，以及指向兼容模型网关的 Codex 配置。按 [OpenAI Codex CLI 官方文档](https://learn.chatgpt.com/docs/codex/cli)安装和登录。Crew 不安装 Codex，也不替你生成 Codex 的 `config.toml` | `crew my-codex --agent codex --model glm/GLM-5.2` |
| ZCode | 组织提供的 **ZCode 终端 TUI/CLI**。仅安装 ZCode 桌面 App 不一定包含 Crew 所需的终端 TUI。Node CLI 发行包还需要兼容 `node:sqlite` 的 Node 22+ runtime、`@zcode/tui` 包及 `zcode-builtin.json`；若安装包提供独立 `zcode` 可执行文件，则使用该可执行文件 | `crew my-zcode --agent zcode` |

Codex 若不在 `PATH`，可设置 `CREW_CODEX_BIN` 指定可执行文件。ZCode 默认探测 `PATH` 中的 `zcode`，也会识别 `/opt/zcode` 部署；需要手工指定时可用 `CREW_ZCODE_BIN`，或用 `CREW_ZCODE_CLI` + `CREW_ZCODE_NODE` 指定 `.cjs` 入口和 Node runtime。Node CLI 还可用 `CREW_ZCODE_PROVIDER_CONFIG` 指定内置 provider 配置；个人 provider 配置可通过 `CREW_ZCODE_PERSONAL_PROVIDER_CONFIG` 指定。

每个 Crew 会话固定使用创建时选定的引擎；`crew switch <会话>` 是切换**当前引擎内的模型/密钥**，不是切换引擎。建议给不同引擎使用不同会话名：

```bash
crew my-claude
crew my-codex --agent codex --model glm/GLM-5.2
crew my-zcode --agent zcode

crew switch my-codex    # 从网关模型列表中切换 Codex 模型
crew switch my-zcode    # 在 ZCode TUI 已加载的模型中切换 key/model
```

Codex 模型通过 Codex CLI 的配置和 Crew 网关提供；Crew 可从 `keys.conf` 向 Codex 进程提供 `CREW_API_KEY`，但不会配置 Codex provider。ZCode 会话使用独立的 HOME；启用 Crew 网关模型切换时，需在 ZCode 启动时加载相应 provider/model，旧会话不会被 Crew 自动重启来加载新模型。

**Codex 安全提示：**Crew 默认以 `--dangerously-bypass-approvals-and-sandbox` 启动 Codex。若不希望绕过审批和沙箱，请在启动 Crew 前设置 `CREW_CODEX_NO_BYPASS=1`。

## Claude 的 CCR 配置（可选）

`setup.sh` 是 **Claude + CCR3/crew-proxy** 的引导脚本，不是通用 Agent 或 Codex/ZCode 安装器。它需要 Node.js 22+、tmux、Claude Code CLI、python3 和个人模型网关 token；用于配置 Claude 的 CCR provider、模型预设、key failover 和本地服务。已有其他引擎的用户不必运行它。

```bash
GATEWAY_TOKEN=<你的API token> bash setup.sh
crew models
crew up
```

详细中文说明见 [README.public.md](README.public.md)，英文说明见 [README.en.md](README.en.md)；面向公开用户的英文说明见 [README.public.en.md](README.public.en.md)。

## 版本分支

- `legacy/v1`：旧单体实现，仅用于回溯。
- `release/v2`：多工具重构的最后一个 v2.5 版本，仅用于维护旧部署。
- `main`：当前 v3 实现。
