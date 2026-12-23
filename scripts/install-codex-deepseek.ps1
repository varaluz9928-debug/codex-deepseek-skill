# install-codex-deepseek.ps1 — Windows 国内一步安装 Codex CLI（不装桌面端），支持多 Key 管理切换与桌面一键启动
# 用法: powershell -ExecutionPolicy Bypass -File .\scripts\install-codex-deepseek.ps1

[CmdletBinding()]
param(
    [string]$Provider = '',
    [string]$Model = '',
    [string]$BaseUrl = '',
    [string]$WireApi = 'responses',
    [string]$EnvKey = '',
    [string]$ApiKey = '',
    [string]$ProfileId = '',
    [string]$ProfileName = '',
    [string]$ProfilesB64 = '',
    [string]$SwitchProfile = '',
    [switch]$OnlyConfig,
    [switch]$PerProfileLaunchers,
    [switch]$NoDesktopShortcut,
    [switch]$EnableUpdateCheck,
    [switch]$EnableStandaloneWebSearch,
    [switch]$FullAccess,
    [switch]$SkipExecTest,
    [switch]$SkipKey,
    [switch]$SkipDesktop,
    [switch]$NoLaunch,
    [switch]$NonInteractive,
    [switch]$Yes,
    [switch]$Help,
    [switch]$RestrictedAccess
)

$ErrorActionPreference = 'Stop'
try { [Console]::OutputEncoding = [System.Text.Encoding]::UTF8 } catch { }

$Mirror = 'https://registry.npmmirror.com'
$NodeMirror = 'https://npmmirror.com/mirrors/node'

function Write-Log([string]$Message) { Write-Host "[codex-setup] $Message" }
function Write-Warn2([string]$Message) { Write-Host "[codex-setup][警告] $Message" -ForegroundColor Yellow }
function Stop-WithError([string]$Message) { Write-Host "[codex-setup][错误] $Message" -ForegroundColor Red; exit 1 }

if ($Help) {
    @'
用法: powershell -ExecutionPolicy Bypass -File .\scripts\install-codex-deepseek.ps1 [选项]
  -Provider <id>              默认通道（lesong / ark / deepseek / custom）
  -Model <模型名>             默认模型
  -BaseUrl <URL>              自定义接口 Base URL
  -WireApi <responses|chat>   协议类型（默认 responses）
  -EnvKey <变量名>            自定义环境变量名
  -ApiKey <密钥>              直接传入 API Key（用于 HTML 生成器一步安装或替换 Key）
  -ProfileId <ID>             配置槽位 ID
  -ProfileName <名称>         配置槽位显示名称
  -ProfilesB64 <Base64>       多 Key JSON 配置包的 Base64（由 index.html 生成）
  -SwitchProfile <ID>         切换到已保存的某个 Key 槽位并重写配置与桌面启动器
  -OnlyConfig                 仅更新 Key / 切换通道并重新生成桌面启动器（跳过 Node/Codex 安装）
  -PerProfileLaunchers        为每个已保存的 Key 在桌面生成独立的一键启动图标
  -NoDesktopShortcut          不在桌面创建「启动 Codex CLI.cmd」
  -FullAccess                 授权 Codex 完整文件访问和联网权限（命令免审批）
  -RestrictedAccess           恢复 Codex 默认沙箱权限
  -SkipExecTest               跳过 codex exec 验收
  -SkipKey                    跳过 API Key 弹窗
  -NonInteractive             非交互模式
'@ | Write-Host
    exit 0
}

function Test-Command([string]$Name) { return [bool](Get-Command $Name -ErrorAction SilentlyContinue) }

function Update-SessionPath {
    $machine = [Environment]::GetEnvironmentVariable('Path', 'Machine')
    $user = [Environment]::GetEnvironmentVariable('Path', 'User')
    $parts = @($machine, $user, $env:Path) | Where-Object { $_ }
    $env:Path = ($parts -join ';')
    $npmPrefix = Join-Path $env:APPDATA 'npm'
    if ((Test-Path $npmPrefix) -and ($env:Path -notlike "*$npmPrefix*")) { $env:Path = "$npmPrefix;$env:Path" }
}

function Get-RemoteContentLength([string]$Url) {
    if (Test-Command 'curl.exe') {
        try {
            $headers = & curl.exe -fsSIL --max-time 20 $Url 2>$null
            $lenLine = ($headers | Select-String -Pattern '^(?i)content-length:\s*(\d+)' | Select-Object -Last 1)
            if ($lenLine) { return [int64]$lenLine.Matches[0].Groups[1].Value }
        } catch { }
    }
    try {
        $resp = Invoke-WebRequest -Uri $Url -Method Head -UseBasicParsing -TimeoutSec 20
        if ($resp.Headers['Content-Length']) { return [int64]$resp.Headers['Content-Length'] }
    } catch { }
    return 0
}

function Invoke-ResumableDownload([string]$Url, [string]$OutFile, [int64]$ExpectedBytes = 0) {
    if (Test-Command 'curl.exe') {
        $maxAttempts = 4
        for ($attempt = 1; $attempt -le $maxAttempts; $attempt++) {
            Write-Log "使用 curl.exe 断点续传下载（第 $attempt/$maxAttempts 次）: $Url"
            & curl.exe -fL --retry 8 --retry-delay 3 -C - --connect-timeout 20 -o $OutFile $Url
            if ($LASTEXITCODE -eq 0 -and (Test-Path $OutFile)) {
                $actualBytes = (Get-Item $OutFile).Length
                if ($ExpectedBytes -le 0 -or $actualBytes -eq $ExpectedBytes) { return $actualBytes }
                Write-Warn2 "下载字节数不完整（期望 $ExpectedBytes，实际 $actualBytes），准备续传重试..."
            } else {
                Write-Warn2 "curl.exe 下载中断（退出码 $LASTEXITCODE），准备重试..."
            }
            Start-Sleep -Seconds 3
        }
        throw "下载多次重试后仍未完整完成：$Url"
    } else {
        Invoke-WebRequest -Uri $Url -OutFile $OutFile -UseBasicParsing
        return (Get-Item $OutFile).Length
    }
}

function Show-SingleKeyDialog([string]$ChannelName, [string]$EnvVarName) {
    Add-Type -AssemblyName System.Windows.Forms
    Add-Type -AssemblyName System.Drawing
    [System.Windows.Forms.Application]::EnableVisualStyles()

    $form = New-Object System.Windows.Forms.Form
    $form.Text = "Codex CLI API Key 配置 · $ChannelName"
    $form.Size = New-Object System.Drawing.Size(470, 210)
    $form.StartPosition = 'CenterScreen'
    $form.FormBorderStyle = 'FixedDialog'
    $form.MaximizeBox = $false
    $form.MinimizeBox = $false
    $form.TopMost = $true

    $lbl = New-Object System.Windows.Forms.Label
    $lbl.Text = "请粘贴「$ChannelName」的 API Key（$EnvVarName）：`r`n密文隐藏输入，留空或点跳过将保留已有密钥。"
    $lbl.Location = New-Object System.Drawing.Point(20, 18)
    $lbl.Size = New-Object System.Drawing.Size(420, 38)
    $form.Controls.Add($lbl)

    $txtKey = New-Object System.Windows.Forms.TextBox
    $txtKey.Location = New-Object System.Drawing.Point(20, 66)
    $txtKey.Size = New-Object System.Drawing.Size(420, 26)
    $txtKey.UseSystemPasswordChar = $true
    $form.Controls.Add($txtKey)

    $btnOk = New-Object System.Windows.Forms.Button
    $btnOk.Text = '保存并继续'
    $btnOk.Location = New-Object System.Drawing.Point(240, 118)
    $btnOk.Size = New-Object System.Drawing.Size(110, 32)
    $btnOk.DialogResult = [System.Windows.Forms.DialogResult]::OK
    $form.AcceptButton = $btnOk
    $form.Controls.Add($btnOk)

    $btnSkip = New-Object System.Windows.Forms.Button
    $btnSkip.Text = '跳过'
    $btnSkip.Location = New-Object System.Drawing.Point(360, 118)
    $btnSkip.Size = New-Object System.Drawing.Size(80, 32)
    $btnSkip.DialogResult = [System.Windows.Forms.DialogResult]::Cancel
    $form.CancelButton = $btnSkip
    $form.Controls.Add($btnSkip)

    $res = $form.ShowDialog()
    $val = if ($res -eq [System.Windows.Forms.DialogResult]::OK) { $txtKey.Text.Trim() } else { '' }
    $form.Dispose()
    return $val
}

function Show-KeyDialog([string]$DefaultProvider, [bool]$DefaultFullAccess) {
    Add-Type -AssemblyName System.Windows.Forms
    Add-Type -AssemblyName System.Drawing
    [System.Windows.Forms.Application]::EnableVisualStyles()

    $form = New-Object System.Windows.Forms.Form
    $form.Text = 'Codex CLI 国内一步配置 · 填写 API Key'
    $form.Size = New-Object System.Drawing.Size(470, 300)
    $form.StartPosition = 'CenterScreen'
    $form.FormBorderStyle = 'FixedDialog'
    $form.MaximizeBox = $false
    $form.MinimizeBox = $false
    $form.TopMost = $true

    $lblProv = New-Object System.Windows.Forms.Label
    $lblProv.Text = '1. 选择默认模型通道：'
    $lblProv.Location = New-Object System.Drawing.Point(20, 18)
    $lblProv.Size = New-Object System.Drawing.Size(420, 20)
    $form.Controls.Add($lblProv)

    $cmb = New-Object System.Windows.Forms.ComboBox
    $cmb.DropDownStyle = 'DropDownList'
    $cmb.Location = New-Object System.Drawing.Point(20, 42)
    $cmb.Size = New-Object System.Drawing.Size(420, 26)
    [void]$cmb.Items.Add('乐颂统一通道（LESONG_API_KEY）')
    [void]$cmb.Items.Add('火山方舟 Ark（ARK_API_KEY）')
    [void]$cmb.Items.Add('DeepSeek 官方（DEEPSEEK_API_KEY）')
    $cmb.SelectedIndex = if ($DefaultProvider -eq 'lesong') { 0 } elseif ($DefaultProvider -eq 'deepseek') { 2 } else { 1 }
    $form.Controls.Add($cmb)

    $lblKey = New-Object System.Windows.Forms.Label
    $lblKey.Text = '2. 粘贴你的 API Key（密文隐藏，仅存本机；留空保留原密钥）：'
    $lblKey.Location = New-Object System.Drawing.Point(20, 82)
    $lblKey.Size = New-Object System.Drawing.Size(420, 20)
    $form.Controls.Add($lblKey)

    $txtKey = New-Object System.Windows.Forms.TextBox
    $txtKey.Location = New-Object System.Drawing.Point(20, 106)
    $txtKey.Size = New-Object System.Drawing.Size(420, 26)
    $txtKey.UseSystemPasswordChar = $true
    $form.Controls.Add($txtKey)

    $chkFull = New-Object System.Windows.Forms.CheckBox
    $chkFull.Text = '授予 Codex CLI 完整文件访问和联网权限（命令免审批）'
    $chkFull.Location = New-Object System.Drawing.Point(20, 144)
    $chkFull.Size = New-Object System.Drawing.Size(420, 24)
    $chkFull.Checked = $DefaultFullAccess
    $form.Controls.Add($chkFull)

    $lblNote = New-Object System.Windows.Forms.Label
    $lblNote.Text = '保存后将自动写入本机配置，并在桌面生成「启动 Codex CLI.cmd」。'
    $lblNote.ForeColor = [System.Drawing.Color]::DimGray
    $lblNote.Location = New-Object System.Drawing.Point(20, 176)
    $lblNote.Size = New-Object System.Drawing.Size(420, 20)
    $form.Controls.Add($lblNote)

    $btnOk = New-Object System.Windows.Forms.Button
    $btnOk.Text = '保存并继续'
    $btnOk.Location = New-Object System.Drawing.Point(240, 214)
    $btnOk.Size = New-Object System.Drawing.Size(110, 32)
    $btnOk.DialogResult = [System.Windows.Forms.DialogResult]::OK
    $form.AcceptButton = $btnOk
    $form.Controls.Add($btnOk)

    $btnSkip = New-Object System.Windows.Forms.Button
    $btnSkip.Text = '跳过'
    $btnSkip.Location = New-Object System.Drawing.Point(360, 214)
    $btnSkip.Size = New-Object System.Drawing.Size(80, 32)
    $btnSkip.DialogResult = [System.Windows.Forms.DialogResult]::Cancel
    $form.CancelButton = $btnSkip
    $form.Controls.Add($btnSkip)

    $res = $form.ShowDialog()
    $chosenProv = if ($cmb.SelectedIndex -eq 0) { 'lesong' } elseif ($cmb.SelectedIndex -eq 2) { 'deepseek' } else { 'ark' }
    $chosenKey = if ($res -eq [System.Windows.Forms.DialogResult]::OK) { $txtKey.Text.Trim() } else { '' }
    $chosenFull = $chkFull.Checked
    $form.Dispose()
    return @{ Provider = $chosenProv; Key = $chosenKey; FullAccess = $chosenFull }
}

if ($SwitchProfile) { $OnlyConfig = $true }

# ---------- 1. 检测系统与架构 ----------
Write-Log '步骤 1/6：检测系统与架构（纯 Codex CLI 模式，不安装桌面端）'
$arch = $env:PROCESSOR_ARCHITECTURE
if ($env:PROCESSOR_ARCHITEW6432) { $arch = $env:PROCESSOR_ARCHITEW6432 }
Write-Log "架构: $arch，PowerShell: $($PSVersionTable.PSVersion)"
Update-SessionPath

# ---------- 2 & 3. 检测并补装 Node.js LTS + Codex CLI ----------
if (-not $OnlyConfig) {
    Write-Log '步骤 2/6：检测 Node.js / npm'
    if (-not (Test-Command 'node') -or -not (Test-Command 'npm')) {
        Write-Log '未检测到 Node.js，开始自动安装 LTS'
        if (Test-Command 'winget') {
            try { & winget install -e --id OpenJS.NodeJS.LTS --accept-source-agreements --accept-package-agreements } catch { Write-Warn2 $_.Exception.Message }
            Update-SessionPath
        }
        if (-not (Test-Command 'node')) {
            try {
                $idx = Invoke-RestMethod -Uri "$NodeMirror/index.json" -TimeoutSec 20
                $lts = $idx | Where-Object { $_.lts -and $_.lts -ne $false } | Select-Object -First 1
                $ver = $lts.version
                $msiArch = if ($arch -eq 'ARM64') { 'arm64' } else { 'x64' }
                $msiUrl = "$NodeMirror/$ver/node-$ver-$msiArch.msi"
                $msiPath = Join-Path $env:TEMP "node-$ver-$msiArch.msi"
                Write-Log "从国内镜像下载 Node.js LTS: $msiUrl"
                $expLen = Get-RemoteContentLength -Url $msiUrl
                [void](Invoke-ResumableDownload -Url $msiUrl -OutFile $msiPath -ExpectedBytes $expLen)
                Start-Process msiexec.exe -ArgumentList "/i `"$msiPath`" /passive /norestart" -Wait
                Remove-Item $msiPath -Force -ErrorAction SilentlyContinue
                Update-SessionPath
            } catch {
                Stop-WithError "Node.js 自动安装失败，请手动前往 https://npmmirror.com/mirrors/node/ 安装后重跑: $($_.Exception.Message)"
            }
        }
    }
    Write-Log "Node.js $(& node -v)，npm $(& npm -v) 已就绪"

    Write-Log "步骤 3/6：安装 @openai/codex（镜像 $Mirror）"
    if (-not (Test-Command 'codex')) {
        & npm install -g @openai/codex --registry=$Mirror
        Update-SessionPath
    }
    if (-not (Test-Command 'codex')) { Stop-WithError '安装后仍找不到 codex 命令，请重开终端检查 PATH' }
    Write-Log "Codex CLI 版本: $(& codex --version)"
} else {
    Write-Log '步骤 2-3/6：-OnlyConfig 模式，跳过 Node.js 与 Codex CLI 安装'
    if (-not (Test-Command 'node')) { Stop-WithError '未检测到 node，请先去掉 -OnlyConfig 执行完整安装' }
}

# ---------- 4. 合并多 Key 档案、必要时弹窗采集 Key、写入 config.toml、环境变量与桌面启动器 ----------
Write-Log '步骤 4/6：更新多 Key 档案、config.toml 与桌面一键启动器'
$CodexHome = if ($env:CODEX_HOME) { $env:CODEX_HOME } else { Join-Path $env:USERPROFILE '.codex' }
New-Item -ItemType Directory -Path $CodexHome -Force | Out-Null

$PromptKeyOverride = ''
$AccessMode = if ($RestrictedAccess) { '0' } elseif ($PSBoundParameters.ContainsKey('FullAccess')) { [string][int][bool]$FullAccess } else { '' }
if (-not $SkipKey -and -not $SwitchProfile -and -not $ApiKey -and -not $NonInteractive) {
    if ($ProfilesB64) {
        try {
            $decoded = [System.Text.Encoding]::UTF8.GetString([System.Convert]::FromBase64String($ProfilesB64)) | ConvertFrom-Json
            if ($decoded.promptForMissingKey) {
                $act = $decoded.profiles | Where-Object { $_.id -eq $decoded.activeId } | Select-Object -First 1
                if (-not $act) { $act = $decoded.profiles | Select-Object -First 1 }
                $cName = if ($act -and $act.name) { $act.name } else { '默认通道' }
                $cEnv = if ($act -and $act.envKey) { $act.envKey } else { 'API_KEY' }
                Write-Log "已启用「密钥不进聊天框」模式，正在弹出本机密文输入框填写「$cName」的密钥..."
                $PromptKeyOverride = Show-SingleKeyDialog -ChannelName $cName -EnvVarName $cEnv
            }
        } catch {
            Write-Warn2 "无法弹出密文输入框（$($_.Exception.Message)），将保留已有密钥"
        }
    } else {
        try {
            $dlg = Show-KeyDialog -DefaultProvider $Provider -DefaultFullAccess ($AccessMode -eq '1')
            if (-not $Provider) { $Provider = $dlg.Provider }
            if ($dlg.FullAccess -or $AccessMode -eq '1') { $AccessMode = [string][int][bool]$dlg.FullAccess }
            $ApiKey = $dlg.Key
        } catch {
            Write-Warn2 "无法弹出图形窗口（$($_.Exception.Message)），沿用命令行参数"
        }
    }
}

$desktopDir = [Environment]::GetFolderPath('Desktop')
$env:LS_CODEX_HOME = $CodexHome
$env:LS_DESKTOP_DIR = $desktopDir
$env:LS_PROVIDER = $Provider
$env:LS_MODEL = $Model
$env:LS_BASE_URL = $BaseUrl
$env:LS_WIRE_API = $WireApi
$env:LS_ENV_VAR = $EnvKey
$env:LS_API_KEY = $ApiKey
$env:LS_PROMPT_KEY = $PromptKeyOverride
$env:LS_PROFILE_ID = $ProfileId
$env:LS_PROFILE_NAME = $ProfileName
$env:LS_PROFILES_B64 = $ProfilesB64
$env:LS_SWITCH_PROFILE = $SwitchProfile
$env:LS_UPDATE_CHECK = if ($EnableUpdateCheck) { 'true' } else { 'false' }
$env:LS_WEB_SEARCH = if ($EnableStandaloneWebSearch) { 'true' } else { 'false' }
$env:LS_FULL_ACCESS = $AccessMode
$env:LS_NO_DESKTOP = if ($NoDesktopShortcut) { '1' } else { '0' }
$env:LS_PER_PROFILE = if ($PerProfileLaunchers) { '1' } else { '0' }

$nodeScript = @'
const fs = require('node:fs');
const path = require('node:path');

const codexHome = process.env.LS_CODEX_HOME;
const desktopDir = process.env.LS_DESKTOP_DIR;
const profilesPath = path.join(codexHome, 'profiles.json');
const configPath = path.join(codexHome, 'config.toml');
const envCmdPath = path.join(codexHome, 'active-env.cmd');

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

if (process.env.LS_PROFILES_B64) {
  const payload = JSON.parse(Buffer.from(process.env.LS_PROFILES_B64, 'base64').toString('utf8'));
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
  if (payload.activeId && byId.has(sanitizeId(payload.activeId))) store.activeId = sanitizeId(payload.activeId);
  if (typeof payload.fullAccess === 'boolean') fullAccess ??= payload.fullAccess;
  if (payload.perProfileLaunchers) process.env.LS_PER_PROFILE = '1';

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
    console.error('[codex-setup][错误] 未找到已保存的槽位:', target);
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
if (!profiles.length) { console.error('[codex-setup][错误] 无有效 Key 配置'); process.exit(1); }
if (!store.activeId || !byId.has(store.activeId)) store.activeId = profiles[0].id;
const active = byId.get(store.activeId);

fs.writeFileSync(profilesPath, JSON.stringify({ version: 2, updatedAt: new Date().toISOString(), activeId: store.activeId, profiles }, null, 2) + '\n', 'utf8');

// 生成 active-env.cmd（供桌面 .cmd 启动器直接加载，避免重启终端才生效）
const envCmdLines = ['@echo off'];
const emitted = new Set();
for (const p of profiles) {
  if (!p.apiKey || emitted.has(p.envKey)) continue;
  emitted.add(p.envKey);
  const safeVal = String(p.apiKey).replace(/%/g, '%%').replace(/"/g, '');
  envCmdLines.push(`set "${p.envKey}=${safeVal}"`);
}
fs.writeFileSync(envCmdPath, envCmdLines.join('\r\n') + '\r\n', 'utf8');

// 备份并写入 config.toml（保留已有 [mcp_servers.*]）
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
    if (/^\[/.test(tr)) inMcp = /^\[mcp_servers\b/i.test(tr);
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
fs.writeFileSync(configPath, cfgLines, 'utf8');
console.log(`[codex-setup] 已写入 config.toml（当前默认通道: ${active.name} [${active.id}] / ${active.model}，共管理 ${profiles.length} 个 Key 槽位）`);

if (process.env.LS_NO_DESKTOP !== '1' && desktopDir && fs.existsSync(desktopDir)) {
  const buildCmd = (p, isDefault) => [
    '@echo off',
    'chcp 65001 >nul',
    `title Codex CLI - ${p.name}`,
    'set "PATH=%APPDATA%\\npm;%PATH%"',
    'if exist "%USERPROFILE%\\.codex\\active-env.cmd" call "%USERPROFILE%\\.codex\\active-env.cmd"',
    'cd /d "%USERPROFILE%"',
    'echo ================================================',
    'echo   Codex CLI 一键启动',
    `echo   当前通道: ${p.name} (${p.model})`,
    'echo   按 Ctrl+C 退出',
    'echo ================================================',
    isDefault ? 'call codex' : `call codex -c model_provider=${p.id} -c model=${p.model}`,
    'if errorlevel 1 (',
    '  echo.',
    '  echo [提示] Codex CLI 已退出，请检查上方输出。',
    '  pause',
    ')',
  ].join('\r\n') + '\r\n';

  const mainCmd = path.join(desktopDir, '启动 Codex CLI.cmd');
  fs.writeFileSync(mainCmd, buildCmd(active, true), 'utf8');
  console.log(`[codex-setup] 已生成桌面一键启动器: ${mainCmd}`);

  if (process.env.LS_PER_PROFILE === '1' && profiles.length > 1) {
    for (const p of profiles) {
      const safeName = p.name.replace(/[\\/:*?"<>|]/g, '_');
      const fp = path.join(desktopDir, `启动 Codex CLI - ${safeName}.cmd`);
      fs.writeFileSync(fp, buildCmd(p, false), 'utf8');
      console.log(`[codex-setup] 已生成独立通道启动器: ${fp}`);
    }
  }

  if (profiles.length > 1) {
    const switcherCmd = path.join(desktopDir, '切换 Codex Key.cmd');
    const switcherJs = path.join(codexHome, 'switch-profile.mjs');
    fs.writeFileSync(switcherJs, `import fs from 'node:fs';
import path from 'node:path';
import os from 'node:os';
import readline from 'node:readline';
const codexHome = process.env.CODEX_HOME || path.join(os.homedir(), '.codex');
const profilesPath = path.join(codexHome, 'profiles.json');
const configPath = path.join(codexHome, 'config.toml');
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
  fs.writeFileSync(profilesPath, JSON.stringify(store, null, 2) + '\\n', 'utf8');
  if (fs.existsSync(configPath)) {
    let txt = fs.readFileSync(configPath, 'utf8');
    txt = txt.replace(/^model\\s*=.*$/m, 'model = ' + JSON.stringify(picked.model));
    txt = txt.replace(/^model_provider\\s*=.*$/m, 'model_provider = ' + JSON.stringify(picked.id));
    fs.writeFileSync(configPath, txt, 'utf8');
  }
  const mainCmd = path.join(process.env.USERPROFILE || os.homedir(), 'Desktop', '启动 Codex CLI.cmd');
  if (fs.existsSync(mainCmd)) {
    let ltxt = fs.readFileSync(mainCmd, 'utf8');
    ltxt = ltxt.replace(/^title Codex CLI - .*$/m, 'title Codex CLI - ' + picked.name);
    ltxt = ltxt.replace(/^echo   当前通道: .*$/m, 'echo   当前通道: ' + picked.name + ' (' + picked.model + ')');
    fs.writeFileSync(mainCmd, ltxt, 'utf8');
  }
  console.log(\`\\n✓ 已切换到：\${picked.name} (\${picked.model})，现在双击桌面「启动 Codex CLI.cmd」即可使用！\\n\`);
});
`, 'utf8');
    const switcherBody = [
      '@echo off',
      'chcp 65001 >nul',
      'title 切换 Codex Key 通道',
      'node "%USERPROFILE%\\.codex\\switch-profile.mjs"',
      'pause',
    ].join('\r\n') + '\r\n';
    fs.writeFileSync(switcherCmd, switcherBody, 'utf8');
    console.log(`[codex-setup] 已生成桌面多 Key 切换工具: ${switcherCmd}`);
  }
}
'@

$tmpJs = Join-Path $env:TEMP ("codex-cfg-" + [guid]::NewGuid().ToString('N') + ".cjs")
[System.IO.File]::WriteAllText($tmpJs, $nodeScript, (New-Object System.Text.UTF8Encoding($false)))
try {
    & node $tmpJs
    if ($LASTEXITCODE -ne 0) { Stop-WithError '写入配置失败' }
} finally {
    Remove-Item $tmpJs -Force -ErrorAction SilentlyContinue
}

# 将全部槽位 API Key 同步写入 Windows 用户级环境变量，便于外部终端直接调用
$profilesJsonPath = Join-Path $CodexHome 'profiles.json'
if (Test-Path $profilesJsonPath) {
    $storeObj = Get-Content $profilesJsonPath -Raw -Encoding UTF8 | ConvertFrom-Json
    foreach ($p in $storeObj.profiles) {
        if ($p.apiKey -and $p.envKey) {
            [Environment]::SetEnvironmentVariable($p.envKey, $p.apiKey, 'User')
            Set-Item -Path "Env:$($p.envKey)" -Value $p.apiKey
        }
    }
    Write-Log '已将全部槽位 API Key 写入 Windows 用户级环境变量并生效'
}

# ---------- 5. 严格配置校验与防卡死连通验收 ----------
Write-Log '步骤 5/6：执行 codex --strict-config doctor 与连通验收'
if (Test-Command 'codex') {
    try { & codex --strict-config doctor } catch { Write-Warn2 'doctor 返回非 0，请查看上方输出' }
    if (-not $SkipExecTest) {
        $tmpDir = Join-Path $env:TEMP ("codex-test-" + [guid]::NewGuid().ToString('N'))
        New-Item -ItemType Directory -Path $tmpDir -Force | Out-Null
        try {
            $envMap = @{}
            if (Test-Path $profilesJsonPath) {
                $st = Get-Content $profilesJsonPath -Raw -Encoding UTF8 | ConvertFrom-Json
                foreach ($p in $st.profiles) {
                    if ($p.apiKey -and $p.envKey) { $envMap[$p.envKey] = $p.apiKey }
                }
            }
            $job = Start-Job -ScriptBlock {
                param($WorkDir, $PathVal, $HomeVal, $Vars)
                $env:Path = $PathVal
                if ($HomeVal) { $env:CODEX_HOME = $HomeVal }
                foreach ($k in $Vars.Keys) { Set-Item -Path "Env:$k" -Value $Vars[$k] }
                '' | & codex exec --strict-config --skip-git-repo-check --ephemeral -s read-only -c approval_policy=never -C $WorkDir '请只回复两个字：成功' 2>&1
                return $LASTEXITCODE
            } -ArgumentList $tmpDir, $env:Path, $env:CODEX_HOME, $envMap

            if (Wait-Job -Job $job -Timeout 120) {
                $out = Receive-Job -Job $job
                $out | ForEach-Object { if ($_ -isnot [int]) { Write-Host $_ } }
                $code = ($out | Where-Object { $_ -is [int] } | Select-Object -Last 1)
                if ($code -eq 0) { Write-Log 'codex exec 连通验收通过！' }
                else { Write-Warn2 "codex exec 返回退出码 $code，请确认 API Key 有效且网络通畅" }
            } else {
                Stop-Job -Job $job -ErrorAction SilentlyContinue
                Write-Warn2 'codex exec 验收超过 120 秒超时已自动中止'
            }
            Remove-Job -Job $job -Force -ErrorAction SilentlyContinue
        } catch {
            Write-Warn2 "codex exec 验收未通过: $($_.Exception.Message)"
        } finally {
            Remove-Item $tmpDir -Recurse -Force -ErrorAction SilentlyContinue
        }
    }
}

Write-Log '步骤 6/6：全部完成！双击桌面「启动 Codex CLI.cmd」即可直接开始使用。'
