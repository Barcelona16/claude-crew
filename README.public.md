# claude-crew

<p align="right"><a href="./README.md">中文</a> · <a href="./README.en.md">English</a></p>

面向多个 Agent CLI 的**命名、可 attach、可持久化的 tmux 会话管理器**。默认使用 [Claude Code](https://claude.com/claude-code)，也支持 Codex CLI 和 ZCode TUI。

![demo](docs/crew-demo.gif)

一个 *crew 会话* = 一个运行指定 Agent CLI 的具名 tmux 会话，绑定一个**名字**、一个**引擎**和对应的模型/环境配置。于是你能:

- **按名字指挥长活 agent** —— `crew api "加限流"`、`crew docs "更新 changelog"`
- **随时 attach 观察它干活** —— `crew attach api` 直接进到活会话里看
- **会话可持久管理** —— Claude/Codex 会话可恢复历史；ZCode 的历史恢复遵循其 TUI 自身行为，Crew 不传入 `--resume`
- **每会话独立选择引擎与模型** —— 默认是 Claude；也可为会话指定 Codex 或 ZCode。模型、密钥的配置方式因引擎而异
- **Claude/Codex 懒得记 flag?`--pick` 弹菜单选** —— `crew <名> --pick` 交互选择模型/key/tmux(有 fzf 用 fzf,否则数字菜单);已有会话可沿用上次配置
- **Claude 多 key 自动降级** —— 对 Claude 的 CCR/crew-proxy 配置，可给模型设置按优先级排列的 key，失败时自动切换

Crew 本身是轻量 Bash 工具；持久会话需要 tmux，每种 Agent 引擎需另行安装。无论选择哪种引擎，Crew 都不依赖某个具体项目。

## 引擎与依赖

Crew 不会替用户安装 Agent CLI。按需安装要使用的引擎即可，不需要把三种引擎全部装齐。

| 引擎 | 依赖与配置 | 启动示例 |
|---|---|---|
| Claude Code（默认） | Claude Code CLI。若要使用 Claude 的 CCR 模型路由/key failover，还需按下文安装配置 CCR3、crew-proxy 和个人网关 token | `crew my-claude` |
| Codex | Codex CLI、可用的 Codex 登录/认证，以及 Codex CLI 中指向兼容模型网关的 provider/model 配置。按 [OpenAI Codex CLI 官方文档](https://learn.chatgpt.com/docs/codex/cli)安装和登录；Crew 不安装 Codex，也不生成其 `config.toml` | `crew my-codex --agent codex --model glm/GLM-5.2` |
| ZCode | 需组织提供的 ZCode **终端 TUI/CLI**。桌面 App 不一定包含可供 Crew 启动的终端 TUI。Node CLI 发行包还需支持 `node:sqlite` 的 Node 22+ runtime、`@zcode/tui` 及 `zcode-builtin.json`；独立 `zcode` 可执行文件则按发行包自带依赖运行 | `crew my-zcode --agent zcode` |

Codex 可执行文件默认从 `PATH` 查找，也可通过 `CREW_CODEX_BIN` 指定。ZCode 默认查找 `PATH` 中的 `zcode`，并支持 `/opt/zcode` 部署；也可通过 `CREW_ZCODE_BIN` 指定可执行文件，或用 `CREW_ZCODE_CLI` + `CREW_ZCODE_NODE` 指定 `.cjs` 入口与 Node runtime。Node CLI 的 provider 配置可通过 `CREW_ZCODE_PROVIDER_CONFIG` 指定；个人配置可通过 `CREW_ZCODE_PERSONAL_PROVIDER_CONFIG` 指定。ZCode 的具体安装渠道请以组织提供的发行说明为准。

各引擎的认证和模型路由不是同一套：Claude 的 CCR 配置不等同于 Codex 的 `config.toml` 或 ZCode provider 配置。Codex 会话可从 Crew 的 `keys.conf` 获得 `CREW_API_KEY`，但仍需预先配置 Codex provider；ZCode 要使用 Crew 网关模型，需让对应 provider/model 在启动时加载。ZCode 旧会话不会被 Crew 自动重启以加载后来新增的模型。

**Codex 安全提示：**Crew 默认以 `--dangerously-bypass-approvals-and-sandbox` 启动 Codex。若不希望绕过审批和沙箱，请在启动 Crew 前设置 `CREW_CODEX_NO_BYPASS=1`。

`crew switch <会话>` 不切换引擎；可切换的模型/密钥因引擎而异（Claude：key + model；Codex：model；ZCode：key + model）。建议不同引擎用不同会话名：

```bash
crew my-claude
crew my-codex --agent codex --model glm/GLM-5.2
crew my-zcode --agent zcode

crew switch my-codex   # 选择 Codex 网关模型
crew switch my-zcode   # 选择 ZCode 已加载的 key/model
```

## 安装

```bash
git clone <this repo> && cd claude-crew
bash install.sh          # 安装 crew 命令；statusLine 仅适用于 Claude Code
crew --help
```

`install.sh` 只安装 Crew 命令，并尝试把 **Claude Code** 的 statusLine 指向本仓自带的 `bin/crew-statusline.sh`，显示 Crew 会话信息；不会安装 Claude/Codex/ZCode，也不会改 Codex 或 ZCode 配置。幂等且非破坏：只动 `~/.claude/settings.json` 的 `statusLine` 键；第三方 statusLine 原样保留。加 `--no-statusline` 可完全跳过。

## 一键 `setup.sh`(mac / Linux 通用)

`setup.sh` 仅用于 **Claude + CCR3/crew-proxy** 的模型切换与 key 降级，不负责安装 Codex/ZCode，也不会配置它们的 provider:

```bash
git clone <repo> && cd claude-crew
GATEWAY_TOKEN=<你的API token> bash setup.sh    # 或直接 bash setup.sh 交互输入 token
```

它会:装 crew + claude-code-router 3 (`npm i -g`)→ 用你的 token **生成/合并** crew 的 CCR3 provider map(不动你已有的 provider)→ 铺模型预设 + `keys.conf` + `key-policy.conf` → 装 `crew-proxy` → **macOS 用 launchd / Linux 用 systemd --user** 把 CCR 管理面(`:3458`)、网关(`:3456`)和 crew-proxy(`:8788`)起成常驻服务 → 设默认模型。

**前提(各人自备)**:Node.js **22+**、tmux、Claude Code CLI、python3;**自己的模型 API token**。装完编辑 `~/.config/claude-crew/ccr-providers.json` 的 provider endpoint/model,再把 `~/.config/claude-crew/backends/*.conf` 的预设名对上。该 map 由 crew 通过 CCR3 本地 RPC 应用；不要手改 CCR 的 SQLite。

完事:`crew models` 看模型 · `crew up` 确保依赖在跑 · `crew <名> --model <provider/model>` 开跑。**密钥只落本机**(`~/.config/claude-crew/ccr-providers.json`、`~/.config/claude-crew/keys.conf`),不进 git。

## 用法

```bash
crew mysess "读 src/app.ts 列出它的导出"   # 起/续一个具名会话并(可选)喂任务
crew                      # 对当前目录的会话:ensure + attach
crew mysess --model <模型>   # 切模型(切完自动 attach);--key 切 key
crew mysess --pick           # 弹菜单交互选 model → key → tmux(不用记 flag)
crew ls                   # 列出会话(名字 / 状态 / 模型 / key)
crew models               # 列出模型预设
crew keys                 # 列出 API key 别名(掩码)
crew up                   # 确保依赖服务(CCR / crew-proxy)在跑
crew stats                # 终端看 crew-proxy 用量(key 健康 + token 统计)
crew doctor               # 只读自检(服务是否在、keys/key-policy 是否可解析)
crew sync-models          # 先选 key,拉它网关支持的模型,勾选本地还没有的加进 CCR
crew attach mysess        # attach 观察
crew kill mysess          # 关掉
crew send bob "看下这段"  # 给另一个会话的信箱投消息(见下「会话间通信」)
crew inbox                # 读自己的信箱
```

会话名缺省=当前目录名(重名自动加数字)。目录↔名字映射和会话状态存在
`~/.local/share/claude-crew/`；同一目录再次运行 `crew` 会按该会话引擎的恢复行为继续或进入会话。

**Flags:** `--model <名>` 选模型预设(`--backend` 是隐藏别名)· `--key <别名>` 切 API key(`--key -` 清除)· `--pick`(`-p`)**交互式菜单依次选 model → key → tmux**(装了 fzf 用 fzf 模糊搜索,否则数字菜单;命令行已给的那项自动跳过;当前目录已有会话时默认高亮它上次的配置,回车即沿用)· `--fresh` 开全新对话(不 `--resume`)· `--safe` 不加 bypass(**bypass 现已默认开**;`CREW_YOLO=0` 全局关)。切 `--model`/`--key` 后在交互终端会**自动 attach**。

上述 `--model`/`--key`/`--pick`/`--fresh` 参数说明针对 Claude/Codex 路径；ZCode 使用其 TUI 模型目录，并通过 `crew switch` 发起原生 `/model` 切换。`--safe` 用于 Claude；Codex 是否绕过审批/沙箱由 `CREW_CODEX_NO_BYPASS` 控制。

## Claude 模型预设（走 CCR）

本节及后续 CCR/crew-proxy 说明仅适用于 Claude Code 会话；Codex、ZCode 使用各自的 CLI/provider 配置。

预设是 `~/.config/claude-crew/backends/<名>.conf`(bash source)。`crew models` 列出全部。
每个预设定义走哪条路(`BASE_URL` / `MODEL` / `TOKEN`)以及 `KEY_MODE`(决定 `--key` 如何落地),
见 [`backends/default.conf.example`](backends/default.conf.example):

| 键 | 含义 |
|-----|---------|
| `BASE_URL` | `ANTHROPIC_BASE_URL`(默认指向 crew-proxy `:8788`,它再转 CCR `:3456`) |
| `MODEL` | `claude --model <MODEL>`;`ccr` 模式写成 `provider,realmodel` |
| `TOKEN` / `TOKEN_CMD` / `TOKEN_ENV` | 入站 auth token(字面量 / 命令 stdout / 环境变量名) |
| `KEY_MODE` | `token`(默认)/ `ccr` —— 见下表 |
| `ENV_EXTRA` | 注入会话的额外 `K=V`(如 `MAX_THINKING_TOKENS=0`) |
| `DANGEROUS` | `1` → 强制 `--dangerously-skip-permissions`(bypass 现已全局默认开) |

**两个旋钮:`--model`(选预设)+ `--key`(选 key)**。`--key` 如何落地由预设的 `KEY_MODE` 决定:

| KEY_MODE | 走法 | `--key <别名>` 效果 |
|---|---|---|
| `token`(默认) | 直连网关,入站 token 即网关凭证 | 把 `ANTHROPIC_AUTH_TOKEN` 换成 `keys.conf` 里那把 |
| `ccr` | 走 [claude-code-router](https://github.com/musistudio/claude-code-router)`:3456`(默认经 crew-proxy),`MODEL=provider,realmodel` | 换成"服务该模型且 api_key==该 key"的 CCR provider(从 CCR config 动态查) |

**推荐 `ccr`** —— CCR 的 Anthropic↔OpenAI 流式翻译正确,key 也集中在 CCR config 一处管。
`--key` 别名在 `~/.config/claude-crew/keys.conf`(`别名=key`),`crew keys` 掩码列出。
要让"任意模型 × 任意 key"都能切,就在 CCR 里给每个模型都备好每把 key 的 provider。

```bash
crew mysess --model default                 # 你的默认模型(经 CCR)
crew mysess --model default --key k2         # 换另一把 key(切到对应 CCR provider)
crew keys                                    # 看 key 别名
```

## 依赖服务(CCR + crew-proxy)

`ccr` 预设依赖两个本地服务在跑:

- **CCR(claude-code-router)`:3456`** —— 统一入口,把 Claude Code 的 Anthropic 请求翻译/转发到各网关,
  并**按 provider 选上游 key**。所有 `ccr` 预设都经它。
- **crew-proxy `:8788`** —— 坐在 claude 与 CCR 之间的薄代理,负责 **key 优先级 + 失败自动降级**。
  某个模型在 `key-policy.conf` 里没配优先级时,它就是**透明转发**,单 key 用户完全无感。

预设的 `BASE_URL` 默认指向 crew-proxy;它再转发给 CCR。二者建议挂 **launchd 常驻**(后台 +
崩溃自拉起 + 开机自启)。crew 会在起 `ccr` 会话时自动 ensure 依赖,也可手动 `crew up`:

```bash
crew up                                  # 确保 CCR:3456 + crew-proxy:8788 都在(按需 kickstart launchd)
```

### 多 key 自动降级

给一个模型配一串按优先级(高→低)排列的 key,`crew-proxy` 会用最高优先级的 healthy key 转发;
它连续失败到阈值(默认 3 次,状态码 401/403/429/5xx 或连接错误)就**熔断**该 key、冷却一段时间
(默认 60s),并**在同一次请求里**透明切到下一把——claude 侧无感知。全部 key 都熔断时,用最高优先级
那把硬转发,把上游真实错误透传出来(不假装成功)。

在 `~/.config/claude-crew/key-policy.conf` 配置:

```
# <模型> = <别名1> <别名2> ...   (高优先级在前)
default = k1 k2 k3
```

前提:每个别名都(a)在 `keys.conf` 里、(b)在 CCR config 里有一个"服务该模型且用这把 key"的 provider。
可用环境变量调:`CREW_PROXY_FAILS`(熔断阈值)、`CREW_PROXY_COOLDOWN`(冷却秒数)、`CREW_PROXY_PORT`、
`CREW_PROXY_DISABLE=1`(整体关掉、直连 CCR)。

### 控制面板(dashboard)

crew-proxy 自带一个本地控制面板,浏览器打开 **http://127.0.0.1:8788/dashboard** 即可(零依赖、
和 proxy 同进程,原生 JS 每 3s 刷新)。看到:

- **Keys**:每把 key 的健康/熔断状态、请求数、成功/失败、连续失败数、冷却倒计时
- **Sessions**:所有 crew 会话(名/状态/模型/key/目录),每行可 **copy**(复制 `crew <名> --model ...` 命令)、**kill**、**edit 改 model/key**
- **Recent requests**:近期请求流(模型 · key · 状态 · 是否 failover)
- **+ add key/provider**:填别名/key/模型/base_url 一键写入 provider map（写前自动备份），并立即通过 CCR3 RPC 应用

面板只监听 `127.0.0.1`(本机),写操作(kill / 改配置 / 加 provider)都做了输入校验防注入。
**token 用量**按 key/模型累计(input/output tokens,从上游响应的 usage 字段解析,**在响应转发完
之后**做,不拖慢转发;流式也支持),面板显示;本版只统计 token 数,不折算成本。

装 launchd agent(macOS;plist 由 setup 生成在 `~/.claude-code-router/`):

```bash
cp ~/.claude-code-router/com.claudecrew.ccr.plist   ~/Library/LaunchAgents/
cp ~/.claude-code-router/com.claudecrew.proxy.plist ~/Library/LaunchAgents/
launchctl load -w ~/Library/LaunchAgents/com.claudecrew.ccr.plist
launchctl load -w ~/Library/LaunchAgents/com.claudecrew.proxy.plist
# 改完 CCR config 后重启(不占终端):
launchctl kickstart -k gui/$(id -u)/com.claudecrew.ccr
```

> **别再前台 `ccr start`** —— 它是前台进程,交给 launchd 托管。端口/label 可用 `CREW_CCR_PORT` /
> `CREW_CCR_LABEL` / `CREW_PROXY_PORT` / `CREW_PROXY_LABEL` 覆盖(便于云端等其它环境适配)。

## 程序化一次性委派

`crew delegate` 起一个 `claude -p --model X` 子进程干活、只把**结果**打到 stdout ——
没有 tmux、没有会话、不 `--resume`。适合脚本里"让某个模型跑个一次性任务、拿结果回来":

```bash
crew delegate --model default "把这50个文件改成 X"   # 一次性委派,结果回 stdout
```

它复用 crew 的模型预设 + `--key` 逻辑,不依赖任何外部工具。核心会话管理不依赖任何具体项目。
需要更复杂的多 agent 编排,可自己写 `ext/*.sh` 扩展(crew 启动时从 `$CREW_HOME/ext/` 加载,有就加载)。

## 会话间通信(异步信箱)

会话之间靠**信箱**通信:`crew send` 把消息投进对方信箱(文件),对方在方便时用 `crew inbox` 读。
因为 `crew` 在 PATH 上,**会话里的 agent 可以自己 `crew send 别的会话 "..."`**——这就是 agent 间协作。

```bash
crew send bob "帮我 review 限流分母那段"        # 投递(异步,不打断对方)
crew send --nudge bob "急,看下这个"            # 投递并往对方会话注入一行"你有新消息"提醒
crew send --all "都停一下,主干要改了"           # 广播给所有运行中的会话
crew inbox                                       # 读+清空自己的信箱(在会话内自动认领本会话)
crew inbox --peek bob                            # 只看不清空
```

每条消息带发信人(`--from`,缺省=`$CREW_SESSION` 或 `cli`)和时间。会话启动时 crew 会把
`CREW_SESSION=<名字>` 注入进去,所以会话内的 agent 知道"我是谁"、投递会自动署名。
信箱是**异步**的:默认不打断收件人,想立刻提醒用 `--nudge`。

## tmux:滚轮翻历史 + 选中即复制

`crew attach` 进去后,如果 tmux 鼠标是关的,滚轮会翻成 shell 的命令历史而不是 Claude 的输出,
选中也没法复制到系统剪贴板。`crew` 已经给它建的会话**自动开 `mouse on`**(仅作用于 crew 会话,
不动你全局配置),所以滚轮翻动开箱即用。但"选中即复制到系统剪贴板"是 tmux 键表绑定,得在你自己的
`~/.tmux.conf` 里加一段:

```tmux
set -g mouse on
set -g history-limit 50000
# 滚轮在普通 pane 里自动进 copy-mode 翻历史
bind-key -T root WheelUpPane if-shell -F "#{alternate_on}" "send-keys -M" "copy-mode -e"
# 选中即复制到系统剪贴板(macOS 用 pbcopy;Linux 换成 "xclip -selection clipboard")
setw -g mode-keys vi
bind-key -T copy-mode-vi MouseDragEnd1Pane send-keys -X copy-pipe-and-cancel "pbcopy"
bind-key -T copy-mode-vi Enter            send-keys -X copy-pipe-and-cancel "pbcopy"
bind-key -T copy-mode-vi y                send-keys -X copy-pipe-and-cancel "pbcopy"
```

> Terminal.app 不支持按住 `Option` 绕过 tmux 鼠标(那是 iTerm2 的特性),所以走 copy-mode
> 的路子最稳:拖拽选中 → 松开即进剪贴板 → `Cmd+V` 粘贴。iTerm2/Ghostty 则两种方式都行。

## 说明与坑

- **会话隔离。** Claude 会话用 `--resume` 恢复，并继承工作目录的 `CLAUDE.md`。干净的一次性 Claude 任务请用新会话名 + 中性目录(或 `--fresh`)——否则旧对话历史或项目的 `CLAUDE.md` 可能影响执行。Codex、ZCode 按各自的历史/上下文机制工作。
- **容器友好。** "后端起没起"的探测用 bash 内建 `/dev/tcp`(退化到 `nc`/`lsof`/`ss`),
  在没装 `lsof` 的极简容器里也能用 —— 用 `lsof` 判会静默失效、进而重复拉起后端。
- **可移植 UUID**:`uuidgen` / `/proc` / `python3` / `node` / `openssl` 逐个兜底。

## License

MIT —— 见 [LICENSE](LICENSE)。
