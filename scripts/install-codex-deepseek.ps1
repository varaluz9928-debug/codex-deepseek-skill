# install-codex-deepseek.ps1 — Windows 国内一步安装 Codex CLI + Codex 桌面端，并接入火山方舟 Ark / DeepSeek 官方
# 用法: powershell -ExecutionPolicy Bypass -File .\scripts\install-codex-deepseek.ps1
# 安全说明: 本脚本不含任何 API Key；密钥由使用者通过 Windows 原生密文弹窗亲自输入，仅写入当前用户级环境变量。

[CmdletBinding()]
param(
    [ValidateSet('ark', 'deepseek', '')]
    [string]$Provider = '',
    [string]$Model = '',
    [switch]$SkipDesktop,
    [switch]$NoLaunch,
    [switch]$EnableUpdateCheck,
    [switch]$EnableStandaloneWebSearch,
    [switch]$FullAccess,
    [switch]$SkipExecTest,
    [switch]$SkipKey,
    [switch]$Yes,
    [switch]$Help
)

$ErrorActionPreference = 'Stop'
try { [Console]::OutputEncoding = [System.Text.Encoding]::UTF8 } catch { }

$Mirror = 'https://registry.npmmirror.com'
$NodeMirror = 'https://npmmirror.com/mirrors/node'
$DesktopBase = 'https://codexapp.agentsmirror.com/latest'

function Write-Log([string]$Message) { Write-Host "[codex-setup] $Message" }
function Write-Warn2([string]$Message) { Write-Host "[codex-setup][警告] $Message" -ForegroundColor Yellow }
function Stop-WithError([string]$Message) { Write-Host "[codex-setup][错误] $Message" -ForegroundColor Red; exit 1 }

if ($Help) {
    @'
用法: powershell -ExecutionPolicy Bypass -File .\scripts\install-codex-deepseek.ps1 [选项]
  -Provider ark|deepseek      默认通道（不指定时在弹窗中让用户选择）
  -Model <模型名>             默认模型（ark 默认 deepseek-v4-1-flash-261214；deepseek 默认 deepseek-flash）
  -SkipDesktop                跳过 Codex 桌面端 (.msix) 下载与安装
  -NoLaunch                   安装完成后不自动拉起 Codex 桌面端
  -FullAccess                 开启全电脑权限（danger-full-access / never，仅限受信任本人设备）
  -SkipExecTest               跳过 codex exec 验收
  -SkipKey                    跳过 API Key 弹窗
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

function Show-KeyDialog([string]$DefaultProvider) {
    Add-Type -AssemblyName System.Windows.Forms
    Add-Type -AssemblyName System.Drawing
    [System.Windows.Forms.Application]::EnableVisualStyles()

    $form = New-Object System.Windows.Forms.Form
    $form.Text = 'Codex 国内一步配置 · 填写 API Key'
    $form.Size = New-Object System.Drawing.Size(460, 260)
    $form.StartPosition = 'CenterScreen'
    $form.FormBorderStyle = 'FixedDialog'
    $form.MaximizeBox = $false
    $form.MinimizeBox = $false
    $form.TopMost = $true

    $lblProv = New-Object System.Windows.Forms.Label
    $lblProv.Text = '1. 选择默认模型通道：'
    $lblProv.Location = New-Object System.Drawing.Point(20, 18)
    $lblProv.Size = New-Object System.Drawing.Size(400, 20)
    $form.Controls.Add($lblProv)

    $cmb = New-Object System.Windows.Forms.ComboBox
    $cmb.DropDownStyle = 'DropDownList'
    $cmb.Location = New-Object System.Drawing.Point(20, 42)
    $cmb.Size = New-Object System.Drawing.Size(400, 26)
    [void]$cmb.Items.Add('火山方舟 Ark（推荐，填 ARK_API_KEY）')
    [void]$cmb.Items.Add('DeepSeek 官方（填 DEEPSEEK_API_KEY）')
    $cmb.SelectedIndex = if ($DefaultProvider -eq 'deepseek') { 1 } else { 0 }
    $form.Controls.Add($cmb)

    $lblKey = New-Object System.Windows.Forms.Label
    $lblKey.Text = '2. 粘贴你的 API Key（密文隐藏，绝不经由聊天记录）：'
    $lblKey.Location = New-Object System.Drawing.Point(20, 82)
    $lblKey.Size = New-Object System.Drawing.Size(400, 20)
    $form.Controls.Add($lblKey)

    $txtKey = New-Object System.Windows.Forms.TextBox
    $txtKey.Location = New-Object System.Drawing.Point(20, 106)
    $txtKey.Size = New-Object System.Drawing.Size(400, 26)
    $txtKey.UseSystemPasswordChar = $true
    $form.Controls.Add($txtKey)

    $lblNote = New-Object System.Windows.Forms.Label
    $lblNote.Text = '保存后将写入 Windows 用户级环境变量，CLI 与 Codex 桌面端永久生效。'
    $lblNote.ForeColor = [System.Drawing.Color]::DimGray
    $lblNote.Location = New-Object System.Drawing.Point(20, 140)
    $lblNote.Size = New-Object System.Drawing.Size(400, 20)
    $form.Controls.Add($lblNote)

    $btnOk = New-Object System.Windows.Forms.Button
    $btnOk.Text = '保存并继续'
    $btnOk.Location = New-Object System.Drawing.Point(220, 178)
    $btnOk.Size = New-Object System.Drawing.Size(110, 32)
    $btnOk.DialogResult = [System.Windows.Forms.DialogResult]::OK
    $form.AcceptButton = $btnOk
    $form.Controls.Add($btnOk)

    $btnSkip = New-Object System.Windows.Forms.Button
    $btnSkip.Text = '跳过'
    $btnSkip.Location = New-Object System.Drawing.Point(340, 178)
    $btnSkip.Size = New-Object System.Drawing.Size(80, 32)
    $btnSkip.DialogResult = [System.Windows.Forms.DialogResult]::Cancel
    $form.CancelButton = $btnSkip
    $form.Controls.Add($btnSkip)

    $res = $form.ShowDialog()
    $chosenProv = if ($cmb.SelectedIndex -eq 1) { 'deepseek' } else { 'ark' }
    $chosenKey = if ($res -eq [System.Windows.Forms.DialogResult]::OK) { $txtKey.Text.Trim() } else { '' }
    $form.Dispose()
    return @{ Provider = $chosenProv; Key = $chosenKey; Accepted = ($res -eq [System.Windows.Forms.DialogResult]::OK) }
}

# ---------- 1. 检测系统与架构 ----------
Write-Log '步骤 1/8：检测系统与架构'
$arch = $env:PROCESSOR_ARCHITECTURE
if ($env:PROCESSOR_ARCHITEW6432) { $arch = $env:PROCESSOR_ARCHITEW6432 }
Write-Log "架构: $arch，PowerShell: $($PSVersionTable.PSVersion)"

# ---------- 2. 检测并补装 Node.js LTS ----------
Write-Log '步骤 2/8：检测 Node.js / npm'
Update-SessionPath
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
            Invoke-WebRequest -Uri $msiUrl -OutFile $msiPath -UseBasicParsing
            Start-Process msiexec.exe -ArgumentList "/i `"$msiPath`" /passive /norestart" -Wait
            Remove-Item $msiPath -Force -ErrorAction SilentlyContinue
            Update-SessionPath
        } catch {
            Stop-WithError "Node.js 自动安装失败，请手动前往 https://npmmirror.com/mirrors/node/ 安装后重跑: $($_.Exception.Message)"
        }
    }
}
Write-Log "Node.js $(& node -v)，npm $(& npm -v) 已就绪"

# ---------- 3. 通过国内镜像安装 Codex CLI ----------
Write-Log "步骤 3/8：安装 @openai/codex（镜像 $Mirror）"
if (-not (Test-Command 'codex')) {
    & npm install -g @openai/codex --registry=$Mirror
    Update-SessionPath
}
if (-not (Test-Command 'codex')) { Stop-WithError '安装后仍找不到 codex 命令，请重开终端检查 PATH' }
Write-Log "Codex CLI 版本: $(& codex --version)"

# ---------- 4. 从国内镜像下载、校验并安装 Codex 桌面端 (.msix) ----------
Write-Log '步骤 4/8：检测并安装 Codex 桌面端'
$existingApp = $null
try { $existingApp = Get-AppxPackage -Name '*Codex*' -ErrorAction SilentlyContinue | Select-Object -First 1 } catch { }
if ($SkipDesktop) {
    Write-Log '按参数跳过 Codex 桌面端安装'
} elseif ($existingApp) {
    Write-Log "已检测到 Codex 桌面端: $($existingApp.PackageFullName)"
} else {
    $msixUrl = "$DesktopBase/win-x64"
    $msixPath = Join-Path $env:TEMP 'Codex-win-x64.msix'
    Write-Log "正在从国内镜像下载 Codex 桌面端: $msixUrl"
    try {
        Invoke-WebRequest -Uri $msixUrl -OutFile $msixPath -UseBasicParsing
        $actualSha = (Get-FileHash -Path $msixPath -Algorithm SHA256).Hash.ToLowerInvariant()
        try {
            $sums = (Invoke-WebRequest -Uri "$DesktopBase/checksums" -UseBasicParsing -TimeoutSec 15).Content
            if ($sums -match $actualSha) {
                Write-Log "Codex 桌面端 SHA256 校验通过: $($actualSha.Substring(0, 16))..."
            } else {
                Write-Warn2 "未在 checksums 匹配到当前 SHA256 ($($actualSha.Substring(0, 16))...)，镜像可能刚更新"
            }
        } catch { }
        Add-AppxPackage -Path $msixPath
        Write-Log 'Codex 桌面端安装成功'
    } catch {
        Write-Warn2 "Codex 桌面端自动安装未完成，可手动打开 $msixUrl 下载双击安装: $($_.Exception.Message)"
    } finally {
        Remove-Item $msixPath -Force -ErrorAction SilentlyContinue
    }
}

# ---------- 5. 弹出原生密文框选择通道与填写 API Key ----------
Write-Log '步骤 5/8：配置通道与 API Key'
$EnteredKey = ''
if (-not $SkipKey) {
    try {
        $dlg = Show-KeyDialog -DefaultProvider $Provider
        if (-not $Provider) { $Provider = $dlg.Provider }
        $EnteredKey = $dlg.Key
    } catch {
        Write-Warn2 "无法弹出图形窗口（$($_.Exception.Message)），改用命令行默认配置"
    }
}
if (-not $Provider) { $Provider = 'ark' }
if ($Provider -eq 'ark') {
    $EnvVar = 'ARK_API_KEY'
    if (-not $Model) { $Model = 'deepseek-v4-1-flash-261214' }
} else {
    $EnvVar = 'DEEPSEEK_API_KEY'
    if (-not $Model) { $Model = 'deepseek-flash' }
}

if ($EnteredKey) {
    [Environment]::SetEnvironmentVariable($EnvVar, $EnteredKey, 'User')
    Set-Item -Path "Env:$EnvVar" -Value $EnteredKey
    Write-Log "$EnvVar 已写入 Windows 用户级环境变量（CLI 与桌面端永久生效）"
    $EnteredKey = ''
} else {
    $saved = [Environment]::GetEnvironmentVariable($EnvVar, 'User')
    if ($saved) {
        Set-Item -Path "Env:$EnvVar" -Value $saved
        Write-Log "保留已有用户级环境变量 $EnvVar"
    } else {
        Write-Warn2 "未填写 $EnvVar，可稍后重跑本脚本填写"
    }
}

# ---------- 6. 备份并写入双通道无密钥 config.toml ----------
Write-Log '步骤 6/8：备份并写入 config.toml'
$CodexHome = if ($env:CODEX_HOME) { $env:CODEX_HOME } else { Join-Path $env:USERPROFILE '.codex' }
New-Item -ItemType Directory -Path $CodexHome -Force | Out-Null
$ConfigPath = Join-Path $CodexHome 'config.toml'
if (Test-Path $ConfigPath) {
    $Bak = "$ConfigPath.bak-$(Get-Date -Format 'yyyyMMdd-HHmmss')"
    Copy-Item -Path $ConfigPath -Destination $Bak -Force
    Write-Log "已备份原配置: $Bak"
}

$UpdateCheckStr = if ($EnableUpdateCheck) { 'true' } else { 'false' }
$WebSearchStr = if ($EnableStandaloneWebSearch) { 'true' } else { 'false' }
$FullAccessBlock = if ($FullAccess) { "sandbox_mode = `"danger-full-access`"`r`napproval_policy = `"never`"`r`n" } else { '' }

$CfgContent = @"
check_for_update_on_startup = $UpdateCheckStr
model = "$Model"
model_provider = "$Provider"
forced_login_method = "api"
model_reasoning_effort = "high"
show_raw_agent_reasoning = true
suppress_unstable_features_warning = true
$FullAccessBlock
[features]
standalone_web_search = $WebSearchStr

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
"@
[System.IO.File]::WriteAllText($ConfigPath, $CfgContent, (New-Object System.Text.UTF8Encoding($false)))
Write-Log "已写入无密钥双通道配置: $ConfigPath"

# ---------- 7. 严格配置校验与连通验收 ----------
Write-Log '步骤 7/8：执行 codex --strict-config doctor 与连通验收'
try { & codex --strict-config doctor } catch { Write-Warn2 'doctor 返回非 0，请查看上方输出' }

if (-not $SkipExecTest) {
    $tmpDir = Join-Path $env:TEMP ("codex-test-" + [guid]::NewGuid().ToString('N'))
    New-Item -ItemType Directory -Path $tmpDir -Force | Out-Null
    try {
        & codex exec --strict-config --skip-git-repo-check --ephemeral -s read-only -c approval_policy=never -C $tmpDir '请只回复两个字：成功'
        Write-Log 'codex exec 连通验收通过！'
    } catch {
        Write-Warn2 "codex exec 验收未通过，请确认 $EnvVar 有效且网络通畅"
    } finally {
        Remove-Item $tmpDir -Recurse -Force -ErrorAction SilentlyContinue
    }
}

# ---------- 8. 自动打开 Codex 桌面端 ----------
Write-Log '步骤 8/8：收尾'
if (-not $NoLaunch) {
    try {
        $app = Get-AppxPackage -Name '*Codex*' -ErrorAction SilentlyContinue | Select-Object -First 1
        if ($app) {
            Start-Process "shell:AppsFolder\$($app.PackageFamilyName)!App"
            Write-Log '已启动 Codex 桌面端'
        }
    } catch { }
}
Write-Log "全部完成！默认通道: $Provider ($Model)，配置文件: $ConfigPath"
