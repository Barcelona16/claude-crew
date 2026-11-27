# crew × codex Agent 融入实现计划

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** 让 codex CLI 成为与 claude 平级的 crew 管理对象:`crew spawn/ls/switch/send/attach` 全套对 codex 生效。

**Architecture:** crew-session 加 `agent` 字段(claude|codex,缺省 claude);crew-launcher 加 codex 分支(独立 argv/env 构造,claude 路径零改动);进程探测与 wake 的 paneIdle 按 agent 分支;模型菜单走网关 :8788/v1/models(不经 CCR 落地链)。

**Tech Stack:** bash 3.2 兼容(禁关联数组)、node(既有脚本风格)、tmux、真实 codex 0.172 CLI。

**Spec:** `docs/specs/2026-11-27-codex-agent-integration-design.md`(含 builder check 修订与 2 项用户拍板,执行时必读)

## Global Constraints

- macOS bash 3.2:禁关联数组;`stat -c`/`stat -f` 双试;无 `cat -A`(用 `cat -et`)
- claude 分支行为零改动:护栏测试 argv 全等断言是每个动 launcher 的任务的硬门
- codex 审批姿态:默认 `--dangerously-bypass-approvals-and-sandbox`;`CREW_CODEX_NO_BYPASS=1` 时不加
- codex selector 直接用网关全名(如 `glm/GLM-5.2`);**逗号串拒起**(CCR 2 时代形态)
- sid 回填:唯一命中才回填(session_index + rollout cwd 匹配 + mtime 窗口),歧义回落新会话
- key 别名→真值用 `lookup_key`(bin/crew.d/models.sh);launcher 内独立复制该 awk 单行(不 source models.sh,launcher 是独立脚本)
- codex 会话存储路径:`${CODEX_HOME:-$HOME/.codex}/`(session_index.jsonl + sessions/YYYY/MM/DD/rollout-*.jsonl);launcher 一律走 CODEX_HOME 变量(可测试)
- 测试与实现同 PR(宪法);新测试注册进 `test/run-all.sh` TESTS 数组
- 分支 `feat/codex-agent`;提交信息结尾 `Co-Authored-By: Claude Code <noreply@anthropic.com>`

## Review Focus

1. **claude 会话回归**(最致命):改 launcher/common.sh 后既有 claude 会话起不来。→ Task 3 步骤"护栏断言" + Task 2 的既有测试全绿门。
2. **codex 忙态误判**:wake 在 codex 转圈时插字(吃进输入缓冲)或空闲时判忙(消息永卡 pending)。→ Task 6 先真机采样 busy/idle pane 再定正则,fixture 固化进测试。
3. **同目录双 codex 会话回填歧义**:回填错 sid = 接错历史。→ Task 3 测试:两 rollout 同 cwd 时必须回落新会话。
4. **含空格模型名**(`joycode-oai/GPT-6.1 Sol`):argv 断token、TOML 值裸串回落字面量。→ Task 3 测试断言 selector 原样到达 mock。
5. **resume + `-c model=` 共存**:switch 重启后模型回落 config.toml 默认 = 切换落空。→ Task 3 测试断言 resume 分支同时含 `-c model=`。

---

### Task 1: crew-session `agent` 字段

**Files:**
- Modify: `bin/crew-session:33`(VALID_FIELDS 行)
- Modify: `test/crew-session.test.sh`(追加用例)

**Interfaces:**
- Produces: `$CS get/set/has <name> agent` —— 后续所有任务经此读写;值域 `claude`(缺省)/`codex`

- [ ] **Step 1: 追加失败测试**(在 crew-session.test.sh 现有用例后,沿用其 `_ok/_ng` 断言风格)

```bash
# agent 字段:set/get/has;非法值由字段白名单外仍拒(未加 agent 前已拒,加了之后任意值可写——
# 值域校验不在 crew-session 层,在读方;此处只测字段可存取)
"$CS" set "$TEST_PREFIX" agent codex
"$CS" get "$TEST_PREFIX" agent   # → codex
"$CS" has "$TEST_PREFIX" agent   # → rc 0
"$CS" del "$TEST_PREFIX" agent
"$CS" has "$TEST_PREFIX" agent   # → rc 1(删除生效)
# 未写 agent 的会话 get 返回 rc 1(缺省语义由读方 agent_of 承担)
```

- [ ] **Step 2: 跑测试确认失败**

Run: `bash test/crew-session.test.sh 2>&1 | tail -5`
Expected: FAIL(invalid field: agent)

- [ ] **Step 3: 实现** —— `VALID_FIELDS="sid prev_sid backend key dir notmux pintmux fgpid tmux tmuxname policy policy_body notify settings nohup agent"`,字段注释块补一行 `agent  agent 二进制类型(claude|codex;缺省按 claude)`

- [ ] **Step 4: 跑测试确认通过**

Run: `bash test/crew-session.test.sh 2>&1 | tail -3`
Expected: PASS(含新用例)

- [ ] **Step 5: Commit** `git commit -m "feat(session): agent 字段(claude|codex)"`

---

### Task 2: 进程探测按 agent 泛化(common.sh)

**Files:**
- Modify: `bin/crew.d/common.sh:11-20`(claude_pid_of)
- Modify: `test/claude-pid.test.sh`(追加用例)

**Interfaces:**
- Produces: `agent_pid_of <ppid> <agent>`(agent ∈ claude|codex;codex 匹配 `/bin\/codex/`,claude 匹配 `/bin\/claude/`,空 agent 按 claude)
- Produces: `agent_of <name>` —— 读 `$CREW_STATE/<name>.agent`,值=`codex` 输出 `codex`,其余(含文件不存在)输出 `claude`
- `claude_pid_of <ppid>` 保留为 `agent_pid_of "$1" claude` 的别名(既有调用点不破)

- [ ] **Step 1: 追加失败测试**(claude-pid.test.sh,沿用其 mock ps 风格)

```bash
# codex 进程可探活:fake ps 输出含 "vendor/.../bin/codex exec" 的行
#   agent_pid_of <fake_ppid> codex → 输出该 pid
#   agent_pid_of <fake_ppid> claude → 空(不误认 codex 为 claude)
#   claude_pid_of <fake_ppid>(旧签名)→ 仍匹配 bin/claude 行(回归)
# agent_of:无 .agent 文件 → claude;.agent=codex → codex;.agent=claude → claude
```

- [ ] **Step 2: 跑测试确认失败** `bash test/claude-pid.test.sh` → FAIL(agent_pid_of: command not found)

- [ ] **Step 3: 实现** —— `agent_pid_of` 主体复制现 claude_pid_of 的双路径(BSD ps 兜底)结构,awk 模式按 `$2` 选:`claude→/bin\/claude/`,`codex→/bin\/codex/`;`agent_of` 一个 `[ -f ]` + `[ cat = codex ]` 判断

- [ ] **Step 4: 跑测试确认通过** + `bash test/crew-status.test.sh`(它依赖 pid 探测)全绿

- [ ] **Step 5: Commit** `git commit -m "feat(common): agent_pid_of/agent_of 进程探测按 agent 分支"`

---

### Task 3: crew-launcher codex 分支(核心)

**Files:**
- Modify: `bin/crew-launcher`(cmd_spawn 分流 + 新函数)
- Create: `test/crew-codex-agent.test.sh`

**Interfaces:**
- Consumes: Task 1 的 agent 字段、Task 2 的 agent_of
- Produces: launcher `--agent <claude|codex>` 参数;state 无值时回落读 `<name>.agent`
- Produces: `build_codex_argv <name> <fresh> <cwd>`(输出逐行 argv,同 build_claude_argv 契约)
- Produces: `codex_sid_ok <sid>`(grep session_index.jsonl 该 id 行,rc 判)/ `codex_backfill_sid <dir> <before_ts>`(唯一命中输出 id,否则空)
- Produces: launcher 内 `_crew_lookup_key <alias>`(复制 lookup_key 的 awk;查不到回显别名本身)
- Produces: `CREW_CODEX_BIN` env(CODEX_BIN 解析:覆盖 > PATH 探测,同 CLAUDE_BIN 逻辑)

argv 组装细则(build_codex_argv,顺序固定):
1. 裸 `codex` 二进制(CODEX_BIN)
2. BACKEND 非空 → `-c` + `model=<BACKEND>` 两个 token(selector 原样,含空格不断行)
3. resume:`fresh=0` 且 state.sid 存在且 `codex_sid_ok` → `resume <sid>`;否则若 state.sid 存在但失效 → 归档 prev_sid + warn + 裸起;sid 全无 → 裸起(**不生成 uuid 写 sid**;新 thread id 由 Task 3 的回填/后续首 turn 观测获得)
4. `CREW_CODEX_NO_BYPASS` 未设 → `--dangerously-bypass-approvals-and-sandbox`
5. **不包含**:--model/--resume/--session-id/--name/--settings/--append-system-prompt

cmd_spawn 分流(在 `load_backend_conf` 调用处起):
```bash
local agent="${agent_arg:-}"
[ -z "$agent" ] && agent=$("$CS" get "$name" agent 2>/dev/null || echo "claude")
if [ "$agent" = "codex" ]; then
  # 跳过 load_backend_conf/policy/onboarding/comm/settings/model-windows 全部 claude 块
  # BACKEND 读 state;逗号串拒起(case */*,* → warn+exit 1)
  # argv_lines=$(build_codex_argv ...);envp=CREW_SESSION/CREW_HOME/CREW_STATE/CREW_MODEL/CREW_API_KEY
else
  # 现有 claude 流程一字不动
fi
```
launcher 文件生成块:`AGENT_BIN` 变量(claude=CLAUDE_BIN / codex=CODEX_BIN),`printf 'exec env%s "%s"' "$envp" "$AGENT_BIN"` 处取 AGENT_BIN;C4 防线(600+self-unlink)共用。

sid 回填算法(实现放 build_codex_argv 的 sid 为空分支,输出经 CODEX_HOME):
```
idx="${CODEX_HOME:-$HOME/.codex}/session_index.jsonl"; [ -f ] || 裸起
hits=""
for id in $(node 反序遍历 idx 行取 .id,最多 20 行):do
  f=$(ls "${CODEX_HOME:-$HOME/.codex}"/sessions/*/*/*/rollout-*-"$id".jsonl 2>/dev/null | head -1); [ -n "$f" ] || continue
  cwd=$(head -1 "$f" | node -e '取 payload.cwd')
  [ "$cwd" = "$dir" ] || continue
  [ "$f" -nt 语义:mtime > before_ts ] || continue     # before_ts:state.<name>.closed_at 存在则用,否则 now-86400
  hits="$hits $id"
done
# hits 恰一个 → 写 state.sid + resume;0 或 >1 → 多命中 warn 一行,裸起
```
(closed_at 记录:cmd_spawn codex 分支每次起会话前把当前 state.sid 时刻写不适用——简化:回填窗口统一 `now-86400` 起,`crew stop/kill` 未来可写 closed_at,本计划不做。)

env 注入(codex 分支):`CREW_API_KEY` = `_crew_lookup_key "$(state key || echo personal)"`;personal 不在 keys.conf → 取 keys.conf 首个别名;`CREW_MODEL` = state backend。

- [ ] **Step 1: 写失败测试**(`test/crew-codex-agent.test.sh`,骨架复制 crew-launcher.test.sh 的 CREW_STATE/CREW_HOME 隔离 + `_ok/_ng`;mock codex:`printf '%s\n' "$@" > "$MOCK_OUT"; env | sort > "$MOCK_ENV"; exit 0`)

用例清单(①-⑨):
1. `--agent codex` 新起:CREW_LAUNCHER_KEEP=1 后 `/tmp/crew-launch-<name>.sh` 内容含 `model=glm/GLM-5.2`、含 `--dangerously-bypass-approvals-and-sandbox`、不含 `--settings`、不含 `--append-system-prompt`、不含 `--resume`
2. `CREW_CODEX_NO_BYPASS=1`:内容不含 bypass flag
3. resume:state.sid=<真 id> + CODEX_HOME 假 session_index 含该 id → 内容含 `resume <id>` **且含 `model=`**(Review Focus 5)
4. sid 失效自愈:session_index 不含该 id → 内容不含 resume,含 warn 到 stderr,prev_sid 已归档
5. 回填唯一命中:无 sid + CODEX_HOME 假 index/rollout(cwd==dir、mtime 新)→ 内容含 `resume <id>`,state.sid 已写
6. 回填歧义:两条 rollout 同 cwd → 内容不含 resume + warn(state.sid 仍空)
7. 逗号串拒起:`--model 4.8,Claude-X --agent codex` → rc≠0,warn 含"逗号"
8. env 断言:mock 实跑(fg 模式)后 MOCK_ENV 含 `CREW_API_KEY=8b04…`(keys.conf mock)、`CREW_SESSION=<name>`
9. **护栏(最重)**:`--agent claude` + 既有 mock backend,CREW_LAUNCHER_KEEP=1 的 launcher 文件内容与改动前基线**逐行全等**(基线:实现前先对 claude 路径生成一份存 test fixture/内联 heredoc;含 --name/--dangerously-skip-permissions/--resume 或 --session-id/--settings 路径/ANTHROPIC_BASE_URL env)

- [ ] **Step 2: 跑测试确认失败** `bash test/crew-codex-agent.test.sh` → ①-⑧ FAIL(无 codex 分支),⑨ 基线采集后 PASS

- [ ] **Step 3: 实现** —— 按上述细则;先采 ⑨ 基线(实现前用现 launcher 生成,存进测试),再动刀

- [ ] **Step 4: 跑测试确认通过** `bash test/crew-codex-agent.test.sh` 全绿

- [ ] **Step 5: 回归** `bash test/crew-launcher.test.sh && bash test/crew-session.test.sh && bash test/crew-ensure-selector.test.sh` 全绿

- [ ] **Step 6: Commit** `git commit -m "feat(launcher): codex 分支(argv/env/sid 回填/bypass),claude 路径护栏全等"`

---

### Task 4: crew 入口 `--agent` 透传 + switch/菜单 codex 分支

**Files:**
- Modify: `bin/crew:100-118`(flag 扫描)
- Modify: `bin/crew.d/session.sh:440-502`(cmd_spawn 透传与空壳检查)
- Modify: `bin/crew.d/session.sh:132-155`(cmd_switch codex 分支)
- Modify: `bin/crew.d/models.sh`(新 `_codex_gateway_models`)
- Modify: `test/crew-codex-agent.test.sh`(追加)

**Interfaces:**
- Consumes: Task 3 的 launcher `--agent`;Task 2 的 agent_of/agent_pid_of;既有 `fetch_models_url`、`_pick_one`
- Produces: `crew <name> --agent codex [--model <selector>] [--key <alias>] [--task "..."]`;`crew switch <codex会话>`(跳 key,直选模型)
- Produces: `_codex_gateway_models [key_alias]` —— `fetch_models_url http://127.0.0.1:${CREW_PROXY_PORT:-8788}/v1/models <lookup_key 真值>` 取第二列;空/失败回落 `${CODEX_HOME:-$HOME/.codex}/crew-model-catalog.json` 的 **slug** 字段(node 解析);再空 → 空输出(调用方提示)

- [ ] **Step 1: 写失败测试**(追加进 crew-codex-agent.test.sh;bin/crew 层用 CREW_STATE 隔离 + CREW_NO_MENU/非交互)

用例:
10. `bin/crew t1 --agent codex --model glm/GLM-5.2 --no-tmux` 非交互:state `.agent`=codex、`.backend`=glm/GLM-5.2;launcher 收到 `--agent codex`(mock CODEX_BIN 落 MOCK_OUT 验证)
11. 空壳检查 codex 化:tmux live 假会话 pane 子进程为 codex(伪 ps)时 `crew t1` 走 attach 而非 kill 重起(用 CREW_STATE + agent_pid_of 单测覆盖,bin/crew 层断言 state 不被重写)
12. `_codex_gateway_models`:mock fetch(fetch_models_url 无法注入 → 测试直接以本地 http.server 起假 :8788?否——`_codex_gateway_models` 加 `CREW_MODELS_URL_OVERRIDE` env 测试钩子,默认 http://127.0.0.1:8788/v1/models;测试指向本地 file:// 不可行,用 python http.server 起一次性假端点返回 fixture JSON)→ 输出 id 列;端点 404 → 回落 catalog slug 列表(假 CODEX_HOME)
13. switch codex 分支:agent=codex 会话,非交互 `crew switch` 报错文案提示「codex 会话免 key,交互选模型」;交互分支(带 pty 模拟成本高)→ 把"跳过 key、菜单数据源、写 backend、不调 resolve_picked_model"抽成 `codex_switch_pick <name>` 纯函数单测(喂假菜单输入)

- [ ] **Step 2: 跑测试确认失败**

- [ ] **Step 3: 实现** —— flag 扫描加 `--agent) AGENT="$2"; shift 2 ;;`;cmd_spawn:`[ -n "$AGENT" ] && "$CS" set "$name" agent "$AGENT"`,extra_args 加 `--agent "$AGENT"`(仅设过时);空壳检查 `_claude_pid=$(agent_pid_of "$_pane_pid" "$(agent_of "$name")")`;cmd_switch 头部 `if [ "$(agent_of "$name")" = codex ]` → `codex_switch_pick`(菜单 `_codex_gateway_models | _pick_one`,选中写 BACKEND,KEY 不动,`cmd_spawn "$name"` 重启);**不触碰** resolve_picked_model

- [ ] **Step 4: 跑测试确认通过** + `bash test/crew-ensure-selector.test.sh`(selector 链路未被碰)全绿

- [ ] **Step 5: Commit** `git commit -m "feat(crew): --agent 透传 + codex switch 菜单(网关直连,免 CCR 落地链)"`

---

### Task 5: crew ls 徽章 + real_model 按 agent

**Files:**
- Modify: `bin/crew.d/commands.sh:2-104`(cmd_ls)
- Modify: `test/crew-codex-agent.test.sh`(追加)/`test/crew-status.test.sh` 回归

**Interfaces:**
- Consumes: Task 2 agent_of/agent_pid_of

- [ ] **Step 1: 写失败测试**(追加;ls 层测试用假 state + 假 live_sessions)

用例:
14. codex 会话文本输出 NAME 列含 `[codex]` 徽章,claude 会话不含
15. `--json` 输出 codex 会话含 `"agent":"codex"` 字段
16. real_model 抠取:伪 ps command 串含 `-c model=glm/GLM-5.2` → MODEL 列显 glm/GLM-5.2;claude 串含 `--model X` → 显 X(既有行为,回归)

- [ ] **Step 2: 跑测试确认失败**

- [ ] **Step 3: 实现** —— 第一遍循环加 `local agent; agent=$(agent_of "$name")`,NAMES 存原名、并行 AGENTS 数组(bash 3.2 兼容,与 TMUXNS 同法);claude_pid 调用换 `agent_pid_of "$pane_pid" "$agent"`;real_model 提取 codex 分支 `awk '{for(i=1;i<NF;i++) if($i=="-c" && $(i+1)~/^model=/){print substr($(i+1),7); exit}}'`;文本打印 `printf '  %-20s ...' "${name}$([ "$agent" = codex ] && printf ' [codex]')" ...`;JSON 加 `"agent":"%s"`

- [ ] **Step 4: 跑测试确认通过** + `bash test/crew-status.test.sh` 回归

- [ ] **Step 5: Commit** `git commit -m "feat(ls): agent 徽章 + codex real_model 探测"`

---

### Task 6: wake paneIdle codex 分支(先采样后实现)

**Files:**
- Modify: `bin/crew-wake.js`(agentOfSession + paneIdle/flushOne/wake 签名)
- Modify: `test/crew-wake.test.sh`(追加)/`test/crew-codex-agent.test.sh` 不动

**Interfaces:**
- Consumes: Task 1 的 `.agent` state 文件
- Produces: `paneIdle(paneName, agent)`(agent 缺省 claude,旧调用点兼容);`agentOfSession(session)`(读 `$CREW_STATE/<session>.agent`)

- [ ] **Step 1: 真机采样(spec 铁律:busy 样式以实测为准,不猜)**

```bash
# 起临时 crew codex 会话(CREW_STATE 隔离不必要,用真 crew):
#   crew t-codex-sample --agent codex --no-tmux 不行(fg 抢终端)——直接:
#   tmux new-session -d -s codex-sample 'codex'
#   send-keys 一个慢任务("数到 30,每秒一个数"),capture-pane 采 busy 态 3 帧
#   等 turn 结束 capture 采 idle 态 2 帧
# 产出:idle 特征行(输入区 placeholder 全文)与 busy 特征行(spinner 文案)贴进测试注释
```

- [ ] **Step 2: 写失败测试**(追加进 crew-wake.test.sh,复用其 tmux 会话搭建法)

用例:
17. codex idle pane(采样文本灌进 tmux pane)→ `paneIdle(pane, 'codex')` true;同 pane 对 `'claude'` false(特征正则互不误判)
18. codex busy pane(采样)→ false;两次快照间秒计数变化也被 stability 检查兜住
19. agentOfSession:无 `.agent` → claude;`.agent`=codex → codex;CREW_STATE 缺 → claude(容错)
20. wake() 对 codex 会话端到端:假 codex idle pane + `.agent`=codex → wake 返回 code 0 且 pane 收到 nudge 文本(用 pane 内容断言,非仅 rc)

- [ ] **Step 3: 跑测试确认失败**

- [ ] **Step 4: 实现** —— `CODEX_IDLE_RE`(由采样定,placeholder 全文精确串起步)、`CODEX_BUSY_RE`(采样 spinner 词表);codex 分支保留双快照 stability 与 queued 检查语义;wake()/flushOne() 处 `agentOfSession` 后传参

- [ ] **Step 5: 跑测试确认通过** + `bash test/crew-wake.test.sh` 既有 claude 用例全绿(claude 分支路径不变)

- [ ] **Step 6: Commit** `git commit -m "feat(wake): paneIdle codex 分支(真机采样特征)"`

---

### Task 7: doctor codex 项 + run-all 注册 + 发版

**Files:**
- Modify: `bin/crew.d/ops.sh`(cmd_doctor 尾部加 codex 节)
- Modify: `test/run-all.sh:91-113`(TESTS 数组)
- Modify: `CHANGELOG.md`(顶部新节)
- Modify: `test/crew-codex-agent.test.sh`(doctor 用例)

**Interfaces:**
- Consumes: Task 2 agent_of(遍历会话判类型)

- [ ] **Step 1: 写失败测试**

用例:
21. 存在 codex 会话时 doctor 输出含 `codex:` 节;无 codex 会话时不输出该节
22. codex 节检查项(假 CODEX_HOME/假 bin 注入):bin 缺失 → `✗ codex bin`;config.toml 不可解析 → `✗`;网关不可达(mock :8788 关闭)→ `✗ gateway`;全好 → `✓`(CREW_DOCTOR_SKIP_LINK 风格的测试钩子,doctor 的 codex 节读 `CREW_CODEX_BIN`/`CODEX_HOME`)

- [ ] **Step 2: 跑测试确认失败**

- [ ] **Step 3: 实现 doctor codex 节** —— 遍历 `$CS list` 任一会话 `agent_of`=codex 才进节;三项检查:bin 存在(`command -v ${CREW_CODEX_BIN:-codex}` 或 CREW_CODEX_BIN 文件存在)、config.toml 可解析(node 一行 TOML?无——用 python3 tomllib,机器有 python3;解析失败报 ✗)、`curl -fsS -m 3 :8788/health` rc。只报告不自动修(对齐 doctor 现有配置类原则)

- [ ] **Step 4: 跑测试确认通过**

- [ ] **Step 5: run-all 注册** —— TESTS 数组 `"crew-codex-agent|bash|test/crew-codex-agent.test.sh"`(插在 crew-ensure-selector 之后)

- [ ] **Step 6: 全量回归**

Run: `bash test/run-all.sh`
Expected: 全 PASS(这是合入门)

- [ ] **Step 7: 真机端到端冒烟**(手动验证步,记录输出)

```bash
crew t-codex-smoke --agent codex --model glm/GLM-5.2 --task "回复 SMOKE-OK"
# → tmux 里 codex 起来、收到任务、回复;crew ls 显 [codex] 徽章与真实模型
# → crew send t-codex-smoke "再回一句 ACK" → pane 收到(验证 wake codex 正则)
# → crew kill t-codex-smoke 后 crew t-codex-smoke → resume 接上历史
# → crew switch t-codex-smoke 选 GLM-5.4 → 重启后 /model 显示新模型
```

- [ ] **Step 8: CHANGELOG 发版**(SemVer:minor —— 新功能向后兼容;顶部加节,`crew version` 渲染验证)后 Commit `git commit -m "feat: codex agent 平级融入(菜单/switch/ls/wake/doctor) v<x.y.z>"`

---

## Self-Review 结论

- Spec 覆盖:§5.1→T1、§5.2→T3、§5.3→T4、§5.4→T4、§5.5→T2/T5/T7、§5.6→T6、§6 全部测试条目映射 T1-T7 用例 ①-㉒、§7 风险表防线落 T3(护栏/逗号串/回填歧义)、T6(busy 采样)
- Step 扫描:每步一事;回填算法给了伪码(非显而易见),其余仅签名+断言
- 类型一致性:`agent_pid_of <ppid> <agent>`/`agent_of <name>`/`build_codex_argv`/`codex_sid_ok`/`codex_backfill_sid <dir> <before_ts>`/`_codex_gateway_models [key_alias]`/`_crew_lookup_key` 各任务引用同名同参
- Review Focus 5 条各有落点测试(T3⑨/T6⑰⑱/T3⑥/T3①-⑧含空格 selector/T3③)
- 篇幅:伪码仅回填一处,其余为签名级 —— 无转写代码
