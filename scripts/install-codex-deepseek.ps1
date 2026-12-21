# install-codex-deepseek.ps1 — Windows 国内一步安装 Codex CLI + Codex 桌面端，并接入火山方舟 Ark / DeepSeek 官方
# 用法: powershell -ExecutionPolicy Bypass -File .\scripts\install-codex-deepseek.ps1
# 安全说明: 本脚本不含任何 API Key；密钥由使用者通过 Windows 原生密文弹窗亲自输入，仅写入当前用户级环境变量。

[CmdletBinding()]
param(
    [ValidateSet('ark', 'deepseek', '')]
    [string]$Provider = '',
    [string]$Model = '',
    [string]$ExpectedSha256 = '',
    [switch]$SkipDesktop,
    [switch]$NoLaunch,
    [switch]$NoDesktopShortcut,
    [switch]$EnableUpdateCheck,
    [switch]$EnableStandaloneWebSearch,
    [switch]$FullAccess,
    [switch]$SkipExecTest,
    [switch]$SkipKey,
    [switch]$NonInteractive,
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
  -ExpectedSha256 <SHA256>    可选：指定独立来源的官方 MSIX SHA256 进行强比对
  -SkipDesktop                跳过 Codex 桌面端 (.msix) 下载与安装
  -NoLaunch                   安装完成后不自动拉起 Codex 桌面端
  -NoDesktopShortcut          不在桌面创建「启动 Codex CLI」快捷启动工具
  -FullAccess                 开启全电脑权限（danger-full-access / never，仅限受信任本人设备）
  -SkipExecTest               跳过 codex exec 验收
  -SkipKey                    跳过 API Key 弹窗
  -NonInteractive             非交互/Agent 模式（不弹 GUI 窗，不等待 stdin）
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
                if ($ExpectedBytes -le 0 -or $actualBytes -eq $ExpectedBytes) {
                    return $actualBytes
                }
                Write-Warn2 "下载字节数不完整（期望 $ExpectedBytes，实际 $actualBytes），准备续传重试..."
            } else {
                Write-Warn2 "curl.exe 下载中断（退出码 $LASTEXITCODE），准备重试..."
            }
            Start-Sleep -Seconds 3
        }
        throw "下载多次重试后仍未完整完成：$Url"
    } else {
        Write-Warn2 '未检测到 curl.exe，回退使用 Invoke-WebRequest（大文件可能较慢）'
        Invoke-WebRequest -Uri $Url -OutFile $OutFile -UseBasicParsing
        $actualBytes = (Get-Item $OutFile).Length
        if ($ExpectedBytes -gt 0 -and $actualBytes -ne $ExpectedBytes) {
            throw "下载文件被截断（期望 $ExpectedBytes 字节，实际 $actualBytes 字节）"
        }
        return $actualBytes
    }
}

function Show-KeyDialog([string]$DefaultProvider, [bool]$DefaultFullAccess) {
    Add-Type -AssemblyName System.Windows.Forms
    Add-Type -AssemblyName System.Drawing
    [System.Windows.Forms.Application]::EnableVisualStyles()

    $form = New-Object System.Windows.Forms.Form
    $form.Text = 'Codex 国内一步配置 · 填写 API Key'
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
    [void]$cmb.Items.Add('火山方舟 Ark（推荐，填 ARK_API_KEY）')
    [void]$cmb.Items.Add('DeepSeek 官方（填 DEEPSEEK_API_KEY）')
    $cmb.SelectedIndex = if ($DefaultProvider -eq 'deepseek') { 1 } else { 0 }
    $form.Controls.Add($cmb)

    $lblKey = New-Object System.Windows.Forms.Label
    $lblKey.Text = '2. 粘贴你的 API Key（密文隐藏，绝不经由聊天记录）：'
    $lblKey.Location = New-Object System.Drawing.Point(20, 82)
    $lblKey.Size = New-Object System.Drawing.Size(420, 20)
    $form.Controls.Add($lblKey)

    $txtKey = New-Object System.Windows.Forms.TextBox
    $txtKey.Location = New-Object System.Drawing.Point(20, 106)
    $txtKey.Size = New-Object System.Drawing.Size(420, 26)
    $txtKey.UseSystemPasswordChar = $true
    $form.Controls.Add($txtKey)

    $chkFull = New-Object System.Windows.Forms.CheckBox
    $chkFull.Text = '开启全电脑权限（danger-full-access / never，仅限本人设备）'
    $chkFull.Location = New-Object System.Drawing.Point(20, 144)
    $chkFull.Size = New-Object System.Drawing.Size(420, 24)
    $chkFull.Checked = $DefaultFullAccess
    $form.Controls.Add($chkFull)

    $lblNote = New-Object System.Windows.Forms.Label
    $lblNote.Text = '保存后将写入 Windows 用户级环境变量，CLI 与 Codex 桌面端永久生效。'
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
    $chosenProv = if ($cmb.SelectedIndex -eq 1) { 'deepseek' } else { 'ark' }
    $chosenKey = if ($res -eq [System.Windows.Forms.DialogResult]::OK) { $txtKey.Text.Trim() } else { '' }
    $chosenFull = $chkFull.Checked
    $form.Dispose()
    return @{ Provider = $chosenProv; Key = $chosenKey; FullAccess = $chosenFull; Accepted = ($res -eq [System.Windows.Forms.DialogResult]::OK) }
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

# ---------- 3. 通过国内镜像安装 Codex CLI ----------
Write-Log "步骤 3/8：安装 @openai/codex（镜像 $Mirror）"
if (-not (Test-Command 'codex')) {
    & npm install -g @openai/codex --registry=$Mirror
    Update-SessionPath
}
if (-not (Test-Command 'codex')) { Stop-WithError '安装后仍找不到 codex 命令，请重开终端检查 PATH' }
Write-Log "Codex CLI 版本: $(& codex --version)"

# ---------- 4. 从国内镜像下载、强校验并安装 Codex 桌面端 (.msix) ----------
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
    $installSucceeded = $false
    try {
        $expectedSize = Get-RemoteContentLength -Url $msixUrl
        if ($expectedSize -gt 0) {
            Write-Log "远端安装包大小: $([math]::Round($expectedSize / 1MB, 1)) MB ($expectedSize 字节)"
        }
        $actualSize = Invoke-ResumableDownload -Url $msixUrl -OutFile $msixPath -ExpectedBytes $expectedSize
        if ($actualSize -lt 50MB) {
            throw "下载文件异常过小（$actualSize 字节），已中止安装"
        }
        # 校验 MSIX ZIP 魔数 (PK)
        $fs = [System.IO.File]::OpenRead($msixPath)
        $head = New-Object byte[] 2
        [void]$fs.Read($head, 0, 2)
        $fs.Close()
        if ($head[0] -ne 0x50 -or $head[1] -ne 0x4B) {
            throw '下载文件不是有效的 MSIX/ZIP 包（文件头校验失败），已中止安装'
        }
        # 强 SHA256 校验：不匹配则硬中止，绝不安装未通过校验的安装包
        $actualSha = (Get-FileHash -Path $msixPath -Algorithm SHA256).Hash.ToLowerInvariant()
        if ($ExpectedSha256) {
            if ($actualSha -ne $ExpectedSha256.Trim().ToLowerInvariant()) {
                throw "SHA256 与用户指定独立哈希不匹配（期望: $ExpectedSha256，实际: $actualSha），已硬中止安装"
            }
            Write-Log "Codex 桌面端 SHA256 已通过用户独立哈希校验: $($actualSha.Substring(0, 16))..."
        } else {
            $sums = ''
            try { $sums = (Invoke-WebRequest -Uri "$DesktopBase/checksums" -UseBasicParsing -TimeoutSec 20).Content } catch { }
            if (-not $sums -or ($sums -notmatch '[a-fA-F0-9]{64}')) {
                throw "无法获取校验清单，出于安全考虑已中止桌面端安装（当前文件 SHA256: $actualSha）"
            }
            if ($sums -notmatch $actualSha) {
                throw "SHA256 校验失败（实际: $actualSha），文件可能被截断或镜像未同步完成，已硬中止安装"
            }
            Write-Log "Codex 桌面端大小与 SHA256 校验通过: $($actualSha.Substring(0, 16))..."
        }
        Add-AppxPackage -Path $msixPath
        $installSucceeded = $true
        Write-Log 'Codex 桌面端安装成功'
    } catch {
        Write-Warn2 "Codex 桌面端安装已中止（CLI 配置将继续）: $($_.Exception.Message)"
        Write-Warn2 "如需手动安装，请使用 curl.exe -fL --retry 8 -C - -o Codex-win-x64.msix $msixUrl 下载并核对 SHA256 后双击安装。"
    } finally {
        if ($installSucceeded -or (Test-Path $msixPath)) {
            Remove-Item $msixPath -Force -ErrorAction SilentlyContinue
        }
    }
}

# ---------- 5. 弹出原生密文框选择通道与填写 API Key ----------
Write-Log '步骤 5/8：配置通道与 API Key'
$EnteredKey = ''
if (-not $SkipKey -and -not $NonInteractive) {
    try {
        $dlg = Show-KeyDialog -DefaultProvider $Provider -DefaultFullAccess ([bool]$FullAccess)
        if (-not $Provider) { $Provider = $dlg.Provider }
        if ($dlg.FullAccess) { $FullAccess = $true }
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

# ---------- 7. 严格配置校验与防卡死连通验收 ----------
Write-Log '步骤 7/8：执行 codex --strict-config doctor 与连通验收'
try { & codex --strict-config doctor } catch { Write-Warn2 'doctor 返回非 0，请查看上方输出' }

if (-not $SkipExecTest) {
    $tmpDir = Join-Path $env:TEMP ("codex-test-" + [guid]::NewGuid().ToString('N'))
    New-Item -ItemType Directory -Path $tmpDir -Force | Out-Null
    try {
        # 显式关闭 stdin（通过管道传入空串）并加 120s 超时，防止非交互/Agent 会话永久挂起
        $job = Start-Job -ScriptBlock {
            param($WorkDir, $PathVal, $ArkVal, $DsVal, $HomeVal)
            $env:Path = $PathVal
            if ($ArkVal) { $env:ARK_API_KEY = $ArkVal }
            if ($DsVal) { $env:DEEPSEEK_API_KEY = $DsVal }
            if ($HomeVal) { $env:CODEX_HOME = $HomeVal }
            '' | & codex exec --strict-config --skip-git-repo-check --ephemeral -s read-only -c approval_policy=never -C $WorkDir '请只回复两个字：成功' 2>&1
            return $LASTEXITCODE
        } -ArgumentList $tmpDir, $env:Path, $env:ARK_API_KEY, $env:DEEPSEEK_API_KEY, $env:CODEX_HOME

        if (Wait-Job -Job $job -Timeout 120) {
            $out = Receive-Job -Job $job
            $out | ForEach-Object { if ($_ -isnot [int]) { Write-Host $_ } }
            $code = ($out | Where-Object { $_ -is [int] } | Select-Object -Last 1)
            if ($code -eq 0) {
                Write-Log 'codex exec 连通验收通过！'
            } else {
                Write-Warn2 "codex exec 返回退出码 $code，请确认 $EnvVar 有效且网络通畅"
            }
        } else {
            Stop-Job -Job $job -ErrorAction SilentlyContinue
            Write-Warn2 'codex exec 验收超过 120 秒超时已自动中止，请手动执行："" | codex exec "回复成功"'
        }
        Remove-Job -Job $job -Force -ErrorAction SilentlyContinue
    } catch {
        Write-Warn2 "codex exec 验收未通过，请确认 $EnvVar 有效且网络通畅: $($_.Exception.Message)"
    } finally {
        Remove-Item $tmpDir -Recurse -Force -ErrorAction SilentlyContinue
    }
}

# ---------- 8. 创建桌面 Codex CLI 启动工具并打开 Codex 桌面端 ----------
Write-Log '步骤 8/8：创建桌面 CLI 启动工具并收尾'
if (-not $NoDesktopShortcut) {
    try {
        $desktopDir = [Environment]::GetFolderPath('Desktop')
        if ($desktopDir -and (Test-Path $desktopDir)) {
            $launcherPath = Join-Path $desktopDir '启动 Codex CLI.cmd'
            $launcherBody = @"
@echo off
chcp 65001 >nul
title Codex CLI
set "PATH=%APPDATA%\npm;%PATH%"
cd /d "%USERPROFILE%"
echo ========================================
echo   Codex CLI 已就绪（按 Ctrl+C 可退出）
echo ========================================
call codex
if errorlevel 1 (
  echo.
  echo [提示] Codex CLI 已退出，请检查上方输出。
  pause
)
"@
            [System.IO.File]::WriteAllText($launcherPath, $launcherBody, (New-Object System.Text.UTF8Encoding($false)))
            Write-Log "已在桌面创建 Codex CLI 启动工具: $launcherPath"
        }
    } catch {
        Write-Warn2 "创建桌面 Codex CLI 启动工具失败: $($_.Exception.Message)"
    }
}
if (-not $NoLaunch) {
    $app = $null
    try { $app = Get-AppxPackage -Name '*Codex*' -ErrorAction SilentlyContinue | Select-Object -First 1 } catch { }
    if ($app) {
        $launched = $false
        try {
            Start-Process "shell:AppsFolder\$($app.PackageFamilyName)!App" -ErrorAction Stop
            Start-Sleep -Seconds 2
            if (Get-Process -ErrorAction SilentlyContinue | Where-Object { $_.ProcessName -match 'Codex|ChatGPT' }) {
                $launched = $true
            }
        } catch { }
        if ($launched) {
            Write-Log '已启动 Codex 桌面端'
        } else {
            Write-Warn2 'Codex 桌面端已安装完成，但当前自动化会话未能直接拉起窗口；请从 Windows「开始菜单」搜索「Codex」或「ChatGPT」手动打开。'
        }
    }
}
Write-Log "全部完成！默认通道: $Provider ($Model)，配置文件: $ConfigPath"
