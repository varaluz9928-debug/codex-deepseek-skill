#!/usr/bin/env bash
# install-codex-deepseek.sh — macOS 国内一步安装 Codex CLI（不装桌面端），支持多 Key 管理切换与桌面一键启动
# 支持单 Key 直传、多 Key Base64 配置包（由 index.html 生成）、仅换 Key 重生桌面启动器、以及本机弹窗填 Key

set -u
set -o pipefail

PROVIDER=""
MODEL=""
BASE_URL=""
WIRE_API="responses"
ENV_VAR=""
API_KEY_ARG=""
PROFILE_ID=""
PROFILE_NAME=""
PROFILES_B64=""
SWITCH_PROFILE=""
UPDATE_CHECK="false"
WEB_SEARCH="false"
FULL_ACCESS=""
ONLY_CONFIG="0"
PER_PROFILE_LAUNCHERS="0"
SKIP_EXEC_TEST="0"
SKIP_KEY="0"
NO_DESKTOP_SHORTCUT="0"
ASSUME_YES="0"

MIRROR="https://registry.npmmirror.com"
NODE_MIRROR="https://npmmirror.com/mirrors/node"
CODEX_HOME_DIR="${CODEX_HOME:-$HOME/.codex}"
CONFIG="$CODEX_HOME_DIR/config.toml"
ENV_FILE="$CODEX_HOME_DIR/env.sh"
PROFILES_FILE="$CODEX_HOME_DIR/profiles.json"

usage() {
  cat <<'EOF'
用法: bash install-codex-deepseek.sh [选项]

核心选项:
  --provider <id>             默认通道（lesong / ark / deepseek / custom，不指定时默认 ark）
  --model <模型名>            默认模型
  --base-url <URL>            自定义接口 Base URL（选填，内置通道有默认值）
  --wire-api <responses|chat> 协议类型（默认 responses）
  --env-key <变量名>          自定义环境变量名（默认按通道自动分配）
  --api-key <密钥>            直接传入 API Key（用于 HTML 生成器一步安装或替换 Key）
  --profile-id <ID>           配置槽位 ID（默认同 provider）
  --profile-name <名称>       配置槽位显示名称
  --profiles-b64 <Base64>     多 Key JSON 配置包的 Base64（由 index.html 生成）
  --switch-profile <ID>       直接切换到已保存的某个 Key 槽位并重写配置与桌面启动器
  --only-config               仅更新 Key / 切换通道并重新生成桌面启动器（跳过 Node/Codex 安装）
  --per-profile-launchers     为每个已保存的 Key 在桌面生成独立的一键启动图标
  --no-desktop-shortcut       不在桌面创建「启动 Codex CLI.command」
  --enable-update-check       开启启动检查更新（默认关闭）
  --enable-web-search         开启独立联网搜索 standalone_web_search（默认关闭）
  --full-access               授权 Codex 完整文件访问和联网权限（命令免审批）
  --restricted-access         恢复 Codex 默认沙箱权限
  --skip-exec-test            跳过最后的 codex exec 验收
  --skip-key                  跳过 API Key 弹窗输入
  -y, --yes                   静默模式
  -h, --help                  显示本帮助
EOF
}

log()  { printf '%s\n' "[codex-setup] $*"; }
warn() { printf '%s\n' "[codex-setup][警告] $*" >&2; }
die()  { printf '%s\n' "[codex-setup][错误] $*" >&2; exit 1; }
have() { command -v "$1" >/dev/null 2>&1; }
can_gui() { [ "$(uname -s)" = "Darwin" ] && have osascript && [ -z "${SSH_CONNECTION:-}" ]; }

prompt_secret_key() {
  local label="$1" env_name="$2" entered=""
  if can_gui; then
    entered="$(osascript - "$label" "$env_name" <<'APPLESCRIPT' 2>/dev/null || true
on run argv
  set lbl to item 1 of argv
  set envName to item 2 of argv
  set promptText to "请粘贴你的 " & lbl & " API Key（" & envName & "）：" & linefeed & linefeed & "• 密文隐藏输入，仅保存在本机 ~/.codex/env.sh（权限 600）" & linefeed & "• 留空或点跳过将保留已有密钥"
  text returned of (display dialog promptText default answer "" with hidden answer with title "Codex CLI API Key 配置" buttons {"跳过", "保存并继续"} default button "保存并继续")
end run
APPLESCRIPT
)"
  elif [ -r /dev/tty ] && ( : < /dev/tty ) 2>/dev/null; then
    printf '%s' "请输入 ${label} (${env_name}) API Key（隐藏输入，直接回车保留原密钥）: " > /dev/tty
    read -r -s entered < /dev/tty || entered=""
    printf '\n' > /dev/tty
  fi
  printf '%s' "$entered"
}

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
    --base-url) [ $# -ge 2 ] || die "--base-url 需要参数"; BASE_URL="$2"; shift 2 ;;
    --base-url=*) BASE_URL="${1#*=}"; shift ;;
    --wire-api) [ $# -ge 2 ] || die "--wire-api 需要参数"; WIRE_API="$2"; shift 2 ;;
    --wire-api=*) WIRE_API="${1#*=}"; shift ;;
    --env-key) [ $# -ge 2 ] || die "--env-key 需要参数"; ENV_VAR="$2"; shift 2 ;;
    --env-key=*) ENV_VAR="${1#*=}"; shift ;;
    --api-key) [ $# -ge 2 ] || die "--api-key 需要参数"; API_KEY_ARG="$2"; shift 2 ;;
    --api-key=*) API_KEY_ARG="${1#*=}"; shift ;;
    --profile-id) [ $# -ge 2 ] || die "--profile-id 需要参数"; PROFILE_ID="$2"; shift 2 ;;
    --profile-id=*) PROFILE_ID="${1#*=}"; shift ;;
    --profile-name) [ $# -ge 2 ] || die "--profile-name 需要参数"; PROFILE_NAME="$2"; shift 2 ;;
    --profile-name=*) PROFILE_NAME="${1#*=}"; shift ;;
    --profiles-b64) [ $# -ge 2 ] || die "--profiles-b64 需要参数"; PROFILES_B64="$2"; shift 2 ;;
    --profiles-b64=*) PROFILES_B64="${1#*=}"; shift ;;
    --switch-profile) [ $# -ge 2 ] || die "--switch-profile 需要参数"; SWITCH_PROFILE="$2"; ONLY_CONFIG="1"; shift 2 ;;
    --switch-profile=*) SWITCH_PROFILE="${1#*=}"; ONLY_CONFIG="1"; shift ;;
    --only-config) ONLY_CONFIG="1"; shift ;;
    --per-profile-launchers) PER_PROFILE_LAUNCHERS="1"; shift ;;
    --no-desktop-shortcut) NO_DESKTOP_SHORTCUT="1"; shift ;;
    --enable-update-check) UPDATE_CHECK="true"; shift ;;
    --enable-web-search) WEB_SEARCH="true"; shift ;;
    --full-access) FULL_ACCESS="1"; shift ;;
    --restricted-access) FULL_ACCESS="0"; shift ;;
    --skip-exec-test) SKIP_EXEC_TEST="1"; shift ;;
    --skip-key) SKIP_KEY="1"; shift ;;
    --skip-desktop|--no-launch) shift ;; # 兼容旧参数（已取消桌面端安装）
    -y|--yes) ASSUME_YES="1"; shift ;;
    -h|--help) usage; exit 0 ;;
    *) usage; die "未知参数: $1" ;;
  esac
done

refresh_path() {
  if [ -x /opt/homebrew/bin/brew ]; then eval "$(/opt/homebrew/bin/brew shellenv)"; fi
  if [ -x /usr/local/bin/brew ]; then eval "$(/usr/local/bin/brew shellenv)"; fi
  case ":$PATH:" in *":/usr/local/bin:"*) ;; *) PATH="/usr/local/bin:$PATH" ;; esac
  case ":$PATH:" in *":$HOME/.npm-global/bin:"*) ;; *) PATH="$HOME/.npm-global/bin:$PATH" ;; esac
  export PATH
  hash -r 2>/dev/null || true
}
refresh_path

# ---------- 1. 检测系统与架构 ----------
log "步骤 1/6：检测系统与芯片架构（纯 Codex CLI 模式，不安装桌面端）"
OS_NAME="$(uname -s)"
ARCH="$(uname -m)"
log "系统: $OS_NAME，架构: $ARCH，Shell: ${SHELL:-unknown}"

# ---------- 2. 检测并补装 Node.js / npm ----------
if [ "$ONLY_CONFIG" = "0" ]; then
  log "步骤 2/6：检测 Node.js / npm"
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
  log "步骤 3/6：安装 @openai/codex（镜像 $MIRROR）"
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
else
  log "步骤 2-3/6：--only-config 模式，跳过 Node.js 与 Codex CLI 安装"
  have node || die "未检测到 node，请先去掉 --only-config 执行完整安装"
fi

# ---------- 4. 合并多 Key 档案、必要时弹窗采集 Key、写入 config.toml 与 env.sh ----------
log "步骤 4/6：更新多 Key 档案、config.toml 与本机密钥文件"
mkdir -p "$CODEX_HOME_DIR"

# 若勾选了「密钥不进聊天框」（promptForMissingKey=true），或未传 PROFILES_B64/API_KEY_ARG，则走本机密文弹窗采集默认通道 Key
PROMPT_KEY_OVERRIDE=""
if [ "$SKIP_KEY" = "0" ] && [ -z "$SWITCH_PROFILE" ] && [ -z "$API_KEY_ARG" ]; then
  if [ -n "$PROFILES_B64" ]; then
    PROMPT_META="$(LS_PROFILES_B64="$PROFILES_B64" node -e '
      try {
        const p = JSON.parse(Buffer.from(process.env.LS_PROFILES_B64, "base64").toString("utf8"));
        if (p && p.promptForMissingKey) {
          const list = Array.isArray(p.profiles) ? p.profiles : [];
          const act = list.find(x => x.id === p.activeId) || list[0] || {};
          console.log(JSON.stringify({ need: true, name: act.name || act.id || "Codex", envKey: act.envKey || "API_KEY" }));
        }
      } catch {}
    ' 2>/dev/null || true)"
    if [ -n "$PROMPT_META" ]; then
      P_NAME="$(printf '%s' "$PROMPT_META" | node -e 'const d=JSON.parse(require("fs").readFileSync(0,"utf8")); console.log(d.name||"Codex");')"
      P_ENV="$(printf '%s' "$PROMPT_META" | node -e 'const d=JSON.parse(require("fs").readFileSync(0,"utf8")); console.log(d.envKey||"API_KEY");')"
      if [ "$ASSUME_YES" = "0" ]; then
        log "已启用「密钥不进聊天框」模式，正在弹出本机密文输入框填写默认通道「${P_NAME}」的密钥..."
        PROMPT_KEY_OVERRIDE="$(prompt_secret_key "$P_NAME" "$P_ENV")"
      fi
    fi
  else
    if [ -z "$PROVIDER" ]; then
      if [ "$ASSUME_YES" = "0" ] && can_gui; then
        picked="$(osascript -e 'choose from list {"乐颂统一通道（LESONG_API_KEY）", "火山方舟 Ark（ARK_API_KEY）", "DeepSeek 官方（DEEPSEEK_API_KEY）"} with title "Codex CLI 配置" with prompt "请选择默认模型通道（后续可随时切换）：" default items {"火山方舟 Ark（ARK_API_KEY）"}' 2>/dev/null || true)"
        case "$picked" in
          *乐颂*) PROVIDER="lesong" ;;
          *DeepSeek*) PROVIDER="deepseek" ;;
          *) PROVIDER="ark" ;;
        esac
      else
        PROVIDER="ark"
      fi
    fi
    if [ "$ASSUME_YES" = "0" ]; then
      API_KEY_ARG="$(prompt_secret_key "$PROVIDER" "${ENV_VAR:-API_KEY}")"
    fi
  fi
fi

# 使用本机 Node 原子化合并 profiles.json（始终保留未重填槽位的旧 Key）、生成 config.toml、env.sh 并输出桌面启动器
export LS_CODEX_HOME="$CODEX_HOME_DIR"
export LS_PROVIDER="$PROVIDER"
export LS_MODEL="$MODEL"
export LS_BASE_URL="$BASE_URL"
export LS_WIRE_API="$WIRE_API"
export LS_ENV_VAR="$ENV_VAR"
export LS_API_KEY="$API_KEY_ARG"
export LS_PROMPT_KEY="$PROMPT_KEY_OVERRIDE"
export LS_PROFILE_ID="$PROFILE_ID"
export LS_PROFILE_NAME="$PROFILE_NAME"
export LS_PROFILES_B64="$PROFILES_B64"
export LS_SWITCH_PROFILE="$SWITCH_PROFILE"
export LS_UPDATE_CHECK="$UPDATE_CHECK"
export LS_WEB_SEARCH="$WEB_SEARCH"
export LS_FULL_ACCESS="$FULL_ACCESS"
export LS_NO_DESKTOP="$NO_DESKTOP_SHORTCUT"
export LS_PER_PROFILE="$PER_PROFILE_LAUNCHERS"

node - <<'NODEEOF'
const fs = require('node:fs');
const path = require('node:path');
const os = require('node:os');

const codexHome = process.env.LS_CODEX_HOME;
const profilesPath = path.join(codexHome, 'profiles.json');
const configPath = path.join(codexHome, 'config.toml');
const envPath = path.join(codexHome, 'env.sh');

const PRESETS = {
  lesong: {
    name: '乐颂统一通道',
    baseUrl: 'https://lesong.blockenglish.cn/api/v1',
    model: 'lesong-auto',
    envKey: 'LESONG_API_KEY',
    wireApi: 'responses',
  },
  ark: {
    name: '火山方舟 Ark',
    baseUrl: 'https://ark.cn-beijing.volces.com/api/v3',
    model: 'deepseek-v4-1-flash-261214',
    envKey: 'ARK_API_KEY',
    wireApi: 'responses',
  },
  deepseek: {
    name: 'DeepSeek 官方',
    baseUrl: 'https://api.deepseek.com/',
    model: 'deepseek-flash',
    envKey: 'DEEPSEEK_API_KEY',
    wireApi: 'responses',
  },
};

function sanitizeId(raw, fallback = 'custom') {
  const s = String(raw || '').trim().toLowerCase().replace(/[^a-z0-9_-]+/g, '-').replace(/^-+|-+$/g, '');
  return s || fallback;
}

function sanitizeEnvKey(raw, id) {
  const s = String(raw || '').trim().toUpperCase().replace(/[^A-Z0-9_]/g, '_');
  if (s && /^[A-Z]/.test(s)) return s;
  return 'CODEX_KEY_' + sanitizeId(id, 'CUSTOM').toUpperCase().replace(/-/g, '_');
}

function loadStore() {
  try {
    if (fs.existsSync(profilesPath)) {
      const parsed = JSON.parse(fs.readFileSync(profilesPath, 'utf8'));
      if (parsed && Array.isArray(parsed.profiles)) return parsed;
    }
  } catch {}
  return { activeId: '', profiles: [] };
}

const store = loadStore();
let fullAccess = { '1': true, '0': false }[process.env.LS_FULL_ACCESS];
// 关键：先快照旧槽位（按 id 与 envKey 双索引），防止 replaceAll 清空时丢失未重填通道的旧 Key！
const prevById = new Map(store.profiles.map(p => [p.id, p]));
const prevByEnv = new Map(store.profiles.filter(p => p.envKey && p.apiKey).map(p => [p.envKey, p.apiKey]));
const byId = new Map(store.profiles.map(p => [p.id, p]));

// 1. 解析多 Key Base64 包（来自 index.html）
if (process.env.LS_PROFILES_B64) {
  let payload;
  try {
    payload = JSON.parse(Buffer.from(process.env.LS_PROFILES_B64, 'base64').toString('utf8'));
  } catch (e) {
    console.error('[codex-setup][错误] --profiles-b64 解析失败:', e.message);
    process.exit(1);
  }
  const list = Array.isArray(payload.profiles) ? payload.profiles : [];
  if (payload.replaceAll) byId.clear();
  for (const item of list) {
    const baseType = sanitizeId(item.provider || item.id, 'custom');
    const preset = PRESETS[baseType] || {};
    const id = sanitizeId(item.id || item.provider, 'custom');
    const prev = prevById.get(id) || {};
    const envKey = sanitizeEnvKey(item.envKey || prev.envKey || preset.envKey, id);
    const incomingKey = (item.apiKey !== undefined && String(item.apiKey).trim()) ? String(item.apiKey).trim() : '';
    const apiKey = incomingKey || prev.apiKey || prevByEnv.get(envKey) || process.env[envKey] || '';
    byId.set(id, {
      id,
      name: String(item.name || prev.name || preset.name || id).trim(),
      provider: baseType,
      baseUrl: String(item.baseUrl || prev.baseUrl || preset.baseUrl || '').trim(),
      model: String(item.model || prev.model || preset.model || 'deepseek-v4-1-flash-261214').trim(),
      envKey,
      wireApi: String(item.wireApi || prev.wireApi || preset.wireApi || 'responses').trim() || 'responses',
      apiKey,
    });
  }
  if (payload.activeId && byId.has(sanitizeId(payload.activeId))) {
    store.activeId = sanitizeId(payload.activeId);
  }
  if (typeof payload.fullAccess === 'boolean') fullAccess ??= payload.fullAccess;
  if (payload.perProfileLaunchers) process.env.LS_PER_PROFILE = '1';

  // 若用户在「密钥不进聊天框」弹窗里输入了新密钥，写入当前默认通道
  const promptKey = (process.env.LS_PROMPT_KEY || '').trim();
  if (promptKey) {
    const targetId = (store.activeId && byId.has(store.activeId)) ? store.activeId : [...byId.keys()][0];
    if (targetId && byId.has(targetId)) {
      byId.get(targetId).apiKey = promptKey;
    }
  }
} else if (process.env.LS_SWITCH_PROFILE) {
  const target = sanitizeId(process.env.LS_SWITCH_PROFILE);
  if (!byId.has(target)) {
    console.error('[codex-setup][错误] 未找到已保存的槽位:', target, '可用槽位:', [...byId.keys()].join(', '));
    process.exit(1);
  }
  store.activeId = target;
} else {
  const prov = sanitizeId(process.env.LS_PROVIDER || store.activeId || 'ark', 'ark');
  const preset = PRESETS[prov] || {};
  const id = sanitizeId(process.env.LS_PROFILE_ID || prov, prov);
  const prev = prevById.get(id) || {};
  const envKey = sanitizeEnvKey(process.env.LS_ENV_VAR || prev.envKey || preset.envKey, id);
  const apiKey = (process.env.LS_API_KEY && process.env.LS_API_KEY.trim())
    ? process.env.LS_API_KEY.trim()
    : (prev.apiKey || prevByEnv.get(envKey) || process.env[envKey] || '');
  byId.set(id, {
    id,
    name: String(process.env.LS_PROFILE_NAME || prev.name || preset.name || id).trim(),
    provider: prov,
    baseUrl: String(process.env.LS_BASE_URL || prev.baseUrl || preset.baseUrl || 'https://ark.cn-beijing.volces.com/api/v3').trim(),
    model: String(process.env.LS_MODEL || prev.model || preset.model || 'deepseek-v4-1-flash-261214').trim(),
    envKey,
    wireApi: String(process.env.LS_WIRE_API || prev.wireApi || preset.wireApi || 'responses').trim() || 'responses',
    apiKey,
  });
  store.activeId = id;
}

const profiles = [...byId.values()];
if (!profiles.length) {
  console.error('[codex-setup][错误] 至少需要一个有效的 Key 通道配置');
  process.exit(1);
}
if (!store.activeId || !byId.has(store.activeId)) {
  store.activeId = profiles[0].id;
}
const active = byId.get(store.activeId);

// 2. 落盘 profiles.json（chmod 600）
const nextStore = {
  version: 2,
  updatedAt: new Date().toISOString(),
  activeId: store.activeId,
  profiles,
};
fs.writeFileSync(profilesPath, JSON.stringify(nextStore, null, 2) + '\n', { mode: 0o600 });
try { fs.chmodSync(profilesPath, 0o600); } catch {}

// 3. 落盘 env.sh（chmod 600），包含全部槽位的环境变量
const envLines = [
  '# Codex CLI 私有环境变量（由 install-codex-deepseek.sh 自动生成，chmod 600）',
  `export CODEX_ACTIVE_PROFILE='${active.id.replace(/'/g, '')}'`,
];
const emittedKeys = new Set();
for (const p of profiles) {
  if (!p.apiKey || emittedKeys.has(p.envKey)) continue;
  emittedKeys.add(p.envKey);
  const safeVal = String(p.apiKey).replace(/'/g, `'"'"'`);
  envLines.push(`export ${p.envKey}='${safeVal}'`);
}
fs.writeFileSync(envPath, envLines.join('\n') + '\n', { mode: 0o600 });
try { fs.chmodSync(envPath, 0o600); } catch {}

// 4. 备份并写入 config.toml（保留已有的 [mcp_servers.*] 区块！）
let preservedMcp = '';
if (fs.existsSync(configPath)) {
  const stamp = new Date().toISOString().replace(/[-:T]/g, '').slice(0, 14);
  fs.copyFileSync(configPath, `${configPath}.bak-${stamp}`);
  const oldTxt = fs.readFileSync(configPath, 'utf8');
  const topLevel = oldTxt.split(/^[ \t]*\[/m, 1)[0];
  fullAccess ??= /^sandbox_mode = "danger-full-access"\r?$/m.test(topLevel) && /^approval_policy = "never"\r?$/m.test(topLevel);
  const lines = oldTxt.split(/\r?\n/);
  const kept = [];
  let inMcp = false;
  for (const ln of lines) {
    const tr = ln.trim();
    if (/^\[/.test(tr)) {
      inMcp = /^\[mcp_servers\b/i.test(tr);
    }
    if (inMcp) kept.push(ln);
  }
  preservedMcp = kept.join('\n').trim();
}

const fullAccessBlock = fullAccess
  ? 'sandbox_mode = "danger-full-access"\napproval_policy = "never"\n'
  : '';

const providerBlocks = profiles.map(p => {
  const extra = p.provider === 'deepseek' ? 'supports_standalone_web_search = true\n' : '';
  return [
    `[model_providers.${p.id}]`,
    `name = ${JSON.stringify(p.name)}`,
    `base_url = ${JSON.stringify(p.baseUrl)}`,
    `wire_api = ${JSON.stringify(p.wireApi || 'responses')}`,
    `env_key = ${JSON.stringify(p.envKey)}`,
    extra.trimEnd(),
  ].filter(Boolean).join('\n');
}).join('\n\n');

const cfgLines = [
  `check_for_update_on_startup = ${process.env.LS_UPDATE_CHECK === 'true' ? 'true' : 'false'}`,
  `model = ${JSON.stringify(active.model)}`,
  `model_provider = ${JSON.stringify(active.id)}`,
  `forced_login_method = "api"`,
  `model_reasoning_effort = "high"`,
  `show_raw_agent_reasoning = true`,
  `suppress_unstable_features_warning = true`,
  fullAccessBlock.trimEnd(),
  '',
  '[features]',
  `standalone_web_search = ${process.env.LS_WEB_SEARCH === 'true' ? 'true' : 'false'}`,
  '',
  providerBlocks,
  preservedMcp ? '\n' + preservedMcp : '',
].filter((x, i, arr) => !(x === '' && arr[i - 1] === '')).join('\n') + '\n';

fs.writeFileSync(configPath, cfgLines, { mode: 0o600 });
try { fs.chmodSync(configPath, 0o600); } catch {}
console.log(`[codex-setup] 已写入 config.toml（当前默认通道: ${active.name} [${active.id}] / ${active.model}，共管理 ${profiles.length} 个 Key 槽位）`);

// 5. 生成桌面一键启动工具（以及多 Key 切换工具 / 可选分通道独立启动器）
if (process.env.LS_NO_DESKTOP !== '1') {
  const desktopDir = path.join(os.homedir(), 'Desktop');
  if (fs.existsSync(desktopDir)) {
    const buildLauncher = (p, isDefault) => `#!/usr/bin/env bash
if [ -x /opt/homebrew/bin/brew ]; then eval "$(/opt/homebrew/bin/brew shellenv)"; fi
if [ -x /usr/local/bin/brew ]; then eval "$(/usr/local/bin/brew shellenv)"; fi
export PATH="$HOME/.npm-global/bin:/usr/local/bin:$PATH"
[ -f "$HOME/.codex/env.sh" ] && . "$HOME/.codex/env.sh"
cd "$HOME" || true
printf '\\n================================================\\n'
printf '  Codex CLI 一键启动\\n'
printf '  当前通道: %s (%s)\\n' ${JSON.stringify(p.name)} ${JSON.stringify(p.model)}
printf '  按 Ctrl+C 退出\\n'
printf '================================================\\n\\n'
${isDefault ? 'exec codex' : `exec codex -c model_provider=${JSON.stringify(p.id)} -c model=${JSON.stringify(p.model)}`}
`;
    const mainLauncher = path.join(desktopDir, '启动 Codex CLI.command');
    fs.writeFileSync(mainLauncher, buildLauncher(active, true), { mode: 0o755 });
    fs.chmodSync(mainLauncher, 0o755);
    console.log(`[codex-setup] 已生成桌面一键启动器: ${mainLauncher}`);

    if (process.env.LS_PER_PROFILE === '1' && profiles.length > 1) {
      for (const p of profiles) {
        const safeName = p.name.replace(/[\\/:*?"<>|]/g, '_');
        const fp = path.join(desktopDir, `启动 Codex CLI - ${safeName}.command`);
        fs.writeFileSync(fp, buildLauncher(p, false), { mode: 0o755 });
        fs.chmodSync(fp, 0o755);
        console.log(`[codex-setup] 已生成独立通道启动器: ${fp}`);
      }
    }

    if (profiles.length > 1) {
      const switcherPath = path.join(desktopDir, '切换 Codex Key.command');
      const switcherScript = `#!/usr/bin/env bash
if [ -x /opt/homebrew/bin/brew ]; then eval "$(/opt/homebrew/bin/brew shellenv)"; fi
if [ -x /usr/local/bin/brew ]; then eval "$(/usr/local/bin/brew shellenv)"; fi
export PATH="$HOME/.npm-global/bin:/usr/local/bin:$PATH"
node - <<'SWEOF'
const fs = require('node:fs');
const path = require('node:path');
const os = require('node:os');
const readline = require('node:readline');
const codexHome = process.env.CODEX_HOME || path.join(os.homedir(), '.codex');
const profilesPath = path.join(codexHome, 'profiles.json');
const configPath = path.join(codexHome, 'config.toml');
if (!fs.existsSync(profilesPath)) { console.log('未找到 ~/.codex/profiles.json'); process.exit(1); }
const store = JSON.parse(fs.readFileSync(profilesPath, 'utf8'));
console.log('\\n=== Codex CLI 多 Key 通道切换 ===');
store.profiles.forEach((p, idx) => {
  const mark = p.id === store.activeId ? ' [当前默认]' : '';
  console.log(\`  [\${idx + 1}] \${p.name} (\${p.id}) · 模型: \${p.model}\${mark}\`);
});
const rl = readline.createInterface({ input: process.stdin, output: process.stdout });
rl.question('\\n请输入编号并回车切换默认通道（直接回车取消）: ', (ans) => {
  rl.close();
  const n = Number(String(ans || '').trim());
  if (!n || n < 1 || n > store.profiles.length) { console.log('已取消'); return; }
  const picked = store.profiles[n - 1];
  store.activeId = picked.id;
  store.updatedAt = new Date().toISOString();
  fs.writeFileSync(profilesPath, JSON.stringify(store, null, 2) + '\\n', { mode: 0o600 });
  if (fs.existsSync(configPath)) {
    let txt = fs.readFileSync(configPath, 'utf8');
    txt = txt.replace(/^model\\s*=.*$/m, 'model = ' + JSON.stringify(picked.model));
    txt = txt.replace(/^model_provider\\s*=.*$/m, 'model_provider = ' + JSON.stringify(picked.id));
    fs.writeFileSync(configPath, txt, { mode: 0o600 });
  }
  const mainLauncher = path.join(os.homedir(), 'Desktop', '启动 Codex CLI.command');
  if (fs.existsSync(mainLauncher)) {
    let ltxt = fs.readFileSync(mainLauncher, 'utf8');
    ltxt = ltxt.replace(/printf '  当前通道:.*$/m, "printf '  当前通道: %s (%s)\\\\n' " + JSON.stringify(picked.name) + ' ' + JSON.stringify(picked.model));
    fs.writeFileSync(mainLauncher, ltxt, { mode: 0o755 });
  }
  console.log(\`\\n✓ 已切换到：\${picked.name} (\${picked.model})，现在双击桌面「启动 Codex CLI.command」即可使用！\\n\`);
});
SWEOF
`;
      fs.writeFileSync(switcherPath, switcherScript, { mode: 0o755 });
      fs.chmodSync(switcherPath, 0o755);
      console.log(`[codex-setup] 已生成桌面多 Key 切换工具: ${switcherPath}`);
    }
  }
}
NODEEOF

# 写入 shell 启动加载（~/.zshrc 与 ~/.bash_profile）
SOURCE_LINE='[ -f "$HOME/.codex/env.sh" ] && . "$HOME/.codex/env.sh"'
for rc in "$HOME/.zshrc" "$HOME/.bash_profile"; do
  [ -f "$rc" ] || [ "$rc" = "$HOME/.zshrc" ] || continue
  touch "$rc"
  grep -qsF '.codex/env.sh' "$rc" || printf '\n# Codex CLI 私有环境变量（chmod 600）\n%s\n' "$SOURCE_LINE" >> "$rc"
done

[ -f "$ENV_FILE" ] && . "$ENV_FILE"

# ---------- 5. 严格配置校验与防卡死连通验收 ----------
log "步骤 5/6：执行 codex --strict-config doctor 与连通验收"
if have codex; then
  codex --strict-config doctor || warn "doctor 存在警告项（请检查 Key 与网络）"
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
      warn "codex exec 验收未通过或超过 120 秒超时，请确认 API Key 有效且网络通畅"
    fi
    rm -rf "$TEST_DIR"
  fi
fi

# ---------- 6. 完成汇总 ----------
log "步骤 6/6：全部完成！双击桌面「启动 Codex CLI.command」即可直接开始使用。"
