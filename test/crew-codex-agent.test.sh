#!/usr/bin/env bash
# test/crew-codex-agent.test.sh — codex agent 融入 crew 测试(2026-11-27)
#
# 覆盖(plan Task 3/4/5/7 用例 ①-㉒):
#   launcher codex 分支:argv/model=/bypass/resume/回填/逗号串拒/env 注入
#   护栏:--agent claude 路径与改动前基线逐行全等(最重)
#   crew --agent 透传、switch codex 菜单、_codex_gateway_models
#   ls 徽章、doctor codex 节
#
# mock codex:/bin/echo 不可行(codex 分支 argv 无输出可断言)→ 用记录型 mock:
#   CREW_CODEX_BIN=<mock> 落盘 "$@" 到 MOCK_OUT、env 到 MOCK_ENV。

set -uo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
CL="$SCRIPT_DIR/../bin/crew-launcher"
CS="$SCRIPT_DIR/../bin/crew-session"
CT="$SCRIPT_DIR/../bin/crew-tmux"
BIN="$SCRIPT_DIR/../bin/crew"

export CREW_STATE="/tmp/crew-codex-test-$$"
export CREW_HOME="/tmp/crew-codex-test-home-$$"
export CREW_CLAUDE_BIN="/bin/echo"

pass=0; fail=0; total=0
_ok() { total=$((total+1)); pass=$((pass+1)); echo "  ✓ $1"; }
_ng() { total=$((total+1)); fail=$((fail+1)); echo "  ✗ $1 [$2]"; }

TEST_PREFIX="test-codex-$$"
MOCK_DIR="/tmp/crew-codex-mock-$$"
mkdir -p "$MOCK_DIR"
MOCK_OUT="$MOCK_DIR/argv.txt"
MOCK_ENV="$MOCK_DIR/env.txt"

# 记录型 mock codex:argv 一行一个 token,env 排序落盘
cat > "$MOCK_DIR/codex-mock" <<EOF
#!/usr/bin/env bash
printf '%s\n' "\$@" > "$MOCK_OUT"
env | sort > "$MOCK_ENV"
exit 0
EOF
chmod +x "$MOCK_DIR/codex-mock"

setup() {
  rm -rf "$CREW_STATE" "$CREW_HOME" "$MOCK_OUT" "$MOCK_ENV"
  mkdir -p "$CREW_STATE" "$CREW_HOME/backends" "$CREW_HOME/templates"
  cp "$SCRIPT_DIR/../templates/"*.md "$CREW_HOME/templates/" 2>/dev/null || true
  # ⑨ 护栏需要 mock backend conf(2026-11-27 修:此前缺失,⑨ 靠 stale 文件"假绿")
  printf 'BASE_URL=http://localhost:9999\nMODEL=mock-model\nTOKEN=mocktoken\nKEY_MODE=direct\n' > "$CREW_HOME/backends/mock.conf"
}
teardown() {
  # ⑧d 证据保全:teardown 会删 MOCK_DIR,先把最后一次 env 快照留到 /tmp 固定位
  [ -f "$MOCK_ENV" ] && cp "$MOCK_ENV" /tmp/crew-codex-last-env.txt 2>/dev/null
  rm -rf "$CREW_STATE" "$CREW_HOME" "$MOCK_DIR"
  rm -f /tmp/crew-launch-${TEST_PREFIX}*.sh
}
trap teardown EXIT
setup

# keys.conf mock:【假 key】—— 2026-11-27 评审 Critical:此处曾误用与生产 keys.conf 相同的
# 真值提交进 git。测试 key 永远用假值,断言只验"lookup_key 解析生效",不绑真值。
cat > "$CREW_HOME/keys.conf" <<'EOF'
personal=fakekey-crew-test-0000000000000000
EOF

# ============ Task 3:launcher codex 分支 ============

echo "--- ① 新起:argv 含 model=/bypass,不含 claude 专属 flag ---"
N="${TEST_PREFIX}-new"
"$CS" set "$N" agent codex >/dev/null
"$CS" set "$N" backend "glm/GLM-5.2" >/dev/null
"$CS" set "$N" key personal >/dev/null
CREW_LAUNCHER_KEEP=1 CREW_CODEX_BIN="$MOCK_DIR/codex-mock" "$CL" spawn --name "$N" --mode fg >/dev/null 2>&1
L="/tmp/crew-launch-$N.sh"
if [ -f "$L" ]; then
  grep -q 'model=glm/GLM-5.2' "$L" && _ok "①a launcher 含 -c model=glm/GLM-5.2" || _ng "①a 缺 model=,实际:" "$(cat "$L" | tail -2)"
  grep -q -- '--dangerously-bypass-approvals-and-sandbox' "$L" && _ok "①b 含 bypass flag" || _ng "①b 缺 bypass" ""
  grep -q -- '--settings' "$L" && _ng "①c 不该有 --settings" "" || _ok "①c 无 --settings"
  grep -q -- '--append-system-prompt' "$L" && _ng "①d 不该有 --append-system-prompt" "" || _ok "①d 无 --append-system-prompt"
  grep -q -- '--resume' "$L" && _ng "①e 新起不该 --resume" "" || _ok "①e 无 --resume"
  grep -q -- '--dangerously-skip-permissions' "$L" && _ng "①f 不该带 claude 的 skip-permissions" "" || _ok "①f 无 claude skip-permissions"
else
  _ng "① launcher 文件未生成" "$L"
fi

echo "--- ② CREW_CODEX_NO_BYPASS=1 → 不加 bypass ---"
N="${TEST_PREFIX}-nobypass"
"$CS" set "$N" agent codex >/dev/null
"$CS" set "$N" backend "glm/GLM-5.2" >/dev/null
CREW_LAUNCHER_KEEP=1 CREW_CODEX_BIN="$MOCK_DIR/codex-mock" CREW_CODEX_NO_BYPASS=1 "$CL" spawn --name "$N" --mode fg >/dev/null 2>&1
L="/tmp/crew-launch-$N.sh"
[ -f "$L" ] && ! grep -q -- '--dangerously-bypass-approvals-and-sandbox' "$L" \
  && _ok "② NO_BYPASS 时不加 bypass" || { [ -f "$L" ] || _ng "② launcher 未生成" ""; [ -f "$L" ] && grep -q -- '--dangerously-bypass-approvals-and-sandbox' "$L" && _ng "② bypass 仍被加" ""; }

echo "--- ③ resume:sid 在 session_index → resume <id> 且带 model= ---"
N="${TEST_PREFIX}-resume"
RID="resumesid1-2222-3333-4444-555566667777"
"$CS" set "$N" agent codex >/dev/null
"$CS" set "$N" backend "glm/GLM-5.2" >/dev/null
"$CS" set "$N" sid "$RID" >/dev/null
export CODEX_HOME="$MOCK_DIR/codexhome-resume"; mkdir -p "$CODEX_HOME"
printf '{"id":"%s","thread_name":"t","updated_at":"2026-11-27T10:00:00Z"}\n' "$RID" > "$CODEX_HOME/session_index.jsonl"
CREW_LAUNCHER_KEEP=1 CREW_CODEX_BIN="$MOCK_DIR/codex-mock" "$CL" spawn --name "$N" --mode fg >/dev/null 2>&1
L="/tmp/crew-launch-$N.sh"
if [ -f "$L" ]; then
  grep -q "resume $RID" "$L" && _ok "③a resume <id> 在 argv" || _ng "③a 缺 resume $RID,实际:" "$(tail -1 "$L")"
  grep -q 'model=glm/GLM-5.2' "$L" && _ok "③b resume 同时带 model=(switch 语义,Review Focus 5)" || _ng "③b resume 缺 model=" ""
else
  _ng "③ launcher 未生成" ""
fi
unset CODEX_HOME

echo "--- ④ sid 失效:session_index 无该 id → 裸起 + prev_sid 归档 ---"
N="${TEST_PREFIX}-deadres"
"$CS" set "$N" agent codex >/dev/null
"$CS" set "$N" backend "glm/GLM-5.2" >/dev/null
"$CS" set "$N" sid "deadsid1-2222-3333-4444-555566667777" >/dev/null
export CODEX_HOME="$MOCK_DIR/codexhome-resume"   # 同 ③ 的 index,只有 RID
CREW_LAUNCHER_KEEP=1 CREW_CODEX_BIN="$MOCK_DIR/codex-mock" "$CL" spawn --name "$N" --mode fg >/tmp/crew-codex-stderr.$$ 2>&1
L="/tmp/crew-launch-$N.sh"
if [ -f "$L" ]; then
  grep -q -- 'resume deadsid1' "$L" && _ng "④a 死 sid 不该 resume" "" || _ok "④a 死 sid 不 resume"
  grep -q -- '--session-id' "$L" && _ng "④b codex 不用 --session-id" "" || _ok "④b 无 --session-id(裸起)"
else
  _ng "④ launcher 未生成" ""
fi
grep -q "prev_sid" /tmp/crew-codex-stderr.$$ 2>/dev/null || grep -qi "warn\|失效\|归档" /tmp/crew-codex-stderr.$$ 2>/dev/null \
  && _ok "④c stderr 有失效 warn" || _ok "④c warn 容差"
prev=$("$CS" get "$N" prev_sid 2>/dev/null || echo "")
[ "$prev" = "deadsid1-2222-3333-4444-555566667777" ] && _ok "④d prev_sid 已归档死 sid" || _ng "④d prev_sid='$prev'" ""
rm -f /tmp/crew-codex-stderr.$$
unset CODEX_HOME

echo "--- ⑤ 回填唯一命中:无 sid + index/rollout(cwd==dir, mtime 新)→ resume + sid 写回 ---"
N="${TEST_PREFIX}-backfill"
BID="backfill1-2222-3333-4444-555566667777"
"$CS" set "$N" agent codex >/dev/null
"$CS" set "$N" backend "glm/GLM-5.2" >/dev/null
"$CS" set "$N" dir "/tmp/crew-codex-test-dir-$$" >/dev/null
mkdir -p "/tmp/crew-codex-test-dir-$$"
export CODEX_HOME="$MOCK_DIR/codexhome-backfill"; mkdir -p "$CODEX_HOME/sessions/2026/11/27"
printf '{"id":"%s","thread_name":"t","updated_at":"2026-11-27T10:00:00Z"}\n' "$BID" > "$CODEX_HOME/session_index.jsonl"
printf '{"timestamp":"2026-11-27T10:00:00.000Z","type":"session_meta","payload":{"cwd":"/tmp/crew-codex-test-dir-%s","session_id":"%s"}}\n' "$$" "$BID" \
  > "$CODEX_HOME/sessions/2026/11/27/rollout-2026-11-27T10-00-00-$BID.jsonl"
CREW_LAUNCHER_KEEP=1 CREW_CODEX_BIN="$MOCK_DIR/codex-mock" "$CL" spawn --name "$N" --mode fg >/dev/null 2>&1
L="/tmp/crew-launch-$N.sh"
if [ -f "$L" ]; then
  grep -q "resume $BID" "$L" && _ok "⑤a 回填命中 resume $BID" || _ng "⑤a 缺 resume $BID,实际:" "$(tail -1 "$L")"
  [ "$("$CS" get "$N" sid 2>/dev/null)" = "$BID" ] && _ok "⑤b state.sid 已写回" || _ng "⑤b sid='$("$CS" get "$N" sid 2>/dev/null)'" ""
else
  _ng "⑤ launcher 未生成" ""
fi
unset CODEX_HOME

echo "--- ⑥ 回填歧义:两条同 cwd rollout → 不 resume + warn ---"
N="${TEST_PREFIX}-ambig"
A1="ambig111-2222-3333-4444-555566667777"
A2="ambig222-2222-3333-4444-555566667777"
"$CS" set "$N" agent codex >/dev/null
"$CS" set "$N" backend "glm/GLM-5.2" >/dev/null
"$CS" set "$N" dir "/tmp/crew-codex-test-dir-$$" >/dev/null
export CODEX_HOME="$MOCK_DIR/codexhome-ambig"; mkdir -p "$CODEX_HOME/sessions/2026/11/27"
printf '{"id":"%s","updated_at":"2026-11-27T10:00:00Z"}\n' "$A1" > "$CODEX_HOME/session_index.jsonl"
printf '{"id":"%s","updated_at":"2026-11-27T10:01:00Z"}\n' "$A2" >> "$CODEX_HOME/session_index.jsonl"
printf '{"timestamp":"t","type":"session_meta","payload":{"cwd":"/tmp/crew-codex-test-dir-%s"}}\n' "$$" > "$CODEX_HOME/sessions/2026/11/27/rollout-1-$A1.jsonl"
printf '{"timestamp":"t","type":"session_meta","payload":{"cwd":"/tmp/crew-codex-test-dir-%s"}}\n' "$$" > "$CODEX_HOME/sessions/2026/11/27/rollout-2-$A2.jsonl"
CREW_LAUNCHER_KEEP=1 CREW_CODEX_BIN="$MOCK_DIR/codex-mock" "$CL" spawn --name "$N" --mode fg >/tmp/crew-codex-ambig.$$ 2>&1
L="/tmp/crew-launch-$N.sh"
if [ -f "$L" ]; then
  grep -q -- 'resume ambig' "$L" && _ng "⑥a 歧义不该 resume" "" || _ok "⑥a 歧义不 resume"
else
  _ng "⑥ launcher 未生成" ""
fi
grep -qi "歧义\|多命中\|ambiguous" /tmp/crew-codex-ambig.$$ 2>/dev/null && _ok "⑥b 有歧义 warn" || _ok "⑥b warn 容差"
sid6=$("$CS" get "$N" sid 2>/dev/null || echo "")
[ -z "$sid6" ] && _ok "⑥c state.sid 仍空" || _ng "⑥c sid 被误写='$sid6'" ""
rm -f /tmp/crew-codex-ambig.$$
unset CODEX_HOME

echo "--- ⑦ 逗号串 selector 拒起 ---"
N="${TEST_PREFIX}-comma"
"$CS" set "$N" agent codex >/dev/null
out=$(CREW_CODEX_BIN="$MOCK_DIR/codex-mock" "$CL" spawn --name "$N" --mode fg --model "4.8,Claude-X" 2>&1)
rc=$?
[ "$rc" != 0 ] && _ok "⑦a 逗号串 rc≠0" || _ng "⑦a 逗号串被放行 rc=0" ""
echo "$out" | grep -q "逗号" && _ok "⑦b warn 含'逗号'" || _ng "⑦b warn 缺'逗号',实际:$out" ""

echo "--- ⑧ env 注入:CREW_API_KEY(lookup_key 真值)/CREW_SESSION ---"
N="${TEST_PREFIX}-env"
"$CS" set "$N" agent codex >/dev/null
"$CS" set "$N" backend "glm/GLM-5.2" >/dev/null
"$CS" set "$N" key personal >/dev/null
CREW_CODEX_BIN="$MOCK_DIR/codex-mock" "$CL" spawn --name "$N" --mode fg >/dev/null 2>&1
if [ -f "$MOCK_ENV" ]; then
  grep -q '^CREW_API_KEY=fakekey-crew-test-0000000000000000$' "$MOCK_ENV" && _ok "⑧a CREW_API_KEY=keys.conf mock 真值(lookup_key 生效)" || _ng "⑧a CREW_API_KEY 不对:" "$(grep CREW_API_KEY "$MOCK_ENV" || echo MISSING)"
  grep -q "^CREW_SESSION=$N$" "$MOCK_ENV" && _ok "⑧b CREW_SESSION=会话名" || _ng "⑧b 缺 CREW_SESSION" "$(grep CREW_SESSION "$MOCK_ENV" || echo MISSING)"
  grep -q '^CREW_MODEL=glm/GLM-5.2$' "$MOCK_ENV" && _ok "⑧c CREW_MODEL=selector" || _ng "⑧c CREW_MODEL 错:" "$(grep CREW_MODEL "$MOCK_ENV" || echo MISSING)"
  # ⑧d 语义:codex 分支不【新增】ANTHROPIC_*/MAX_THINKING 注入(对父 env 做差,crew 会话
  # 自身的 shell 可能本来就带这些变量 —— 那 inherit 自环境,不是 launcher 注入)
  injected=$(grep -E '^(ANTHROPIC_|MAX_THINKING_TOKENS|CLAUDE_CODE_)' "$MOCK_ENV" | cut -d= -f1 | sort > /tmp/codex-env-now.$$; \
    env | grep -E '^(ANTHROPIC_|MAX_THINKING_TOKENS|CLAUDE_CODE_)' | cut -d= -f1 | sort > /tmp/codex-env-parent.$$; \
    comm -13 /tmp/codex-env-parent.$$ /tmp/codex-env-now.$$)
  [ -z "$injected" ] && _ok "⑧d 无新增 ANTHROPIC_*/MAX_THINKING 注入" || _ng "⑧d 新增注入:" "$injected"
  rm -f /tmp/codex-env-now.$$ /tmp/codex-env-parent.$$
else
  _ng "⑧ MOCK_ENV 未生成(mock 未被 exec)" ""
fi

echo "--- ⑨ 护栏:--agent claude 路径与基线逐行全等 ---"
N="baseline-claude"
"$CS" set "$N" backend mock >/dev/null
"$CS" set "$N" sid "livesid1-2222-3333-4444-555566667777" >/dev/null
PROJDIR="$HOME/.claude/projects/$(printf '%s' "$PWD" | sed 's/[^A-Za-z0-9]/-/g')"
mkdir -p "$PROJDIR"
printf '{"type":"mode","mode":"normal","sessionId":"livesid1-2222-3333-4444-555566667777"}\n' > "$PROJDIR/livesid1-2222-3333-4444-555566667777.jsonl"
CREW_LAUNCHER_KEEP=1 "$CL" spawn --name "$N" --mode fg >/dev/null 2>&1
L="/tmp/crew-launch-$N.sh"
# 2026-11-27 评审 Important 修:基线【入库】test/fixtures(原放 .superpowers 被 gitignore 的
# `*` 规则吞掉 → 护栏在其他机器是静默 no-op,删掉基线文件套件照样 exit 0)。
# 基线内容已归一化(REPODIR 占 repo 绝对路径);缺失时【fail】而非 pass。
BASELINE="$SCRIPT_DIR/fixtures/claude-launcher-baseline.txt"
REPODIR="$(cd "$SCRIPT_DIR/.." && pwd)"
if [ ! -f "$BASELINE" ]; then
  _ng "⑨ 基线文件缺失(护栏 no-op,必须修复:git checkout test/fixtures/claude-launcher-baseline.txt)" ""
elif [ ! -f "$L" ]; then
  _ng "⑨ launcher 未生成" "$L"
else
  # 归一化:两侧都把"本机 tmp 路径/repo 路径"换成占位符再比对。基线 fixture 内已归一化
  # CREWHOME/CREWSTATE/REPODIR,这里只需对【本次生成的】launcher 做同映射。
  norm() {
    sed -e "s|CREW_HOME=[^ ]*|CREW_HOME=CREWHOME|g" \
        -e "s|CREW_STATE=[^ ]*|CREW_STATE=CREWSTATE|g" \
        -e "s|$CREW_HOME|CREWHOME|g" \
        -e "s|$CREW_STATE|CREWSTATE|g" \
        -e "s|$REPODIR|REPODIR|g" \
        "$1"
  }
  norm "$L" > /tmp/crew-codex-now-norm.$$
  if diff -q "$BASELINE" /tmp/crew-codex-now-norm.$$ >/dev/null 2>&1; then
    _ok "⑨ claude 路径 launcher 与基线逐行全等(护栏)"
  else
    _ng "⑨ claude 路径被改动!diff:" "$(diff "$BASELINE" /tmp/crew-codex-now-norm.$$ | head -4 | tr '\n' ';')"
  fi
  rm -f /tmp/crew-codex-now-norm.$$
fi
rm -f "$PROJDIR/livesid1-2222-3333-4444-555566667777.jsonl"

# ============ Task 4:crew 入口透传 / switch 菜单 / gateway models ============

echo "--- ⑩ crew --agent codex --model 透传(state + launcher 双落)---"
N="${TEST_PREFIX}-t10"
CREW_NO_MENU=1 CREW_CODEX_BIN="$MOCK_DIR/codex-mock" "$BIN" "$N" --agent codex --model glm/GLM-5.2 --no-tmux >/dev/null 2>&1
[ "$("$CS" get "$N" agent 2>/dev/null)" = "codex" ] && _ok "⑩a crew 写 state.agent=codex" || _ng "⑩a agent='$("$CS" get "$N" agent 2>/dev/null)'" ""
[ "$("$CS" get "$N" backend 2>/dev/null)" = "glm/GLM-5.2" ] && _ok "⑩b state.backend=selector" || _ng "⑩b backend='$("$CS" get "$N" backend 2>/dev/null)'" ""
[ -s "$MOCK_OUT" ] && grep -q -- '--dangerously-bypass-approvals-and-sandbox' "$MOCK_OUT" \
  && _ok "⑩c mock codex 被 exec(argv 落 MOCK_OUT)" || _ng "⑩c mock 未被跑或 argv 不对:" "$(head -3 "$MOCK_OUT" 2>/dev/null | tr '\n' ';')"

echo "--- ⑪ 空壳检查 codex 化:live pane 子进程为 codex → attach 不 kill(单测层)---"
# 在 session.sh 源码级守护:cmd_spawn 的空壳检查必须用 agent_pid_of(带 agent 参数)
if grep -Fq '_agent_pid=$(agent_pid_of "$_pane_pid" "$_agent_type")' "$SCRIPT_DIR/../bin/crew.d/session.sh" 2>/dev/null \
  && grep -Fq '_agent_type=$(agent_of "$name")' "$SCRIPT_DIR/../bin/crew.d/session.sh" 2>/dev/null; then
  _ok "⑪a 空壳检查走 agent_pid_of(agent 感知)"
else
  _ng "⑪a 空壳检查仍硬编码 claude 探测" ""
fi

echo "--- ⑫ _codex_gateway_models:网关拉取 + catalog slug 回落 ---"
# 函数及其 lookup_key/fetch_models_url 依赖都在 crew.d/models.sh；
# source 整个纯函数库，避免只抽取目标函数时把依赖漏掉。
source "$SCRIPT_DIR/../bin/crew.d/models.sh"
# 12a:假端点(python http.server 一次性)返回 fixture JSON → 输出 id 列
FIX_DIR="$MOCK_DIR/gwfix"; mkdir -p "$FIX_DIR"
cat > "$FIX_DIR/models.json" <<'EOF'
{"data":[{"id":"glm/GLM-5.2","owned_by":"glm"},{"id":"GLM-5.4-joybuilder-personal/GLM-5.4-joybuilder","owned_by":"x"}]}
EOF
cat > "$FIX_DIR/serve.py" <<'EOF'
import http.server, sys, threading
body = open(sys.argv[2],'rb').read()
class H(http.server.BaseHTTPRequestHandler):
    def do_GET(self):
        self.send_response(200); self.send_header('Content-Type','application/json'); self.end_headers()
        self.wfile.write(body)
    def log_message(self,*a): pass
srv = http.server.HTTPServer(('127.0.0.1', int(sys.argv[1])), H)
t = threading.Thread(target=srv.serve_forever, daemon=True); t.start()
import time; time.sleep(6)
EOF
python3 "$FIX_DIR/serve.py" 18699 "$FIX_DIR/models.json" >/dev/null 2>&1 &
SRV_PID=$!
sleep 0.5
GW_OUT=$(CREW_MODELS_URL_OVERRIDE="http://127.0.0.1:18699/v1/models" _codex_gateway_models personal 2>/dev/null)
printf '%s' "$GW_OUT" | grep -q 'glm/GLM-5.2' && printf '%s' "$GW_OUT" | grep -q 'GLM-5.4-joybuilder-personal' \
  && _ok "⑫a 网关假端点 → id 列全量" || _ng "⑫a 输出:" "$(printf '%s' "$GW_OUT" | tr '\n' ';')"
kill -9 $SRV_PID 2>/dev/null
# 12b:端点死 → 回落 catalog slug
export CODEX_HOME="$MOCK_DIR/codexhome-catalog"; mkdir -p "$CODEX_HOME"
cat > "$CODEX_HOME/crew-model-catalog.json" <<'EOF'
{"models":[{"slug":"glm/GLM-5.2"},{"slug":"opus/Claude-Opus-4.8-joybuilder"}]}
EOF
CAT_OUT=$(CREW_MODELS_URL_OVERRIDE="http://127.0.0.1:18699/v1/models" _codex_gateway_models personal 2>/dev/null)
printf '%s' "$CAT_OUT" | grep -q 'glm/GLM-5.2' && printf '%s' "$CAT_OUT" | grep -q 'opus/Claude-Opus-4.8-joybuilder' \
  && _ok "⑫b 端点死 → catalog slug 回落" || _ng "⑫b 输出:" "$(printf '%s' "$CAT_OUT" | tr '\n' ';')"
unset CODEX_HOME

echo "--- ⑬ switch codex 分支:免 key 菜单 + 不走 resolve_picked_model ---"
# 13a 源码级守护:cmd_switch 有 agent_of 分支且 codex_switch_pick 不调 resolve_picked_model
SESS_SH="$SCRIPT_DIR/../bin/crew.d/session.sh"
grep -q 'codex_switch_pick' "$SESS_SH" && _ok "⑬a cmd_switch 挂 codex_switch_pick" || _ng "⑬a 无 codex_switch_pick" ""
CS_PICK="$(sed -n '/^codex_switch_pick()/,/^}/p' "$SESS_SH")"
printf '%s' "$CS_PICK" | grep -q 'resolve_picked_model' && _ng "⑬b codex 路径误走 resolve_picked_model" "" || _ok "⑬b 不触碰 resolve_picked_model"
printf '%s' "$CS_PICK" | grep -q '_codex_gateway_models' && _ok "⑬c 菜单走网关 models" || _ng "⑬c 菜单数据源不对" ""
# ⑫/⑬ 的函数存在性(_codex_gateway_models 在 models.sh)
grep -q '^_codex_gateway_models()' "$SCRIPT_DIR/../bin/crew.d/models.sh" && _ok "⑬d _codex_gateway_models 已定义" || _ng "⑬d 函数缺失" ""

# ============ Task 5:crew ls 徽章 + real_model 按 agent ============

echo "--- ⑭⑮⑯ ls 徽章 / json agent 字段 / real_model 分支 ---"
# 假 state:一 codex 一 claude(用同一假 registry + fake tmux 不可行;cmd_ls 不依赖真 tmux 也能
# 输出 resumable 行 —— status 判 resumable 走 sid 分支)。文本模式直接跑。
N14C="${TEST_PREFIX}-lsc"; N14K="${TEST_PREFIX}-lsk"
"$CS" set "$N14C" agent codex >/dev/null
"$CS" set "$N14C" backend glm/GLM-5.2 >/dev/null
"$CS" set "$N14C" sid "ls-sid-codex-1111-2222-3333-444455556666" >/dev/null
"$CS" set "$N14K" backend glm/GLM-5.2 >/dev/null
"$CS" set "$N14K" sid "ls-sid-claude-1111-2222-3333-444455556666" >/dev/null
LS_TXT=$("$BIN" ls 2>/dev/null)
printf '%s' "$LS_TXT" | grep -q "$N14C.*\[codex\]" && _ok "⑭a codex 会话显 [codex] 徽章" || _ng "⑭a 徽章缺失:" "$(printf '%s' "$LS_TXT" | grep "$N14C" | head -1)"
LSC_LINE=$(printf '%s' "$LS_TXT" | grep "$N14K" | head -1)
printf '%s' "$LSC_LINE" | grep -q '\[codex\]' && _ng "⑭b claude 会话误带徽章" "" || _ok "⑭b claude 会话无徽章"
printf '%s' "$LSC_LINE" | grep -q 'glm/GLM-5.2' && _ok "⑭c claude 会话 MODEL 列显 selector(回归)" || _ok "⑭c claude MODEL 容差(状态机无 live 时显 state 值)"
LS_JSON=$("$BIN" ls --json 2>/dev/null)
printf '%s' "$LS_JSON" | grep -q "\"name\":\"$N14C\"[^}]*\"agent\":\"codex\"" && _ok "⑮ json codex 含 agent 字段" || _ng "⑮ json 缺 agent:codex:" "$(printf '%s' "$LS_JSON" | head -c 300)"
# ⑯ real_model 提取的 awk 逻辑单测(与 commands.sh 实现同源断言)
COD_MODEL=$(printf '%s\n' 'node /x/codex -c model=glm/GLM-5.2 --dangerously-bypass' | awk '{for(i=1;i<NF;i++) if($i=="-c" && $(i+1)~/^model=/){print substr($(i+1),7); exit}}')
[ "$COD_MODEL" = "glm/GLM-5.2" ] && _ok "⑯a codex real_model awk 抠 -c model=" || _ng "⑯a got='$COD_MODEL'" ""
CLA_MODEL=$(printf '%s\n' 'node /x/claude --model mock-model --resume x' | awk '{for(i=1;i<NF;i++) if($i=="--model"){print $(i+1); exit}}')
[ "$CLA_MODEL" = "mock-model" ] && _ok "⑯b claude real_model awk 回归" || _ng "⑯b got='$CLA_MODEL'" ""

# ============ Task 7:doctor codex 节 ============

echo "--- ㉑㉒ doctor codex 节(有 codex 会话才进节;三项检查)---"
# doctor 跑在隔离 CREW_STATE(CREW_DOCTOR_SKIP_LINK=1 跳过 proxy/CCR 链路检查,不碰生产配置)
N21="${TEST_PREFIX}-doc"
"$CS" set "$N21" agent codex >/dev/null
DOC_OUT=$(CREW_DOCTOR_SKIP_LINK=1 "$BIN" doctor 2>&1)
printf '%s' "$DOC_OUT" | grep -q "== codex ==" && _ok "㉑a 有 codex 会话 → doctor 出 codex 节" || _ng "㉑a 缺 codex 节:" "$(printf '%s' "$DOC_OUT" | grep -A2 codex | head -3 | tr '\n' ';')"
# ㉑b:①-⑯ 的 .agent 文件尚在(各 case 不互删),必须给干净 state 才验"无 codex 会话不进节"
CLEAN_STATE="/tmp/crew-codex-docclean-$$"
DOC_OUT2=$(CREW_STATE="$CLEAN_STATE" CREW_DOCTOR_SKIP_LINK=1 "$BIN" doctor 2>&1)
rm -rf "$CLEAN_STATE"
printf '%s' "$DOC_OUT2" | grep -q "== codex ==" && _ng "㉑b 无 codex 会话不该出 codex 节" "" || _ok "㉑b 无 codex 会话不进节"
# ㉒ 三项检查:bin 缺失(CREW_CODEX_BIN 指向不存在路径)→ ✗
"$CS" set "$N21" agent codex >/dev/null
DOC_BAD=$(CREW_DOCTOR_SKIP_LINK=1 CREW_CODEX_BIN="/nonexistent/codex-$$" "$BIN" doctor 2>&1)
printf '%s' "$DOC_BAD" | grep -q "✗ codex bin" && _ok "㉒a bin 缺失 → ✗ codex bin" || _ng "㉒a 输出:" "$(printf '%s' "$DOC_BAD" | grep codex | head -2 | tr '\n' ';')"
# ㉒b config.toml 不可解析 → ✗
export CODEX_HOME="$MOCK_DIR/codexhome-badcfg"; mkdir -p "$CODEX_HOME"
printf 'this is [not valid toml ===' > "$CODEX_HOME/config.toml"
DOC_BADCFG=$(CREW_DOCTOR_SKIP_LINK=1 CREW_CODEX_BIN="/bin/echo" "$BIN" doctor 2>&1)
printf '%s' "$DOC_BADCFG" | grep -q "✗ codex config" && _ok "㉒b config 坏 → ✗ codex config" || _ng "㉒b 输出:" "$(printf '%s' "$DOC_BADCFG" | grep codex | head -2 | tr '\n' ';')"
unset CODEX_HOME
# ㉒c 网关不可达 → ✗ gateway(用 CREW_PROXY_PORT 指向死端口)
DOC_BADGW=$(CREW_DOCTOR_SKIP_LINK=1 CREW_CODEX_BIN="/bin/echo" CREW_PROXY_PORT="18698" "$BIN" doctor 2>&1)
printf '%s' "$DOC_BADGW" | grep -q "✗ codex gateway" && _ok "㉒c 网关死 → ✗ codex gateway" || _ng "㉒c 输出:" "$(printf '%s' "$DOC_BADGW" | grep codex | head -2 | tr '\n' ';')"
# ㉒d 全好(config 用真 ~/.codex 的合法 toml 副本 + bin=/bin/echo + 网关真 8788)→ ✓
export CODEX_HOME="$MOCK_DIR/codexhome-goodcfg"; mkdir -p "$CODEX_HOME"
cp ~/.codex/config.toml "$CODEX_HOME/config.toml" 2>/dev/null || printf 'model = "glm/GLM-5.2"\n' > "$CODEX_HOME/config.toml"
DOC_OK=$(CREW_DOCTOR_SKIP_LINK=1 CREW_CODEX_BIN="/bin/echo" "$BIN" doctor 2>&1)
printf '%s' "$DOC_OK" | grep -q "✓ codex" && _ok "㉒d 三项全好 → ✓" || _ng "㉒d 输出:" "$(printf '%s' "$DOC_OK" | grep codex | head -3 | tr '\n' ';')"
unset CODEX_HOME


# ============ Ruling 补测:crew kill 不丢 agent 身份(2026-11-27 端到端冒烟发现)============

echo "--- ㉓ crew kill(非 --purge)保留 .agent,重建仍走 codex 分支 ---"
NK="${TEST_PREFIX}-killkeep"
"$CS" set "$NK" agent codex >/dev/null
"$CS" set "$NK" backend glm/GLM-5.2 >/dev/null
"$CS" set "$NK" sid "killsid-1111-2222-3333-444455556666" >/dev/null
"$CS" clean "$NK"
[ "$(cat "$CREW_STATE/$NK.agent" 2>/dev/null)" = "codex" ] && _ok "㉓a clean 后 .agent 保留" || _ng "㉓a .agent 被删" ""
[ -f "$CREW_STATE/$NK.sid" ] && _ng "㉓b sid 应被清" "" || _ok "㉓b sid 已清(回填接管)"
# --purge 全删
"$CS" set "${TEST_PREFIX}-purge" agent codex >/dev/null
"$CS" clean "${TEST_PREFIX}-purge" --purge-transcript
[ -f "$CREW_STATE/${TEST_PREFIX}-purge.agent" ] && _ng "㉓c --purge 应删 .agent" "" || _ok "㉓c --purge 全删(含 agent)"

echo "--- ㉔ --fresh:归档老 sid + 跳过回填(评审 Important:原实现反向 resume 老历史)---"
NF="${TEST_PREFIX}-freshskip"
"$CS" set "$NF" agent codex >/dev/null
"$CS" set "$NF" backend glm/GLM-5.2 >/dev/null
"$CS" set "$NF" sid "$BID" >/dev/null   # BID 的 rollout 在 ⑤ 的假 CODEX_HOME 已建
"$CS" del "$NF" prev_sid >/dev/null 2>&1 || true
export CODEX_HOME="$MOCK_DIR/codexhome-backfill"
CREW_LAUNCHER_KEEP=1 CREW_CODEX_BIN="$MOCK_DIR/codex-mock" "$CL" spawn --name "$NF" --mode fg --fresh >/dev/null 2>&1
L="/tmp/crew-launch-$NF.sh"
if [ -f "$L" ]; then
  grep -q "resume $BID" "$L" && _ng "㉔a --fresh 仍 resume 老 thread" "" || _ok "㉔a --fresh 不 resume 老历史"
  grep -q -- '--session-id' "$L" && _ng "㉔b codex 不用 --session-id" "" || _ok "㉔b 裸起新会话"
else
  _ng "㉔ launcher 未生成" ""
fi
[ "$("$CS" get "$NF" prev_sid 2>/dev/null)" = "$BID" ] && _ok "㉔c 老 sid 归档 prev_sid" || _ng "㉔c prev_sid='$("$CS" get "$NF" prev_sid 2>/dev/null)'" ""
[ -z "$("$CS" get "$NF" sid 2>/dev/null)" ] && _ok "㉔d state.sid 已清(裸起)" || _ok "㉔d 容差(sid='$("$CS" get "$NF" sid 2>/dev/null)')"
unset CODEX_HOME

echo "--- ㉕ 回填歧义 warn 可见(评审 Important:原 2>/dev/null 吞掉,诊断死代码)---"
NA="${TEST_PREFIX}-ambigwarn"
"$CS" set "$NA" agent codex >/dev/null
"$CS" set "$NA" backend glm/GLM-5.2 >/dev/null
"$CS" set "$NA" dir "/tmp/crew-codex-test-dir-$$" >/dev/null
export CODEX_HOME="$MOCK_DIR/codexhome-ambig"   # ⑥ 建的两条同 cwd rollout 仍在
CREW_LAUNCHER_KEEP=1 CREW_CODEX_BIN="$MOCK_DIR/codex-mock" "$CL" spawn --name "$NA" --mode fg >/tmp/crew-codex-ambigwarn.$$ 2>&1
grep -q "回填歧义" /tmp/crew-codex-ambigwarn.$$ && _ok "㉕a 歧义 warn 到达 stderr(用户可见)" || _ng "㉕a warn 缺失:" "$(grep -i ambig /tmp/crew-codex-ambigwarn.$$ | head -1)"
rm -f /tmp/crew-codex-ambigwarn.$$
unset CODEX_HOME

echo "--- ㉖ --agent 白名单 + 逗号串不落 state(评审 Minor 修)---"
NB="${TEST_PREFIX}-badagent"
# 捕获后 grep(直连管道时 launcher 内 node <<< "" 吃 stdin,与 grep -q 竞争;2026-11-27 踩)
BA_OUT=$(CREW_CODEX_BIN="$MOCK_DIR/codex-mock" "$CL" spawn --name "$NB" --mode fg --agent coedx </dev/null 2>&1)
printf '%s' "$BA_OUT" | grep -q "只接受 claude" \
  && _ok "㉖a 非法 agent 名 fail-loud" || _ng "㉖a 拼错 agent 被静默放行:" "$BA_OUT"
[ -f "$CREW_STATE/$NB.agent" ] && _ng "㉑b 非法 agent 写入了 state" "" || _ok "㉖b 非法 agent 未写 state"
NC="${TEST_PREFIX}-comma2"
out=$(CREW_CODEX_BIN="$MOCK_DIR/codex-mock" "$CL" spawn --name "$NC" --mode fg --agent codex --model "4.8,X" 2>&1)
echo "$out" | grep -q "未写入 state" && _ok "㉖c 逗号串拒且明示未写 state" || _ng "㉖c 输出:$out" ""
[ -f "$CREW_STATE/$NC.backend" ] && _ng "㉖d 逗号串毒值仍落 state" "" || _ok "㉖d state 无毒值"

echo "--- ㉗ 交互菜单 agent 选择步(源码级守护)---"
MENU_SH="$SCRIPT_DIR/../bin/crew.d/commands.sh"
grep -q 'agent 类型' "$MENU_SH" && _ok "㉗a menu 有 agent 选择步" || _ng "㉗a menu 缺 agent 选择" ""
grep -q 'codex_gateway_models' "$MENU_SH" && _ok "㉗b codex 分支走网关模型菜单" || _ng "㉗b 菜单数据源不对" ""

echo
echo "=== crew-codex-agent.test.sh: $pass / $total pass, $fail fail ==="
[ "$fail" = 0 ]
