# crew × codex · codex CLI 融入 crew 会话管理(2026-11-27)

> **拍板**:wangqiwang1 2026-11-27 选方案 A(全量平级)。
> **背景**:codex 0.172.0 已装好并直连 crew 网关(:8788,CREW_API_KEY=personal key),
> 但 crew 的会话管理层(launcher/session/tmux/notify)完全硬编码 claude 行为,
> codex 无法被 `crew spawn/attach/switch/send` 管理。

## 1. 目标

codex 成为与 claude 平级的 crew 管理对象:

- `crew spawn codex1 --agent codex` 在 crew tmux 里起 codex 会话
- `crew ls` 能看到并区分 codex 会话
- `crew attach codex1` / `crew kill` / `crew pin` 对 codex 生效
- `crew switch codex1 --model <selector>` 换 codex 的模型(网关 24 个)
- `crew send codex1 "..."` 投递 + wake 正常
- resume:codex 会话重启后接着聊(codex 自己的会话持久化)

## 2. 非目标 / 反目标

- 不改 crew 现有 claude 会话的任何行为(回归风险归零优先)
- 不动 send.js / feedback-drain(agent-bridge 数据面)
- 不要求 codex 支持 SendMessage/ListAgents —— codex 会话走层 2(crew send)通信,
  它「被 send」没问题,但它主动找同伴暂不支持(claude 会话 SendMessage 给 codex 会话
  也通不了,这是 codex harness 限制,不在本 spec 范围)
- 不做远程 dsh / ACP 侧的 codex 桥接
- 不启用 CCR 的 codex profile 集成(会改写 config.toml,401 事故根因,永久绕开)

## 3. 现状侦察结论(怎么接的依据)

| 组件 | 现状 | codex 差异 |
|---|---|---|
| crew-session 状态 | `<name>.sid/.backend/.key/...` 文件 | 结构可复用;sid 语义改为 codex thread uuid |
| crew-launcher | 拼 `claude --model --resume --append-system-prompt --settings`,env 注入 ANTHROPIC_* | codex 用 `-c model=` / `codex resume <id>` / env 注入 `CREW_API_KEY`;hooks/comm-protocol/policy 注入全不适用 |
| resume 校验 | sid_alive 校验 claude jsonl 首行 sessionId | codex 的会话索引在 `~/.codex/session_index.jsonl`(每行 `{"id",thread_name,updated_at}`),rollout 文件在 `~/.codex/sessions/YYYY/MM/DD/rollout-*.jsonl` |
| crew-tmux / wake | pane 级 send-keys 双 Enter | 与 agent 类型无关,直接复用 |
| crew send / notify | inbox 文件 + wake | 与 agent 类型无关,直接复用 |
| 模型切换 | `resolve_picked_model` → CCR selector → launcher `--model` | codex 的 model_provider=crew 走网关,`-c model="<selector>"` 直接用网关全名;**不经过 resolve_picked_model/CCR provider map**(那些是 claude 的 Anthropic-wire 落地链) |
| key | keys.conf 别名 → CCR provider key | codex 只有网关入站 key(keys.conf 的 personal/newkey 网关全认),`--key` 对 codex 会话降级为仅记录 |
| Stop 回执 | claude Stop hook → crew send | codex 有 notify 机制(进程回调,非 stdin JSON),v1 先不做 codex 的自动 turn-done 回执,留 TODO |

## 4. 方案(A 已拍板,记录备选)

- **A 全量平级(选定)**:crew-session 加 `agent` 字段,launcher 加 codex 分支。
  优点:一套入口全套能力;缺点:launcher 是关键路径,须以测试护航。
- B 轻量桥(弃):独立 crew-codex 脚本,共享 state。两套入口 UX 分叉,长期债。
- C 最小可用(弃):只 spawn+send。谈不上平级。

## 5. 设计

> **builder check 修订(2026-11-27 评审)**:原稿 5 处经评审实测修正 ——
> ① wake 的 paneIdle 需加 codex 分支(原「零改动」判断错误:codex TUI 无 Claude REPL
> 的 `❯` 空输入框特征,照稿实现消息会永卡 pending 队列);② resume 分支同样追加
> `-c model=`(否则 switch 重启后模型回落 config.toml 默认值,切换落空);③ 进程探测
> `claude_pid_of` 扩成 `bin/(claude|codex)`(否则活 codex 被误判空壳遭 kill 重启);
> ④ codex 审批姿态定为默认 `--dangerously-bypass-approvals-and-sandbox`(用户拍板,
> 与 claude 会话全自动对齐;CREW_CODEX_NO_BYPASS=1 逃生阀可关);
> ⑤ resume 采用「尽力回填」(用户拍板):重启时扫 session_index + cwd/mtime 核对,
> 唯一命中才自动回填 sid。

### 5.1 crew-session:加 `agent` 字段

- `VALID_FIELDS` 加 `agent`;值 `claude`(缺省/未写时按 claude 处理)或 `codex`
- `crew ls` 显示 agent 列(claude 不显示,codex 显示 `[codex]` 徽章)

### 5.2 crew-launcher:`--agent codex` 分支

spawn 流程在「读 backend/key/policy/sid」之后、拼 argv 之前分流:

**codex 分支做的事**:
1. `CODEX_BIN` 解析:CREW_CODEX_BIN 覆盖 > PATH 里的 codex(复用 CLAUDE_BIN 的探测逻辑)
2. argv 组装:
   - 新会话:`codex`(交互 TUI)+ `-c model="<selector>"`(BACKEND 有值时)
   - resume:`codex resume <sid>` + `-c model="<selector>"`(**BACKEND 有值时同样追加**,
     否则 switch 重启后模型回落 config.toml 默认 —— builder check P0-2)
   - 审批姿态:默认 `--dangerously-bypass-approvals-and-sandbox`(用户拍板 2026-11-27,
     与 claude 会话 --dangerously-skip-permissions 姿态对齐;否则 detached tmux 首启卡
     "Trust this folder?" 弹窗、task 灌入打在弹窗上);CREW_CODEX_NO_BYPASS=1 时不加
   - 不注入:--append-system-prompt / --settings / comm-protocol / policy / claude hooks
     (这些全是 claude harness 概念;codex 侧 git-ai/dong hooks 在用户自己的
     ~/.codex/config.toml 里,天然生效,不用 crew 管)
3. env 注入:`CREW_API_KEY=<key 真值>`(keys.conf 解析;无 .key 记忆时默认 personal,
   personal 不存在则 keys.conf 首个别名)、`CREW_SESSION/CREW_HOME/CREW_STATE`
   (statusline/自识别用)、codex 无 ANTHROPIC_* 需求
4. sid 校验:sid_alive 只认 claude jsonl;codex 分支改为查
   `~/.codex/session_index.jsonl` 有无该 id 行(存在即可 resume;不存在回落新会话)
5. **sid 尽力回填(用户拍板 2026-11-27)**:state 无 sid 时(新起/重启),扫
   session_index.jsonl 最新若干行,逐行核对该 thread 的 rollout 文件
   (`~/.codex/sessions/**/rollout-*-<id>.jsonl`)内 cwd == 本会话 dir 且 mtime 晚于
   会话上次关停(有 prev 关停时间则用,无则 24h 窗口);**唯一命中才回填**写
   state.sid 并 resume,零命中/多命中(同 dir 双 codex 会话歧义)回落新会话
6. model-windows.conf 的窗口注入是 CLAUDE_CODE_* env,codex 分支跳过

**claude 分支**:完全不动(包括 backend conf / provider map 守卫 / settings 生成 / hooks)。
分流点之前/之后的公共逻辑(tmux ensure、task 灌入、state 记忆)共用。

### 5.3 crew 入口:`--agent` 透传

- `crew spawn <name> [--agent codex] [--model <selector>] ...` → launcher
- 默认 claude;`--agent codex` 时 `--model` 值直接当网关 selector(如 `glm/GLM-5.2`),
  不走 ensure_model_in_ccr(落地链是 claude 专属)

### 5.4 switch(模型切换)对 codex

- `crew switch codex1` 菜单:**跳过 key 选择**(网关对所有入站 key 全透明),直接列模型
- 模型列表数据源:网关 `:8788/v1/models` 实时拉(3s 超时);失败回落
  `~/.codex/crew-model-catalog.json` 的 **slug 字段**(id 字段是脏值不可用,builder
  check P2-6);两者皆缺 → 提示无模型
- 选中后:state 写 `backend=<selector>`,kill pane → launcher 重启(resume sid 保历史,
  **重启时 resume 分支带 `-c model=<新selector>`**,见 5.2)
- **不经过** resolve_picked_model / ensure_model_in_ccr / CCR provider map(那些是
  claude 的 Anthropic-wire 落地链,与 codex 的 OpenAI-wire 网关直连无关)

### 5.5 crew ls / status / doctor / 进程探测

- `ls`:agent 徽章;**进程探测扩展(builder check P1-5)**:`claude_pid_of` 泛化为
  按 agent 选模式 —— claude 会话仍匹配 `bin/claude`,codex 会话匹配 `bin/codex`;
  ls 的 real_model 抠法同样按 agent 分支(claude 读 `--model` 后随值,codex 读
  `-c model=<selector>` 的 TOML 值)。不扩则活 codex 被误判空壳、下次访问遭 kill 重启
- `doctor`:codex 会话检查降级为「bin 存在 + config.toml 可解析 + 网关可达」,不查
  CCR provider map / settings.json(BASE_URL 检查是 claude 专属)

### 5.6 通信与 wake

- `crew send codex1 "..."` / inbox:零改动(inbox 文件层与 agent 类型无关)
- **wake 的 paneIdle 加 codex 分支(builder check P0-1 实测修正)**:codex TUI 无
  Claude REPL 的 `❯` 空输入框特征,现有 paneIdle 恒判非 idle → nudge 永卡 pending
  队列、pane 永远收不到字。修法:paneIdle 按会话 agent 选正则 —— codex idle 特征为
  底部输入区 placeholder("Ask Codex to do anything")+ 无 spinner/工作指示;
  busy 特征(转圈/working 样式)实现时以真 turn 采样为准,不猜
- codex 会话内回执(turn-done):v1 不做(codex notify 是进程回调,非 hook stdin;
  留 TODO,后续可用 codex `notify` 配置指向 crew-notify.js 的包装器)

## 6. 测试计划(宪法:实现与测试同 PR)

新增 `test/crew-codex-agent.test.sh`(CODEX_BIN 用 mock 脚本记录 argv + env):

1. crew-session agent 字段 get/set/has/validate
2. launcher codex 分支:argv 含 `-c model=<selector>`、`--dangerously-bypass-approvals-and-sandbox`
   (CREW_CODEX_NO_BYPASS=1 时无)、不含 --resume/--settings/--append-system-prompt;
   env 含 CREW_API_KEY(值来自 keys.conf 别名解析)/CREW_SESSION
3. resume:state 有有效 sid → argv 是 `codex resume <sid>` **且同样带 `-c model=`**;
   无 sid → 裸 codex;session_index 无该 id → 回落新会话
4. sid 回填:构造假 session_index + rollout 文件(cwd 匹配/mtime 窗口)→ 唯一命中回填;
   多命中回落新会话
5. `--agent claude`(缺省)回归:argv 与现状完全一致(护栏测试,防分流点误伤)
6. ls 徽章:codex 会话显示 [codex];claude_pid_of 对 codex 进程可探活(mock ps 输出)
7. switch:写 backend + 重启,selector 不进 CCR map;菜单数据源网关拉取失败回落 catalog slug
8. crew send 对 codex 会话:inbox 落信 + paneIdle codex 正则判 idle(mock pane 内容采样)

回归:`bash test/run-all.sh` 全绿(尤其 crew-launcher.test.sh / crew-session.test.sh /
crew-ensure-selector.test.sh / crew-wake.test.sh)。

## 7. 风险与防线

| 风险 | 防线 |
|---|---|
| launcher 分流误伤 claude 会话 | 分流点收敛为单一 `if`;护栏测试(第 5 条)argv 全等断言 |
| codex resume 指向已删 thread | session_index 校验失败回落新会话 + warn |
| sid 回填歧义(同 dir 双 codex 会话) | 只在唯一命中时回填;多命中回落新会话 + warn 提示手动 `crew-session set` |
| CREW_API_KEY 明文进 /tmp launcher | 沿用 C4 防线(600 权限 + self-unlink) |
| bypass 关掉 codex 沙箱 | 用户拍板(2026-11-27,对齐 claude 姿态);CREW_CODEX_NO_BYPASS=1 逃生阀 |
| wake codex busy 正则误判(忙时插字/闲时不投) | busy 样式以真 turn 采样为准,不猜;paneIdle 单测覆盖 idle/busy 两态 |
| --model 传逗号串(claude CCR 2 时代形态) | codex 分支对逗号串拒绝并提示 |

## 8. 实现顺序

1. crew-session `agent` 字段(+测试)
2. launcher codex 分支 + `--agent` 透传(+mock 测试)
3. switch/ls/doctor 适配(+测试)
4. run-all 回归
5. CHANGELOG + 版本
