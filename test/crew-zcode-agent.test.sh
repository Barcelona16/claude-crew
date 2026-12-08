#!/usr/bin/env bash
# Crew ZCode engine tests: isolated per-session HOME, no implicit resume, fail-loud bin check.
set -uo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
ROOT="$SCRIPT_DIR/.."
CS="$ROOT/bin/crew-session"
CL="$ROOT/bin/crew-launcher"
T="$(mktemp -d /tmp/crew-zcode-agent.XXXXXX)"
export CREW_STATE="$T/state" CREW_HOME="$T/home"
mkdir -p "$CREW_STATE" "$CREW_HOME"
trap 'rm -rf "$T" /tmp/crew-launch-zcrew-a.sh /tmp/crew-launch-zcrew-b.sh' EXIT

pass=0 fail=0 total=0
_ok() { total=$((total+1)); pass=$((pass+1)); echo "  ✓ $1"; }
_ng() { total=$((total+1)); fail=$((fail+1)); echo "  ✗ $1${2:+: $2}"; }

MOCK="$T/zcode"
CAPTURE="$T/capture"
cat > "$MOCK" <<'MOCK'
#!/usr/bin/env bash
{
  printf 'HOME=%s\n' "$HOME"
  printf 'XDG_CONFIG_HOME=%s\n' "$XDG_CONFIG_HOME"
  printf 'XDG_DATA_HOME=%s\n' "$XDG_DATA_HOME"
  printf 'XDG_CACHE_HOME=%s\n' "$XDG_CACHE_HOME"
  printf 'ZCODE_PERSONAL_PROVIDER_CONFIG_FILE=%s\n' "${ZCODE_PERSONAL_PROVIDER_CONFIG_FILE:-}"
  printf 'CREW_SESSION=%s\n' "$CREW_SESSION"
  printf 'ARGS=%s\n' "$#"
  for arg in "$@"; do printf 'ARG=%s\n' "$arg"; done
  printf '%s\n' '---'
} >> "$ZCODE_CAPTURE_FILE"
MOCK
chmod +x "$MOCK"
export CREW_LAUNCHER_KEEP=1 ZCODE_CAPTURE_FILE="$CAPTURE"
PERSONAL_PROVIDER_CONFIG="$T/shared personal provider config.json"
cat > "$PERSONAL_PROVIDER_CONFIG" <<'JSON'
{
  "config": {
    "defaultModelSelection": {"providerId": "crew-proxy"},
    "providerConfigRules": {
      "providerRules": [{
        "providerId": "crew-proxy",
        "config": {
          "api": {"type": "openai", "baseUrl": "http://127.0.0.1:8788"},
          "access": {"type": "token", "apiKey": "personal-provider-secret"},
          "personalModelIds": ["personal/model"],
          "modelOrder": ["personal/model"]
        }
      }]
    }
  }
}
JSON
TEST_USER_HOME="$T/user home"
DEFAULT_PERSONAL_PROVIDER_CONFIG="$TEST_USER_HOME/.zcode/v2/provider_config.json"
mkdir -p "$(dirname "$DEFAULT_PERSONAL_PROVIDER_CONFIG")"
cp "$PERSONAL_PROVIDER_CONFIG" "$DEFAULT_PERSONAL_PROVIDER_CONFIG"

# Fake, non-secret CCR credentials prove that each ZCode config receives only
# selectors routable by the corresponding Crew keys. Never read real key files.
cat > "$CREW_HOME/keys.conf" <<'KEYS'
alpha=fake-alpha-token
beta=fake-beta-token
KEYS
cat > "$CREW_HOME/ccr-providers.json" <<'JSON'
{
  "Providers": [
    {"name":"alpha-provider","api_key":"fake-alpha-token","models":["gpt-6","gpt-6-mini"]},
    {"name":"beta-provider","api_key":"fake-beta-token","models":["gpt-5"]},
    {"name":"not-a-crew-key","api_key":"unlisted-token","models":["must-not-appear"]}
  ]
}
JSON

echo "--- ZCode provider config gets isolated Crew model selectors ---"
SOURCE_BEFORE=$(shasum "$PERSONAL_PROVIDER_CONFIG" 2>/dev/null | awk '{print $1}')
node "$ROOT/bin/crew-zcode-config.js" --source "$PERSONAL_PROVIDER_CONFIG" \
  --dest "$T/generated/provider_config.json" \
  --providers "$CREW_HOME/ccr-providers.json" --keys "$CREW_HOME/keys.conf" \
  >/dev/null 2>"$T/config-helper.err"
helper_rc=$?
[ "$helper_rc" -eq 0 ] && _ok "辅助脚本成功生成会话 Provider 配置" \
  || _ng "辅助脚本生成配置失败" "$(cat "$T/config-helper.err")"
node - "$T/generated/provider_config.json" <<'NODE'
const fs=require("fs");
const config=JSON.parse(fs.readFileSync(process.argv[2],"utf8"));
const rule=config.config.providerConfigRules.providerRules[0];
const ids=rule.config.personalModelIds;
const order=rule.config.modelOrder;
if (!["personal/model","alpha-provider/gpt-6","alpha-provider/gpt-6-mini","beta-provider/gpt-5"].every(x=>ids.includes(x))) process.exit(1);
if (ids.includes("not-a-crew-key/must-not-appear")) process.exit(1);
if (!order.includes("alpha-provider/gpt-6") || !order.includes("beta-provider/gpt-5")) process.exit(1);
if (rule.config.access.apiKey !== "personal-provider-secret") process.exit(1);
if (rule.config.api.baseUrl !== "http://127.0.0.1:8788") process.exit(1);
NODE
[ "$?" -eq 0 ] && _ok "只加入 keys.conf 可路由模型、保留原模型顺序与源配置凭据" \
  || _ng "selector 合并结果不正确"
SOURCE_AFTER=$(shasum "$PERSONAL_PROVIDER_CONFIG" 2>/dev/null | awk '{print $1}')
[ "$SOURCE_BEFORE" = "$SOURCE_AFTER" ] && _ok "原始用户 Provider 配置保持不变" \
  || _ng "原始用户 Provider 配置被修改"
MODE=$(stat -f '%Lp' "$T/generated/provider_config.json" 2>/dev/null || stat -c '%a' "$T/generated/provider_config.json" 2>/dev/null)
[ "$MODE" = 600 ] && _ok "生成配置权限为 0600" || _ng "生成配置权限不安全" "$MODE"
if grep -Fq 'fake-alpha-token' "$T/config-helper.err" || grep -Fq 'fake-beta-token' "$T/config-helper.err"; then
  _ng "辅助脚本日志泄露测试凭据"
else
  _ok "辅助脚本日志不包含凭据"
fi

echo "--- Per-session isolated state and bare interactive launch ---"
for name in zcrew-a zcrew-b; do
  mkdir -p "$T/$name"
  "$CS" set "$name" agent zcode >/dev/null || exit 1
  if [ "$name" = zcrew-a ]; then
    HOME="$TEST_USER_HOME" CREW_ZCODE_BIN="$MOCK" \
      "$CL" spawn --name "$name" --mode fg --agent zcode --dir "$T/$name" >/dev/null 2>"$T/$name.err"
  else
    HOME="$TEST_USER_HOME" CREW_ZCODE_BIN="$MOCK" \
      CREW_ZCODE_PERSONAL_PROVIDER_CONFIG="$PERSONAL_PROVIDER_CONFIG" \
    "$CL" spawn --name "$name" --mode fg --agent zcode --dir "$T/$name" >/dev/null 2>"$T/$name.err"
  fi
  [ "$?" -eq 0 ] || _ng "$name 启动失败" "$(cat "$T/$name.err")"
done

HOME_A=$(awk -F= '/^HOME=/{print $2; exit}' "$CAPTURE")
HOME_B=$(awk -F= '/^HOME=/{n++; if(n==2){print $2; exit}}' "$CAPTURE")
[ -n "$HOME_A" ] && [ -n "$HOME_B" ] && [ "$HOME_A" != "$HOME_B" ] \
  && _ok "每个 Crew 会话分配独立 HOME" || _ng "HOME 未隔离" "$HOME_A / $HOME_B"
case "$HOME_A" in "$CREW_STATE/zcode/zcrew-a/home") _ok "首会话 HOME 位于独立 state 子目录" ;; *) _ng "首会话 HOME 路径不符" "$HOME_A" ;; esac
case "$HOME_B" in "$CREW_STATE/zcode/zcrew-b/home") _ok "次会话 HOME 位于独立 state 子目录" ;; *) _ng "次会话 HOME 路径不符" "$HOME_B" ;; esac
[ "$(grep -c '^ARGS=0$' "$CAPTURE")" -eq 2 ] \
  && _ok "无 resume/continue 或模型参数，裸起交互 TUI" || _ng "ZCode 启动参数不为空" "$(cat "$CAPTURE")"
grep -Fqx "ZCODE_PERSONAL_PROVIDER_CONFIG_FILE=$CREW_STATE/zcode/zcrew-a/home/.zcode/v2/provider_config.json" "$CAPTURE" \
  && _ok "默认个人配置复制到 zcrew-a 的独立配置（不改用户原文件）" \
  || _ng "默认 Provider 配置副本未传递" "$(grep '^ZCODE_PERSONAL_PROVIDER_CONFIG_FILE=' "$CAPTURE" | head -1)"
grep -Fqx "ZCODE_PERSONAL_PROVIDER_CONFIG_FILE=$CREW_STATE/zcode/zcrew-b/home/.zcode/v2/provider_config.json" "$CAPTURE" \
  && _ok "显式个人配置复制到 zcrew-b 的独立配置（源路径含空格）" \
  || _ng "显式 Provider 配置副本未传递" "$(grep '^ZCODE_PERSONAL_PROVIDER_CONFIG_FILE=' "$CAPTURE" | tail -1)"
for name in zcrew-a zcrew-b; do
  CONFIG="$CREW_STATE/zcode/$name/home/.zcode/v2/provider_config.json"
  node "$ROOT/bin/crew-zcode-config.js" --list-models --source "$CONFIG" \
    | grep -qxF 'beta-provider/gpt-5' \
    && _ok "$name 的 TUI 配置包含可路由 GPT 模型" \
    || _ng "$name 的 TUI 配置缺少 Crew GPT 模型"
done
echo "--- crew switch changes a ZCode model in-place and commits state only after confirmation ---"
MOCK_BIN="$T/switch-bin"
mkdir -p "$MOCK_BIN" "$CREW_STATE/zcode/zcrew-switch/home/.zcode/v2"
node "$ROOT/bin/crew-zcode-config.js" --source "$PERSONAL_PROVIDER_CONFIG" \
  --dest "$CREW_STATE/zcode/zcrew-switch/home/.zcode/v2/provider_config.json" \
  --providers "$CREW_HOME/ccr-providers.json" --keys "$CREW_HOME/keys.conf" \
  >/dev/null 2>"$T/switch-config.err" || _ng "switch 会话 Provider 配置准备失败"
"$CS" set zcrew-switch agent zcode >/dev/null
"$CS" set zcrew-switch key alpha >/dev/null
"$CS" set zcrew-switch backend alpha-provider/gpt-6 >/dev/null
"$CS" set zcrew-switch tmuxname crew-zcrew-switch >/dev/null
printf '%s' 'alpha-provider/gpt-6' > "$T/switch-active-model"
printf '0' > "$T/fzf-count"
cat > "$MOCK_BIN/fzf" <<'MOCK'
#!/usr/bin/env bash
count=$(cat "$CREW_TEST_FZF_COUNT")
count=$((count+1))
printf '%s' "$count" > "$CREW_TEST_FZF_COUNT"
if [ "$count" -eq 1 ]; then
  printf '%s\n' beta
else
  printf '%s\n' beta-provider/gpt-5
fi
MOCK
cat > "$MOCK_BIN/tmux" <<'MOCK'
#!/usr/bin/env bash
case "${1:-}" in
  list-sessions) printf '%s\n' crew-zcrew-switch ;;
  capture-pane)
    printf 'Type a prompt\n\nCurrent model: %s | enabled\n' "$(cat "$CREW_TEST_ACTIVE_MODEL")"
    ;;
  send-keys)
    prev=""
    for arg in "$@"; do
      if [ "$prev" = "-l" ]; then
        case "$arg" in
          /model\ *)
            model="${arg#/model }"
            printf '%s' "$model" > "$CREW_TEST_REQUESTED_MODEL"
            if [ "${CREW_TEST_NO_SWITCH:-0}" != 1 ]; then
              printf '%s' "$model" > "$CREW_TEST_ACTIVE_MODEL"
            fi
            ;;
        esac
      fi
      prev="$arg"
    done
    ;;
esac
MOCK
cat > "$MOCK_BIN/sleep" <<'MOCK'
#!/usr/bin/env bash
exit 0
MOCK
chmod +x "$MOCK_BIN/fzf" "$MOCK_BIN/tmux" "$MOCK_BIN/sleep"
export CREW_TEST_FZF_COUNT="$T/fzf-count"
export CREW_TEST_ACTIVE_MODEL="$T/switch-active-model"
export CREW_TEST_REQUESTED_MODEL="$T/switch-requested-model"
run_switch_pty() {
  local expected_rc="$1"; shift
  PATH="$MOCK_BIN:$PATH" "$@" python3 - "$ROOT/bin/crew" <<'PY'
import errno, os, pty, sys
pid, fd = pty.fork()
if pid == 0:
    name=os.environ.get("CREW_TEST_SWITCH_NAME", "zcrew-switch")
    os.execvpe(sys.argv[1], [sys.argv[1], "switch", name], os.environ.copy())
chunks=[]
while True:
    try:
        data=os.read(fd, 4096)
        if not data: break
        chunks.append(data)
    except OSError as e:
        if e.errno == errno.EIO: break
        raise
_, status=os.waitpid(pid, 0)
sys.stdout.buffer.write(b"".join(chunks))
sys.exit(os.waitstatus_to_exitcode(status))
PY
  local actual_rc=$?
  [ "$actual_rc" -eq "$expected_rc" ]
}
export CREW_CCR_CONFIG="$CREW_HOME/ccr-providers.json" CREW_PRUNE_AUTO=0
if run_switch_pty 0 env; then
  [ "$("$CS" get zcrew-switch key)" = beta ] \
    && _ok "crew switch 选择 beta key 后即时切到 GPT selector" \
    || _ng "成功切换后 Crew key state 未更新"
  [ "$("$CS" get zcrew-switch backend)" = beta-provider/gpt-5 ] \
    && _ok "crew switch 成功后保存对应 GPT model selector" \
    || _ng "成功切换后 Crew backend state 未更新"
  [ "$(cat "$T/switch-requested-model" 2>/dev/null)" = beta-provider/gpt-5 ] \
    && _ok "已向 ZCode TUI 发送原生 /model 命令" \
    || _ng "没有发送预期的 /model 命令"
else
  _ng "crew switch 的伪终端成功路径失败"
fi

# If TUI does not show the selected model, persisted key/model must remain as-is.
"$CS" set zcrew-switch key alpha >/dev/null
"$CS" set zcrew-switch backend alpha-provider/gpt-6 >/dev/null
printf '%s' 'alpha-provider/gpt-6' > "$T/switch-active-model"
printf '0' > "$T/fzf-count"
if run_switch_pty 1 env CREW_TEST_NO_SWITCH=1 >/dev/null 2>"$T/switch-fail.err"; then
  [ "$("$CS" get zcrew-switch key)" = alpha ] \
    && [ "$("$CS" get zcrew-switch backend)" = alpha-provider/gpt-6 ] \
    && _ok "TUI 未确认切换时 Crew key/model state 保持不变" \
    || _ng "失败切换不应改写 Crew state"
else
  _ng "crew switch 的失败确认路径返回码不符合预期" "$(cat "$T/switch-fail.err")"
fi

# Legacy sessions may only have the personal model catalog loaded at startup.
# Selecting a Crew key with a model absent from that catalog must fail closed:
# don't send /model and don't persist the selected key/model.
mkdir -p "$CREW_STATE/zcode/zcrew-legacy/home/.zcode/v2"
cp "$PERSONAL_PROVIDER_CONFIG" \
  "$CREW_STATE/zcode/zcrew-legacy/home/.zcode/v2/provider_config.json"
"$CS" set zcrew-legacy agent zcode >/dev/null
"$CS" set zcrew-legacy key alpha >/dev/null
"$CS" set zcrew-legacy backend alpha-provider/gpt-6 >/dev/null
"$CS" set zcrew-legacy tmuxname crew-zcrew-switch >/dev/null
printf '0' > "$T/fzf-count"
rm -f "$T/switch-requested-model"
if run_switch_pty 1 env CREW_TEST_SWITCH_NAME=zcrew-legacy \
    CREW_ZCODE_PERSONAL_PROVIDER_CONFIG="$PERSONAL_PROVIDER_CONFIG" \
    >"$T/switch-legacy.out" 2>&1; then
  if [ "$("$CS" get zcrew-legacy key)" = alpha ] \
    && [ "$("$CS" get zcrew-legacy backend)" = alpha-provider/gpt-6 ] \
    && [ ! -e "$T/switch-requested-model" ] \
    && grep -q '未发送切换命令、key/model 状态未改' "$T/switch-legacy.out"; then
    _ok "旧模型目录不含所选 key 时 fail-closed，状态不变且给出安全重启提示"
  else
    _ng "旧模型目录缺少 selector 时不得发命令或改 state" "$(cat "$T/switch-legacy.out")"
  fi
else
  _ng "旧模型目录缺失 selector 的拒绝路径返回码不符合预期" "$(cat "$T/switch-legacy.out")"
fi

[ "$("$CS" get zcrew-a agent)" = zcode ] && [ "$("$CS" get zcrew-b agent)" = zcode ] \
  && _ok "两个会话的 agent 身份均持久化为 zcode" || _ng "agent state 未保存"
if "$CS" set zcrew-c agent mistral >/dev/null 2>&1; then
  _ng "未知 agent 被接受"
else
  _ok "拒绝持久化未知 agent 类型"
fi

echo "--- Crew CLI routes --agent zcode to the ZCode launcher ---"
mkdir -p "$T/zcrew-cli"
mkdir -p "$T/mock bin"
ln -s "$MOCK" "$T/mock bin/zcode"
CLI_CAPTURE="$T/cli-capture"
CREW_ZCODE_BIN="$T/mock bin/zcode" ZCODE_CAPTURE_FILE="$CLI_CAPTURE" \
  "$ROOT/bin/crew" zcrew-cli --agent zcode --no-tmux --dir "$T/zcrew-cli" \
  >/dev/null 2>"$T/zcrew-cli.err"
cli_rc=$?
[ "$cli_rc" -eq 0 ] && [ "$("$CS" get zcrew-cli agent)" = zcode ] \
  && _ok "crew CLI 成功创建 ZCode 会话并保存 agent 类型" \
  || _ng "crew CLI 路由失败" "rc=$cli_rc $(cat "$T/zcrew-cli.err")"
CLI_HOME=$(awk -F= '/^HOME=/{print $2; exit}' "$CLI_CAPTURE")
case "$CLI_HOME" in "$CREW_STATE/zcode/zcrew-cli/home") _ok "CLI 启动使用该会话独立 HOME" ;; *) _ng "CLI HOME 路径不符" "$CLI_HOME" ;; esac
[ -s "$CLI_CAPTURE" ] && _ok "可执行文件路径含空格时仍正确启动" || _ng "含空格的二进制路径未执行"

echo "--- Node + ZCode .cjs CLI launch ---"
CLI_DIR="$T/mock cli"
NODE_MOCK="$T/mock node"
PROVIDER_CONFIG="$T/provider config.json"
NODE_CAPTURE="$T/node-capture"
mkdir -p "$CLI_DIR"
printf '# mock zcode cli\\n' > "$CLI_DIR/zcode.cjs"
mkdir -p "$CLI_DIR/node_modules/@zcode/tui/dist"
printf '{"name":"@zcode/tui","exports":"./dist/index.js"}\\n' > "$CLI_DIR/node_modules/@zcode/tui/package.json"
printf 'export {}\\n' > "$CLI_DIR/node_modules/@zcode/tui/dist/index.js"
printf '{}\\n' > "$PROVIDER_CONFIG"
cat > "$NODE_MOCK" <<'MOCK'
#!/usr/bin/env bash
if [ "${1:-}" = "-e" ]; then
  # Simulate sqlite support and Node's CLI-relative @zcode/tui resolution.
  case "${2:-}" in
    *'@zcode/tui'*) [ -f "$(dirname "$3")/node_modules/@zcode/tui/package.json" ]; exit $? ;;
  esac
  exit 0
fi
{
  printf 'HOME=%s\n' "$HOME"
  printf 'ZCODE_BUILTIN_PROVIDER_CONFIG_FILE=%s\n' "${ZCODE_BUILTIN_PROVIDER_CONFIG_FILE:-}"
  printf 'ZCODE_PERSONAL_PROVIDER_CONFIG_FILE=%s\n' "${ZCODE_PERSONAL_PROVIDER_CONFIG_FILE:-}"
  printf 'ARGC=%s\n' "$#"
  for arg in "$@"; do printf 'ARG=%s\n' "$arg"; done
} > "$ZCODE_NODE_CAPTURE_FILE"
MOCK
chmod +x "$NODE_MOCK"
mkdir -p "$T/zcrew-cli-cjs"
"$CS" set zcrew-cli-cjs agent zcode >/dev/null
CREW_ZCODE_CLI="$CLI_DIR/zcode.cjs" CREW_ZCODE_NODE="$NODE_MOCK" \
  CREW_ZCODE_PROVIDER_CONFIG="$PROVIDER_CONFIG" ZCODE_NODE_CAPTURE_FILE="$NODE_CAPTURE" \
  CREW_ZCODE_PERSONAL_PROVIDER_CONFIG="$PERSONAL_PROVIDER_CONFIG" \
  "$CL" spawn --name zcrew-cli-cjs --mode fg --dir "$T/zcrew-cli-cjs" \
  >/dev/null 2>"$T/zcrew-cli-cjs.err"
cli_cjs_rc=$?
[ "$cli_cjs_rc" -eq 0 ] && _ok "通过配置的 Node runtime 启动 .cjs CLI" \
  || _ng ".cjs CLI 启动失败" "rc=$cli_cjs_rc $(cat "$T/zcrew-cli-cjs.err")"
grep -Fqx "ARG=$CLI_DIR/zcode.cjs" "$NODE_CAPTURE" \
  && _ok "CLI 路径含空格时 argv 保持单个参数" || _ng "CLI 路径转义错误" "$(cat "$NODE_CAPTURE" 2>/dev/null)"
grep -Fqx "ZCODE_BUILTIN_PROVIDER_CONFIG_FILE=$PROVIDER_CONFIG" "$NODE_CAPTURE" \
  && _ok "向 ZCode 导出 bundled provider 配置路径" || _ng "provider config 未传递" "$(cat "$NODE_CAPTURE" 2>/dev/null)"
grep -Fqx "ZCODE_PERSONAL_PROVIDER_CONFIG_FILE=$CREW_STATE/zcode/zcrew-cli-cjs/home/.zcode/v2/provider_config.json" "$NODE_CAPTURE" \
  && _ok ".cjs CLI 同样使用按会话生成的 Provider 配置副本" || _ng ".cjs personal provider config 未传递"
NODE_HOME=$(awk -F= '/^HOME=/{print $2; exit}' "$NODE_CAPTURE")
case "$NODE_HOME" in "$CREW_STATE/zcode/zcrew-cli-cjs/home") _ok ".cjs CLI 仍使用独立会话 HOME" ;; *) _ng ".cjs HOME 隔离失败" "$NODE_HOME" ;; esac

echo "--- macOS ZCode.app without standalone TUI fails before launch ---"
APP_HOME="$T/app-home"
APP_ROOT="$APP_HOME/Applications/ZCode.app/Contents"
APP_CAPTURE="$T/app-capture"
ELECTRON_MOCK="$T/ZCode Electron mock"
APP_CLI="$APP_ROOT/Resources/glm/zcode.cjs"
APP_PROVIDER="$APP_ROOT/Resources/config/provider/zcode-builtin.json"
mkdir -p "$(dirname "$APP_CLI")" "$(dirname "$APP_PROVIDER")" "$APP_ROOT/MacOS" "$T/zcrew-app"
printf '# mock app cli\\n' > "$APP_CLI"
printf '{}\\n' > "$APP_PROVIDER"
cat > "$ELECTRON_MOCK" <<'MOCK'
#!/usr/bin/env bash
if [ "${1:-}" = "-e" ]; then
  [ "${ELECTRON_RUN_AS_NODE:-}" = "1" ] || exit 1
  case "${2:-}" in
    *'@zcode/tui'*) [ -f "$(dirname "$3")/node_modules/@zcode/tui/package.json" ]; exit $? ;;
  esac
  exit 0
fi
{
  printf 'ELECTRON_RUN_AS_NODE=%s\n' "${ELECTRON_RUN_AS_NODE:-}"
  printf 'ZCODE_BUILTIN_PROVIDER_CONFIG_FILE=%s\n' "${ZCODE_BUILTIN_PROVIDER_CONFIG_FILE:-}"
  printf 'ARGC=%s\n' "$#"
  for arg in "$@"; do printf 'ARG=%s\n' "$arg"; done
} > "$ZCODE_NODE_CAPTURE_FILE"
MOCK
chmod +x "$ELECTRON_MOCK"
ln -s "$ELECTRON_MOCK" "$APP_ROOT/MacOS/ZCode"
"$CS" set zcrew-app agent zcode >/dev/null
HOME="$APP_HOME" CREW_ZCODE_BIN="" CREW_ZCODE_CLI="$APP_CLI" CREW_ZCODE_NODE="" CREW_ZCODE_PROVIDER_CONFIG="" \
  ZCODE_NODE_CAPTURE_FILE="$APP_CAPTURE" "$CL" spawn --name zcrew-app --mode fg --dir "$T/zcrew-app" \
  >/dev/null 2>"$T/zcrew-app.err"
app_rc=$?
[ "$app_rc" -ne 0 ] && grep -q '缺少可加载的 @zcode/tui' "$T/zcrew-app.err" \
  && _ok "识别并配对 App runtime 后，因缺少 TUI 包而明确拒绝启动" \
  || _ng "缺少 TUI 的 App CLI 未被拒绝" "rc=$app_rc $(cat "$T/zcrew-app.err")"
[ ! -s "$APP_CAPTURE" ] && _ok "App 包装入口未被误当作交互 TUI 执行" \
  || _ng "不完整 App CLI 被执行" "$(cat "$APP_CAPTURE" 2>/dev/null)"

echo "--- Incompatible Node runtime fails before opening the session ---"
BAD_NODE="$T/node without sqlite"
cat > "$BAD_NODE" <<'MOCK'
#!/usr/bin/env bash
case "${1:-}" in
  -e) exit 1 ;;
  -p) echo v23.1.0 ;;
esac
exit 0
MOCK
chmod +x "$BAD_NODE"
OUT=$(CREW_ZCODE_CLI="$CLI_DIR/zcode.cjs" CREW_ZCODE_NODE="$BAD_NODE" \
  CREW_ZCODE_PROVIDER_CONFIG="$PROVIDER_CONFIG" \
  "$CL" spawn --name zcrew-cli-cjs --mode fg 2>&1)
rc=$?
[ "$rc" -ne 0 ] && printf '%s' "$OUT" | grep -q '不支持 node:sqlite' \
  && _ok "不兼容 Node 在启动前明确失败并提示 sqlite 能力" || _ng "runtime 能力校验失败" "rc=$rc $OUT"

HB_OUT=$(node -e "const r=require('$ROOT/bin/crew-heartbeat.js').paneIdle('not-a-pane','zcode'); process.stdout.write(JSON.stringify(r))" 2>/dev/null)
printf '%s' "$HB_OUT" | grep -q '"idle":false' \
  && _ok "heartbeat 对 ZCode 未知 idle 状态保持 fail-closed" || _ng "heartbeat idle 判据不安全" "$HB_OUT"

echo "--- Missing binary fails loudly ---"
"$CS" set zcrew-missing agent zcode >/dev/null
OUT=$(CREW_ZCODE_BIN="$T/no-such-zcode" "$CL" spawn --name zcrew-missing --mode fg 2>&1)
rc=$?
[ "$rc" -ne 0 ] && printf '%s' "$OUT" | grep -q 'CREW_ZCODE_BIN 指向的文件不存在或不可执行' \
  && _ok "无效的 CREW_ZCODE_BIN 明确报错且拒绝启动" || _ng "缺失二进制处理错误" "rc=$rc $OUT"

echo
echo "=== crew-zcode-agent.test.sh: $pass / $total pass, $fail fail ==="
[ "$fail" -eq 0 ]
