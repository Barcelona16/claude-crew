#!/usr/bin/env bash
# Shared ZCode CLI/runtime discovery for crew-launcher and `crew doctor`.
#
# Supported installs:
#   - Standalone ZCode CLI on PATH
#   - DSH/Linux: /opt/zcode/{zcode,zcode.cjs} plus its Node 22 runtime
#   - explicit CREW_ZCODE_BIN (legacy/direct executable) or CREW_ZCODE_CLI
#     + CREW_ZCODE_NODE
#
# Results are returned in ZCODE_LAUNCH_KIND, ZCODE_BIN, ZCODE_CLI,
# ZCODE_NODE, ZCODE_NODE_KIND, ZCODE_PROVIDER_CONFIG, and
# ZCODE_PERSONAL_PROVIDER_CONFIG.

_zcode_is_executable() {
  local path="$1"
  [ -n "$path" ] && [ -x "$path" ] && [ ! -d "$path" ]
}

_zcode_resolve_executable() {
  local candidate="$1"
  if [ -z "$candidate" ]; then
    return 1
  elif [[ "$candidate" == */* ]]; then
    _zcode_is_executable "$candidate" && printf '%s\n' "$candidate"
  else
    command -v "$candidate" 2>/dev/null
  fi
}

_zcode_find_provider_config() {
  local cli="$1" candidate cli_dir
  cli_dir=$(dirname "$cli")
  for candidate in \
    "${CREW_ZCODE_PROVIDER_CONFIG:-}" \
    "$cli_dir/../config/provider/zcode-builtin.json" \
    "$cli_dir/config/provider/zcode-builtin.json" \
    "$cli_dir/zcode-builtin.json"; do
    [ -n "$candidate" ] && [ -f "$candidate" ] && {
      (cd "$(dirname "$candidate")" 2>/dev/null && printf '%s/%s\n' "$PWD" "$(basename "$candidate")")
      return 0
    }
  done
  return 1
}

_zcode_find_personal_provider_config() {
  local candidate="${CREW_ZCODE_PERSONAL_PROVIDER_CONFIG:-${ZCODE_PERSONAL_PROVIDER_CONFIG_FILE:-}}"
  if [ -z "$candidate" ]; then
    candidate="${HOME:-}/.zcode/v2/provider_config.json"
  fi
  [ -n "$candidate" ] && [ -f "$candidate" ] || return 1
  (cd "$(dirname "$candidate")" 2>/dev/null && printf '%s/%s\n' "$PWD" "$(basename "$candidate")")
}

_zcode_node_has_sqlite() {
  local node="$1" kind="$2"
  if [ "$kind" = electron ]; then
    ELECTRON_RUN_AS_NODE=1 "$node" -e 'require("node:sqlite")' >/dev/null 2>&1
  else
    "$node" -e 'require("node:sqlite")' >/dev/null 2>&1
  fi
}

_zcode_node_can_load_tui() {
  local node="$1" kind="$2" cli="$3"
  local probe='const { createRequire } = require("node:module"); createRequire(process.argv[1]).resolve("@zcode/tui")'
  if [ "$kind" = electron ]; then
    ELECTRON_RUN_AS_NODE=1 "$node" -e "$probe" "$cli" >/dev/null 2>&1
  else
    "$node" -e "$probe" "$cli" >/dev/null 2>&1
  fi
}

resolve_zcode_runtime() {
  ZCODE_LAUNCH_KIND=""
  ZCODE_BIN=""
  ZCODE_CLI=""
  ZCODE_NODE=""
  ZCODE_NODE_KIND=""
  ZCODE_PROVIDER_CONFIG=""
  ZCODE_PERSONAL_PROVIDER_CONFIG=""
  ZCODE_RESOLVE_ERROR=""

  local candidate app_root
  local explicit_bin="${CREW_ZCODE_BIN:-}"
  local explicit_cli="${CREW_ZCODE_CLI:-}"
  local explicit_personal="${CREW_ZCODE_PERSONAL_PROVIDER_CONFIG:-${ZCODE_PERSONAL_PROVIDER_CONFIG_FILE:-}}"

  ZCODE_PERSONAL_PROVIDER_CONFIG=$(_zcode_find_personal_provider_config || true)
  if [ -n "$explicit_personal" ] && [ -z "$ZCODE_PERSONAL_PROVIDER_CONFIG" ]; then
    ZCODE_RESOLVE_ERROR="ZCode personal provider 配置文件不存在: $explicit_personal"
    return 1
  fi

  # The old variable remains supported; a .cjs path is treated as a CLI entry
  # point rather than an executable binary.
  if [ -n "$explicit_cli" ]; then
    case "$explicit_cli" in
      */*) [ -f "$explicit_cli" ] && ZCODE_CLI="$explicit_cli" ;;
      *) ZCODE_CLI=$(_zcode_resolve_executable "$explicit_cli" || true) ;;
    esac
  elif [ -n "$explicit_bin" ]; then
    case "$explicit_bin" in
      *.cjs) [ -f "$explicit_bin" ] && ZCODE_CLI="$explicit_bin" ;;
      *)
        ZCODE_BIN=$(_zcode_resolve_executable "$explicit_bin" || true)
        if [ -n "$ZCODE_BIN" ]; then
          ZCODE_LAUNCH_KIND=binary
          return 0
        fi
        ZCODE_RESOLVE_ERROR="CREW_ZCODE_BIN 指向的文件不存在或不可执行: $explicit_bin"
        return 1
        ;;
    esac
  else
    candidate=$(command -v zcode 2>/dev/null || true)
    if [ -n "$candidate" ] && _zcode_is_executable "$candidate"; then
      ZCODE_BIN="$candidate"
      ZCODE_LAUNCH_KIND=binary
      return 0
    fi

    if [ -z "$ZCODE_CLI" ] && _zcode_is_executable /opt/zcode/zcode; then
      ZCODE_BIN=/opt/zcode/zcode
      ZCODE_LAUNCH_KIND=binary
      return 0
    fi
    if [ -z "$ZCODE_CLI" ] && [ -f /opt/zcode/zcode.cjs ]; then
      ZCODE_CLI=/opt/zcode/zcode.cjs
    fi
  fi

  # Explicitly pointing at the app's cjs entry may pair it with the matching
  # Electron runtime, but it is accepted only if the standalone TUI package is
  # actually resolvable next to the CLI.
  if [ -n "$ZCODE_CLI" ] && [ -z "$ZCODE_NODE" ]; then
    case "$ZCODE_CLI" in
      */ZCode.app/Contents/Resources/glm/zcode.cjs)
        app_root="${ZCODE_CLI%/Resources/glm/zcode.cjs}"
        if _zcode_is_executable "$app_root/MacOS/ZCode"; then
          ZCODE_NODE="$app_root/MacOS/ZCode"
          ZCODE_NODE_KIND=electron
        fi
        ;;
    esac
  fi

  if [ -z "$ZCODE_CLI" ] || [ ! -f "$ZCODE_CLI" ]; then
    ZCODE_RESOLVE_ERROR="未找到可用的 ZCode CLI。支持 PATH 中的 zcode、/opt/zcode/zcode，或设置 CREW_ZCODE_BIN / CREW_ZCODE_CLI。ZCode.app 桌面入口不一定包含 Crew 所需的独立终端 TUI。"
    return 1
  fi

  if [ -z "$ZCODE_NODE" ]; then
    if [ -n "${CREW_ZCODE_NODE:-}" ]; then
      ZCODE_NODE=$(_zcode_resolve_executable "$CREW_ZCODE_NODE" || true)
    elif _zcode_is_executable /opt/zcode/node22; then
      ZCODE_NODE=/opt/zcode/node22
    elif _zcode_is_executable /opt/zcode/node22/bin/node; then
      ZCODE_NODE=/opt/zcode/node22/bin/node
    else
      ZCODE_NODE=$(command -v node 2>/dev/null || true)
    fi
    [ -n "$ZCODE_NODE" ] && [ -z "$ZCODE_NODE_KIND" ] && ZCODE_NODE_KIND=node
  fi

  if [ -z "$ZCODE_NODE" ] || [ ! -x "$ZCODE_NODE" ]; then
    ZCODE_RESOLVE_ERROR="ZCode CLI 需要 Node.js（支持 node:sqlite）；未找到可执行 runtime。设置 CREW_ZCODE_NODE 指向 Node 22+。"
    return 1
  fi
  if ! _zcode_node_has_sqlite "$ZCODE_NODE" "$ZCODE_NODE_KIND"; then
    local node_version="unknown"
    if [ "$ZCODE_NODE_KIND" = electron ]; then
      node_version=$(ELECTRON_RUN_AS_NODE=1 "$ZCODE_NODE" -p 'process.version' 2>/dev/null || echo unknown)
    else
      node_version=$("$ZCODE_NODE" -p 'process.version' 2>/dev/null || echo unknown)
    fi
    ZCODE_RESOLVE_ERROR="ZCode CLI runtime 不支持 node:sqlite（当前 ${node_version}，runtime=${ZCODE_NODE}）。请设置 CREW_ZCODE_NODE 为兼容的 Node 22+，或修复 ZCode.app runtime。"
    return 1
  fi

  if ! _zcode_node_can_load_tui "$ZCODE_NODE" "$ZCODE_NODE_KIND" "$ZCODE_CLI"; then
    ZCODE_RESOLVE_ERROR="ZCode CLI 缺少可加载的 @zcode/tui 交互终端包（CLI=${ZCODE_CLI}）。ZCode.app 桌面包中的 glm/zcode.cjs 可能只是包装入口，不能直接作为 Crew TUI；请安装包含 node_modules/@zcode/tui 的独立 CLI，并用 CREW_ZCODE_CLI 指向其 .cjs、CREW_ZCODE_NODE 指向兼容 runtime。"
    return 1
  fi

  ZCODE_PROVIDER_CONFIG=$(_zcode_find_provider_config "$ZCODE_CLI" || true)
  if [ -n "${CREW_ZCODE_PROVIDER_CONFIG:-}" ] && [ ! -f "$CREW_ZCODE_PROVIDER_CONFIG" ]; then
    ZCODE_RESOLVE_ERROR="CREW_ZCODE_PROVIDER_CONFIG 文件不存在: $CREW_ZCODE_PROVIDER_CONFIG"
    return 1
  fi
  if [ -z "$ZCODE_PROVIDER_CONFIG" ]; then
    ZCODE_RESOLVE_ERROR="未找到 zcode-builtin.json（ZCode 启动必需）。请设置 CREW_ZCODE_PROVIDER_CONFIG 指向该文件。"
    return 1
  fi

  ZCODE_LAUNCH_KIND=node-cli
  return 0
}
