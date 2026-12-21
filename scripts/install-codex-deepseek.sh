#!/usr/bin/env bash
# install-codex-deepseek.sh — macOS 国内一步安装 Codex CLI + Codex 桌面端，并接入火山方舟 Ark / DeepSeek 官方
# 安全说明：本脚本不含任何 API Key；密钥由使用者通过 macOS 原生密文弹窗亲自输入，仅写入 ~/.codex/env.sh (chmod 600)。

set -u
set -o pipefail

PROVIDER=""
MODEL=""
EXPECTED_SHA256=""
UPDATE_CHECK="false"
WEB_SEARCH="false"
FULL_ACCESS="0"
SKIP_DESKTOP="0"
SKIP_EXEC_TEST="0"
SKIP_KEY="0"
NO_LAUNCH="0"
NO_DESKTOP_SHORTCUT="0"
ASSUME_YES="0"

MIRROR="https://registry.npmmirror.com"
NODE_MIRROR="https://npmmirror.com/mirrors/node"
DESKTOP_BASE="https://codexapp.agentsmirror.com/latest"
CODEX_HOME_DIR="${CODEX_HOME:-$HOME/.codex}"
CONFIG="$CODEX_HOME_DIR/config.toml"
ENV_FILE="$CODEX_HOME_DIR/env.sh"
LAUNCH_AGENT="$HOME/Library/LaunchAgents/com.codex.env.plist"

usage() {
  cat <<'EOF'
用法: bash install-codex-deepseek.sh [选项]

选项:
  --provider ark|deepseek     默认通道（不指定时弹出原生选择框）
  --model <模型名>            默认模型（ark 默认 deepseek-v4-1-flash-261214；
                              deepseek 可选 deepseek-flash / deepseek-v4-pro）
  --expected-sha256 <SHA256>  可选：指定独立来源的官方 DMG SHA256 进行强比对
  --skip-desktop              跳过 Codex 桌面端（Codex.app）下载与安装
  --no-launch                 安装完成后不自动打开 Codex 桌面端
  --no-desktop-shortcut       不在桌面创建「启动 Codex CLI」快捷启动工具
  --enable-update-check       开启启动检查更新（默认关闭）
  --enable-web-search         开启独立联网搜索 standalone_web_search（默认关闭）
  --full-access               授权 Codex 全电脑权限（danger-full-access / never，仅限本人设备）
  --skip-exec-test            跳过最后的 codex exec 验收
  --skip-key                  跳过 API Key 弹窗输入
  -y, --yes                   静默模式（缺失项取默认值，仍会在未加 --skip-key 时弹填 Key 框）
  -h, --help                  显示本帮助
EOF
}

log()  { printf '%s\n' "[codex-setup] $*"; }
warn() { printf '%s\n' "[codex-setup][警告] $*" >&2; }
die()  { printf '%s\n' "[codex-setup][错误] $*" >&2; exit 1; }
have() { command -v "$1" >/dev/null 2>&1; }
can_gui() { [ "$(uname -s)" = "Darwin" ] && have osascript && [ -z "${SSH_CONNECTION:-}" ]; }

get_remote_size() {
  curl -fsSIL --max-time 20 "$1" 2>/dev/null | tr -d '\r' | awk 'tolower($1)=="content-length:" {val=$2} END {print val+0}'
}

download_resumable() {
  local url="$1" out="$2" exp_bytes="${3:-0}" attempt=1 actual=0
  while [ "$attempt" -le 4 ]; do
    log "断点续传下载（第 ${attempt}/4 次）: $url"
    if curl -fL --retry 5 --retry-delay 3 -C - --connect-timeout 20 -o "$out" "$url"; then
      actual="$(wc -c < "$out" | tr -d ' ')"
      if [ "$exp_bytes" -le 0 ] || [ "$actual" -eq "$exp_bytes" ]; then
        return 0
      fi
      warn "文件字节数不完整（期望 ${exp_bytes}，实际 ${actual}），准备续传重试..."
    else
      warn "下载中断，准备续传重试..."
    fi
    attempt=$((attempt + 1))
    sleep 3
  done
  return 1
}

while [ $# -gt 0 ]; do
  case "$1" in
    --provider) [ $# -ge 2 ] || die "--provider 需要参数"; PROVIDER="$2"; shift 2 ;;
    --provider=*) PROVIDER="${1#*=}"; shift ;;
    --model) [ $# -ge 2 ] || die "--model 需要参数"; MODEL="$2"; shift 2 ;;
    --model=*) MODEL="${1#*=}"; shift ;;
    --expected-sha256) [ $# -ge 2 ] || die "--expected-sha256 需要参数"; EXPECTED_SHA256="$2"; shift 2 ;;
    --expected-sha256=*) EXPECTED_SHA256="${1#*=}"; shift ;;
    --skip-desktop) SKIP_DESKTOP="1"; shift ;;
    --no-launch) NO_LAUNCH="1"; shift ;;
    --no-desktop-shortcut) NO_DESKTOP_SHORTCUT="1"; shift ;;
    --enable-update-check) UPDATE_CHECK="true"; shift ;;
    --enable-web-search) WEB_SEARCH="true"; shift ;;
    --full-access) FULL_ACCESS="1"; shift ;;
    --skip-exec-test) SKIP_EXEC_TEST="1"; shift ;;
    --skip-key) SKIP_KEY="1"; shift ;;
    -y|--yes) ASSUME_YES="1"; shift ;;
    -h|--help) usage; exit 0 ;;
    *) usage; die "未知参数: $1" ;;
  esac
done

# ---------- 1. 检测系统与架构 + 选择通道 ----------
log "步骤 1/8：检测系统与芯片架构"
OS_NAME="$(uname -s)"
ARCH="$(uname -m)"
log "系统: $OS_NAME，架构: $ARCH，Shell: ${SHELL:-unknown}"

if [ -z "$PROVIDER" ]; then
  if [ "$ASSUME_YES" = "0" ] && can_gui; then
    picked="$(osascript -e 'choose from list {"火山方舟 Ark（推荐，填 ARK_API_KEY）", "DeepSeek 官方（填 DEEPSEEK_API_KEY）"} with title "Codex 国内一步配置" with prompt "请选择默认模型通道（后续可随时切换）：" default items {"火山方舟 Ark（推荐，填 ARK_API_KEY）"}' 2>/dev/null || true)"
    case "$picked" in
      *DeepSeek*) PROVIDER="deepseek" ;;
      *Ark*|*火山*) PROVIDER="ark" ;;
      *) PROVIDER="ark" ;;
    esac
  elif [ "$ASSUME_YES" = "0" ] && [ -t 0 ]; then
    printf '%s' "请选择默认通道 [1] 火山方舟 Ark（默认） [2] DeepSeek 官方: "
    read -r choice || choice=""
    case "$choice" in
      2|deepseek|DeepSeek) PROVIDER="deepseek" ;;
      *) PROVIDER="ark" ;;
    esac
  else
    PROVIDER="ark"
  fi
fi

case "$PROVIDER" in
  ark)
    ENV_VAR="ARK_API_KEY"
    PROVIDER_CN="火山方舟 Ark"
    [ -n "$MODEL" ] || MODEL="deepseek-v4-1-flash-261214"
    ;;
  deepseek)
    ENV_VAR="DEEPSEEK_API_KEY"
    PROVIDER_CN="DeepSeek 官方"
    [ -n "$MODEL" ] || MODEL="deepseek-flash"
    ;;
  *) die "--provider 只能是 ark 或 deepseek，收到: $PROVIDER" ;;
esac
case "$MODEL" in
  *[!A-Za-z0-9._-]*|"") die "模型名含非法字符: $MODEL" ;;
esac
log "默认通道: $PROVIDER_CN ($PROVIDER)，默认模型: $MODEL，密钥变量: $ENV_VAR"

# ---------- 2. 检测并补装 Node.js / npm ----------
log "步骤 2/8：检测 Node.js / npm"
refresh_path() {
  if [ -x /opt/homebrew/bin/brew ]; then eval "$(/opt/homebrew/bin/brew shellenv)"; fi
  if [ -x /usr/local/bin/brew ]; then eval "$(/usr/local/bin/brew shellenv)"; fi
  case ":$PATH:" in *":/usr/local/bin:"*) ;; *) PATH="/usr/local/bin:$PATH" ;; esac
  case ":$PATH:" in *":$HOME/.npm-global/bin:"*) ;; *) PATH="$HOME/.npm-global/bin:$PATH" ;; esac
  export PATH
  hash -r 2>/dev/null || true
}
refresh_path

install_node_pkg() {
  local ver file url tmp exp_len
  ver="$(curl -fsSL "$NODE_MIRROR/index.json" 2>/dev/null | tr '{' '\n' | grep '"lts":"' | head -n1 | sed 's/.*"version":"\([^"]*\)".*/\1/')"
  [ -n "$ver" ] || { warn "无法从 $NODE_MIRROR 获取 LTS 版本号"; return 1; }
  file="node-${ver}.pkg"
  url="$NODE_MIRROR/${ver}/${file}"
  tmp="$(mktemp -d)"
  exp_len="$(get_remote_size "$url")"
  download_resumable "$url" "$tmp/$file" "$exp_len" || { rm -rf "$tmp"; return 1; }
  log "安装 $file（系统将请求管理员权限）"
  if have sudo && [ -t 0 ]; then
    sudo installer -pkg "$tmp/$file" -target / || { rm -rf "$tmp"; return 1; }
  else
    osascript -e "do shell script \"installer -pkg '$tmp/$file' -target /\" with administrator privileges" || { rm -rf "$tmp"; return 1; }
  fi
  rm -rf "$tmp"
  refresh_path
}

if have node && have npm; then
  log "已就绪 Node.js $(node -v)，npm $(npm -v)"
else
  log "未检测到 Node.js / npm，开始自动补装 LTS"
  if have brew; then
    brew install node || true
    refresh_path
  fi
  if ! { have node && have npm; }; then
    install_node_pkg || true
  fi
  { have node && have npm; } || die "Node.js 安装未完成，请手动从 https://npmmirror.com/mirrors/node/ 安装后重跑"
  log "Node.js $(node -v)，npm $(npm -v) 已就绪"
fi

# ---------- 3. 通过国内镜像安装 Codex CLI ----------
log "步骤 3/8：安装 @openai/codex（镜像 $MIRROR）"
if have codex; then
  log "已安装 codex: $(codex --version 2>/dev/null || echo ok)"
else
  if ! npm install -g @openai/codex --registry="$MIRROR"; then
    warn "全局安装无写权限，改用用户目录 ~/.npm-global"
    mkdir -p "$HOME/.npm-global"
    npm config set prefix "$HOME/.npm-global" || true
    export PATH="$HOME/.npm-global/bin:$PATH"
    npm install -g @openai/codex --registry="$MIRROR" || die "codex CLI 安装失败"
    for rc in "$HOME/.zshrc" "$HOME/.bash_profile"; do
      touch "$rc"
      grep -qs 'npm-global/bin' "$rc" || printf '\nexport PATH="$HOME/.npm-global/bin:$PATH"\n' >> "$rc"
    done
  fi
fi
refresh_path
NPM_PREFIX_BIN="$(npm prefix -g 2>/dev/null)/bin"
[ -d "$NPM_PREFIX_BIN" ] && export PATH="$NPM_PREFIX_BIN:$PATH"
hash -r 2>/dev/null || true
have codex || die "未找到 codex 命令，请重开终端检查 PATH"
log "Codex CLI 版本: $(codex --version 2>/dev/null)"

# ---------- 4. 从国内镜像下载、强校验并安装 Codex 桌面端 ----------
log "步骤 4/8：检测并安装 Codex 桌面端（/Applications/Codex.app）"
if [ "$SKIP_DESKTOP" = "1" ]; then
  log "按参数跳过 Codex 桌面端安装"
elif [ -d "/Applications/Codex.app" ]; then
  log "已检测到 /Applications/Codex.app，跳过下载"
elif [ "$OS_NAME" = "Darwin" ]; then
  DMG_SLUG="mac-arm64"
  [ "$ARCH" = "x86_64" ] && DMG_SLUG="mac-intel"
  DMG_URL="$DESKTOP_BASE/$DMG_SLUG"
  TMP_DIR="$(mktemp -d)"
  DMG_FILE="$TMP_DIR/Codex-${DMG_SLUG}.dmg"
  EXP_BYTES="$(get_remote_size "$DMG_URL")"
  if download_resumable "$DMG_URL" "$DMG_FILE" "$EXP_BYTES"; then
    ACTUAL_SHA="$(shasum -a 256 "$DMG_FILE" | awk '{print $1}' | tr '[:upper:]' '[:lower:]')"
    VERIFIED="0"
    if [ -n "$EXPECTED_SHA256" ]; then
      EXP_LOWER="$(printf '%s' "$EXPECTED_SHA256" | tr '[:upper:]' '[:lower:]')"
      if [ "$ACTUAL_SHA" = "$EXP_LOWER" ]; then
        log "Codex 桌面端 SHA256 已通过用户独立哈希校验: ${ACTUAL_SHA:0:16}..."
        VERIFIED="1"
      else
        warn "SHA256 与用户指定独立哈希不匹配（期望: $EXP_LOWER，实际: $ACTUAL_SHA），已硬中止安装"
      fi
    else
      CHECKSUMS="$(curl -fsSL --max-time 20 "$DESKTOP_BASE/checksums" 2>/dev/null || true)"
      if [ -z "$CHECKSUMS" ] || ! printf '%s\n' "$CHECKSUMS" | grep -Eq '[a-fA-F0-9]{64}'; then
        warn "无法获取校验清单，出于安全考虑已中止桌面端安装（当前文件 SHA256: $ACTUAL_SHA）"
      elif ! printf '%s\n' "$CHECKSUMS" | grep -iq "$ACTUAL_SHA"; then
        warn "SHA256 校验失败（实际: $ACTUAL_SHA），文件可能被截断或镜像未同步完成，已硬中止安装并清理临时文件"
      else
        log "Codex 桌面端大小与 SHA256 校验通过: ${ACTUAL_SHA:0:16}..."
        VERIFIED="1"
      fi
    fi

    if [ "$VERIFIED" = "1" ]; then
      MNT_DIR="$TMP_DIR/mnt"
      mkdir -p "$MNT_DIR"
      if hdiutil attach "$DMG_FILE" -nobrowse -quiet -mountpoint "$MNT_DIR"; then
        APP_SRC="$(find "$MNT_DIR" -maxdepth 2 -name "*.app" | head -n1)"
        if [ -n "$APP_SRC" ]; then
          rm -rf "/Applications/Codex.app" 2>/dev/null || true
          if cp -R "$APP_SRC" "/Applications/Codex.app" 2>/dev/null; then
            log "Codex 桌面端已安装到 /Applications/Codex.app"
          else
            osascript -e "do shell script \"rm -rf '/Applications/Codex.app' && cp -R '$APP_SRC' '/Applications/Codex.app'\" with administrator privileges" && log "Codex 桌面端已安装到 /Applications/Codex.app"
          fi
        else
          warn "挂载的 DMG 中未找到 .app 应用包"
        fi
        hdiutil detach "$MNT_DIR" -quiet || true
      else
        warn "挂载 DMG 失败，可手动打开 $DMG_URL 下载安装"
      fi
    fi
  else
    warn "国内镜像下载未完成，可手动打开 $DMG_URL 下载并核对 SHA256 后安装"
  fi
  rm -rf "$TMP_DIR"
fi

# ---------- 5. 备份并写入双通道无密钥 config.toml ----------
log "步骤 5/8：备份并写入 $CONFIG"
mkdir -p "$CODEX_HOME_DIR"
if [ -f "$CONFIG" ]; then
  BAK="$CONFIG.bak-$(date +%Y%m%d-%H%M%S)"
  cp -p "$CONFIG" "$BAK" || die "备份原 config.toml 失败"
  log "已备份原配置: $BAK"
fi

FULLACCESS_LINES=""
if [ "$FULL_ACCESS" = "1" ]; then
  FULLACCESS_LINES=$'sandbox_mode = "danger-full-access"\napproval_policy = "never"\n'
fi

TMP_CFG="$(mktemp "$CODEX_HOME_DIR/.config.toml.XXXXXX")"
cat > "$TMP_CFG" <<EOF
check_for_update_on_startup = $UPDATE_CHECK
model = "$MODEL"
model_provider = "$PROVIDER"
forced_login_method = "api"
model_reasoning_effort = "high"
show_raw_agent_reasoning = true
suppress_unstable_features_warning = true
${FULLACCESS_LINES}
[features]
standalone_web_search = $WEB_SEARCH

[model_providers.deepseek]
name = "deepseek"
base_url = "https://api.deepseek.com/"
wire_api = "responses"
env_key = "DEEPSEEK_API_KEY"
supports_standalone_web_search = true

[model_providers.ark]
name = "Volcengine Ark"
base_url = "https://ark.cn-beijing.volces.com/api/v3"
wire_api = "responses"
env_key = "ARK_API_KEY"

[desktop]
enabled-reasoning-efforts = ["low", "medium", "high", "xhigh", "ultra", "max"]
EOF
chmod 600 "$TMP_CFG"
mv "$TMP_CFG" "$CONFIG"
log "已写入无密钥双通道 config.toml"

if [ "$FULL_ACCESS" = "1" ] && [ "$OS_NAME" = "Darwin" ]; then
  open "x-apple.systempreferences:com.apple.preference.security?Privacy_AllFiles" 2>/dev/null || true
  log "已打开「完全磁盘访问权限」设置页，请在列表中勾选 Codex.app 与终端后重启生效"
fi

# ---------- 6. 弹出系统原生密文框填写 API Key + 配置桌面端永久环境变量 ----------
log "步骤 6/8：配置 $ENV_VAR（含桌面端重启不失效环境变量）"
SOURCE_LINE='[ -f "$HOME/.codex/env.sh" ] && . "$HOME/.codex/env.sh"'

add_source_line() {
  local rc="$1"
  touch "$rc"
  grep -qsF '.codex/env.sh' "$rc" || printf '\n# Codex 私有环境变量（chmod 600）\n%s\n' "$SOURCE_LINE" >> "$rc"
}

install_launch_agent() {
  mkdir -p "$HOME/Library/LaunchAgents"
  cat > "$LAUNCH_AGENT" <<'PLIST'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
  <key>Label</key>
  <string>com.codex.env</string>
  <key>ProgramArguments</key>
  <array>
    <string>/bin/sh</string>
    <string>-c</string>
    <string>[ -f "$HOME/.codex/env.sh" ] &amp;&amp; . "$HOME/.codex/env.sh"; [ -n "$ARK_API_KEY" ] &amp;&amp; /bin/launchctl setenv ARK_API_KEY "$ARK_API_KEY"; [ -n "$DEEPSEEK_API_KEY" ] &amp;&amp; /bin/launchctl setenv DEEPSEEK_API_KEY "$DEEPSEEK_API_KEY"</string>
  </array>
  <key>RunAtLoad</key>
  <true/>
</dict>
</plist>
PLIST
  chmod 600 "$LAUNCH_AGENT"
  launchctl unload "$LAUNCH_AGENT" >/dev/null 2>&1 || true
  launchctl load "$LAUNCH_AGENT" >/dev/null 2>&1 || true
}

save_key() {
  local key="$1" tmp
  mkdir -p "$CODEX_HOME_DIR"
  touch "$ENV_FILE"
  chmod 600 "$ENV_FILE"
  tmp="$(mktemp "$CODEX_HOME_DIR/.env.sh.XXXXXX")"
  chmod 600 "$tmp"
  grep -v "^export ${ENV_VAR}=" "$ENV_FILE" > "$tmp" 2>/dev/null || true
  printf "export %s='%s'\n" "$ENV_VAR" "$key" >> "$tmp"
  mv "$tmp" "$ENV_FILE"
  chmod 600 "$ENV_FILE"
  add_source_line "$HOME/.zshrc"
  [ -f "$HOME/.bash_profile" ] && add_source_line "$HOME/.bash_profile"
  if [ "$OS_NAME" = "Darwin" ]; then
    launchctl setenv "$ENV_VAR" "$key" 2>/dev/null || true
    install_launch_agent
  fi
}

if [ "$SKIP_KEY" = "1" ]; then
  log "按参数跳过 API Key 输入"
else
  KEY=""
  if can_gui; then
    KEY="$(osascript -e "text returned of (display dialog \"请粘贴你的 ${PROVIDER_CN} API Key（${ENV_VAR}）：\n\n• 密文隐藏输入，全程不经过聊天记录\n• 保存后 CLI 与 Codex 桌面端同时永久生效\" default answer \"\" with hidden answer with title \"Codex API Key 配置\" buttons {\"跳过\", \"保存并继续\"} default button \"保存并继续\")" 2>/dev/null || true)"
  elif [ -r /dev/tty ] && ( : < /dev/tty ) 2>/dev/null; then
    printf '%s' "请输入 $ENV_VAR（隐藏输入，直接回车跳过）: " > /dev/tty
    read -r -s KEY < /dev/tty || KEY=""
    printf '\n' > /dev/tty
  else
    warn "当前无图形界面也无交互终端，请稍后手动重跑本脚本填写 $ENV_VAR"
  fi

  case "$KEY" in
    *"'"*) warn "密钥含单引号，未保存，请手动写入 $ENV_FILE"; KEY="" ;;
  esac
  if [ -n "$KEY" ]; then
    save_key "$KEY"
    export "$ENV_VAR=$KEY"
    log "$ENV_VAR 已安全保存至 $ENV_FILE（权限 600），并已同步注入 Codex 桌面端与开机自启配置"
  else
    log "本次未输入新密钥，将沿用已有配置（如有）"
  fi
  KEY=""
  unset KEY
fi

[ -f "$ENV_FILE" ] && . "$ENV_FILE"

# ---------- 7. 严格配置校验与防卡死连通验收 ----------
log "步骤 7/8：执行 codex --strict-config doctor 与连通验收"
codex --strict-config doctor || warn "doctor 存在警告项（如未填 Key 请重跑脚本填写）"

if [ "$SKIP_EXEC_TEST" = "0" ]; then
  TEST_DIR="$(mktemp -d)"
  (
    codex exec --strict-config --skip-git-repo-check --ephemeral -s read-only -c approval_policy=never -C "$TEST_DIR" "请只回复两个字：成功" < /dev/null
  ) &
  EXEC_PID=$!
  (
    sleep 120
    kill -TERM "$EXEC_PID" 2>/dev/null || true
  ) &
  WATCH_PID=$!
  if wait "$EXEC_PID" 2>/dev/null; then
    kill "$WATCH_PID" 2>/dev/null || true
    log "codex exec 连通验收通过！"
  else
    kill "$WATCH_PID" 2>/dev/null || true
    warn "codex exec 验收未通过或超过 120 秒超时，请确认 $ENV_VAR 有效且网络通畅"
  fi
  rm -rf "$TEST_DIR"
fi

# ---------- 8. 创建桌面 Codex CLI 启动工具并启动 Codex 桌面端 ----------
log "步骤 8/8：创建桌面 CLI 启动工具并收尾"
if [ "$NO_DESKTOP_SHORTCUT" = "0" ] && [ -d "$HOME/Desktop" ]; then
  LAUNCHER_FILE="$HOME/Desktop/启动 Codex CLI.command"
  cat > "$LAUNCHER_FILE" <<'CMD'
#!/usr/bin/env bash
if [ -x /opt/homebrew/bin/brew ]; then eval "$(/opt/homebrew/bin/brew shellenv)"; fi
if [ -x /usr/local/bin/brew ]; then eval "$(/usr/local/bin/brew shellenv)"; fi
export PATH="$HOME/.npm-global/bin:/usr/local/bin:$PATH"
[ -f "$HOME/.codex/env.sh" ] && . "$HOME/.codex/env.sh"
cd "$HOME" || true
printf '\n========================================\n  Codex CLI 已就绪（按 Ctrl+C 可退出）\n========================================\n\n'
exec codex
CMD
  chmod +x "$LAUNCHER_FILE"
  log "已在桌面创建 Codex CLI 启动工具: $LAUNCHER_FILE"
fi
if [ "$NO_LAUNCH" = "0" ] && [ -d "/Applications/Codex.app" ] && can_gui; then
  osascript -e 'tell application "Codex" to quit' >/dev/null 2>&1 || true
  sleep 1
  open -a "/Applications/Codex.app" 2>/dev/null || true
  sleep 2
  if pgrep -fi "Codex" >/dev/null 2>&1; then
    log "已启动 Codex 桌面端（已加载最新 API Key，免海外登录）"
  else
    warn "Codex 桌面端已安装到 /Applications/Codex.app，请手动从「应用程序」中打开"
  fi
fi

log "全部完成！默认通道: $PROVIDER_CN ($MODEL)，配置文件: $CONFIG"
