---
name: codex-deepseek-installer
description: 国内直连一步安装 Codex CLI 与 Codex 桌面端（断点续传 + 文件大小与 SHA256 硬校验），弹出系统原生密文对话框填写火山方舟 Ark 或 DeepSeek 官方 API Key，并配置重启不失效的本机环境变量。适用于 WorkBuddy、Codex、Claude Code、Cursor 等本机 Agent。
---

# Codex CLI + 桌面端 · 国内一步安装 Skill（火山方舟 / DeepSeek 双通道）

## 目标
在国内网络环境下，由本机 Agent 协助用户一次性完成：
1. 自动检测并补装 **Node.js LTS**（国内 `npmmirror` 镜像）与 **Codex CLI**（`@openai/codex`）。
2. 自动从国内开源镜像站以 **断点续传 + 文件大小校验 + SHA256 硬校验** 下载并安装 **Codex 桌面端**（macOS `.dmg` / Windows `.msix`）。
3. 备份并写入**不含任何密钥**的双通道 `~/.codex/config.toml`（同时保留 `ark` 与 `deepseek` 两个 provider）。
4. **弹出系统原生密文填 Key 对话框**（macOS `osascript` / Windows WinForms），让用户亲自粘贴 API Key，避免密钥出现在聊天记录中。
5. 自动写入永久生效的环境变量（macOS 同步配置 `launchctl setenv` + 用户级 `LaunchAgent`；Windows 写入用户级环境变量）。
6. 自动在桌面创建「**启动 Codex CLI**」双击启动工具（macOS 为 `启动 Codex CLI.command`，Windows 为 `启动 Codex CLI.cmd`），执行 `codex --strict-config doctor` 与防卡死 `codex exec`（关闭 stdin + 120s 超时）验收，并尝试启动 Codex 桌面端。

## 安全边界与安装前校验清单
执行脚本前，Agent 与用户可按以下清单独立核对：
1. **密钥隔离**：不要让用户在聊天框粘贴 API Key；脚本通过系统原生密文输入框采集，macOS 仅写入 `~/.codex/env.sh`（`chmod 600`），Windows 仅写入用户级环境变量，绝不写入 `config.toml`、日志或 plist。
2. **安装包完整性硬门禁**：
   - 下载使用 `curl -C -` 断点续传并核对远端 `Content-Length`；Windows 端额外校验 MSIX/ZIP 文件头（`PK`）。
   - 支持通过 `-ExpectedSha256` / `--expected-sha256` 传入用户独立核验的官方哈希；未传时核对校验清单。**任何 SHA256 不匹配或无法获取校验清单时必须硬中止安装并清理临时文件**，绝不安装损坏或未校验的安装包。
   - 国内环境下通过 Microsoft Store / `winget` 安装 Codex 桌面端常遇 `0x80072efd` 网络错误，脚本默认直接下载保留 OpenAI 原始 Store 签名的 MSIX 并在通过 SHA256 硬校验后调用 `Add-AppxPackage` 安装。
3. **修改前必备份**：覆盖 `~/.codex/config.toml` 前自动备份为 `config.toml.bak-YYYYMMDD-HHMMSS`。
4. **权限与兼容性**：
   - 全电脑权限（`sandbox_mode = "danger-full-access"` / `approval_policy = "never"`）默认关闭，仅在用户明确要求时通过 `-FullAccess` / `--full-access` 或弹窗勾选开启。
   - 不写入已弃用字段 `preferred_auth_method`，新装不写 `model_catalog_json`。
   - `codex doctor` 输出 `Model metadata for deepseek-... not found. Defaulting to fallback metadata` 为接入第三方模型的正常提示，不影响使用。

## 默认参数
| 参数 | 可选值 | 默认值 |
| :--- | :--- | :--- |
| 默认通道 | `ark`（火山方舟） / `deepseek`（DeepSeek 官方） | 弹窗让用户二选一（默认 `ark`） |
| 默认模型 | `ark`: `deepseek-v4-1-flash-261214`；`deepseek`: `deepseek-flash` / `deepseek-v4-pro` | 按通道默认 |
| 安装桌面端 | 开启 / 跳过（`--skip-desktop` / `-SkipDesktop`） | **默认开启** |
| 全电脑权限 | 关闭 / 开启（`--full-access` / `-FullAccess`） | 关闭 |

## 执行命令

### macOS（Apple Silicon / Intel）
```bash
bash scripts/install-codex-deepseek.sh
```
常用可选参数：`--provider ark|deepseek`、`--expected-sha256 <SHA256>`、`--skip-desktop`、`--full-access`、`--no-launch`、`--no-desktop-shortcut`。

### Windows（x64）
```powershell
powershell -ExecutionPolicy Bypass -File .\scripts\install-codex-deepseek.ps1
```
常用可选参数：`-Provider ark|deepseek`、`-ExpectedSha256 <SHA256>`、`-SkipDesktop`、`-FullAccess`、`-NonInteractive`、`-NoLaunch`、`-NoDesktopShortcut`。

> **桌面端启动说明**：在 Agent 自动化/后台会话中，Windows 可能隔离 GUI 启动（进程未驻留），脚本会自动检测并在必要时提示用户从「开始菜单」搜索 **Codex / ChatGPT** 手动打开。

## 国内镜像源说明
- **Node.js LTS**：`https://npmmirror.com/mirrors/node`
- **Codex CLI (`@openai/codex`)**：`https://registry.npmmirror.com`
- **Codex 桌面端镜像**（开源零修改，保留官方签名，仓库 `https://github.com/Wangnov/codex-app-mirror`）：
  - macOS Apple 芯片：`https://codexapp.agentsmirror.com/latest/mac-arm64`
  - macOS Intel：`https://codexapp.agentsmirror.com/latest/mac-intel`
  - Windows x64：`https://codexapp.agentsmirror.com/latest/win-x64`
  - 校验清单：`https://codexapp.agentsmirror.com/latest/checksums`

## 执行完成后向用户汇报
1. Codex CLI 版本、桌面「启动 Codex CLI」启动工具路径，以及 Codex 桌面端安装与校验状态（若自动化会话未拉起窗口，提醒手动从开始菜单/应用程序打开）；
2. 当前默认通道、模型、是否开启全电脑权限以及 `config.toml` 备份路径（不输出任何密钥）；
3. `codex --strict-config doctor` 与 `codex exec` 验收结果；
4. 若开启了全电脑权限且为 macOS，提醒在「完全磁盘访问权限」面板勾选 `Codex.app` 和终端后重启生效。
