---
name: codex-deepseek-installer
description: 国内直连一步安装 Codex CLI 与 Codex 桌面端（国内开源镜像 + SHA256 校验），自动弹出系统原生密文对话框供用户填写火山方舟 Ark 或 DeepSeek 官方 API Key，并配置重启不失效的本机环境变量。适用于 WorkBuddy、Codex、Claude Code、Cursor 等本机 Agent。
---

# Codex CLI + 桌面端 · 国内一步安装 Skill（火山方舟 / DeepSeek 双通道）

## 目标
在国内网络环境下，由本机 Agent（如 WorkBuddy）一次性替用户完成：
1. 自动检测并补装 **Node.js LTS**（走国内 `npmmirror` 镜像）与 **Codex CLI**（`@openai/codex`）。
2. 自动从国内开源镜像站下载并安装 **Codex 桌面端**（macOS `.dmg` / Windows `.msix`），并核对官方 `SHA256`。
3. 备份并写入**不含任何密钥**的双通道 `~/.codex/config.toml`（同时保留 `ark` 与 `deepseek` 两个 provider）。
4. **弹出系统原生密文填 Key 对话框**（macOS `osascript` / Windows WinForms），让用户直接粘贴 API Key，全程不经由聊天框。
5. 自动写入永久生效的环境变量（macOS 同步配置 `launchctl setenv` + 用户级 `LaunchAgent`，重启电脑桌面端也不掉 Key；Windows 写入用户级环境变量）。
6. 执行 `codex --strict-config doctor` 与 `codex exec` 绿灯验收，并自动打开 Codex 桌面端。

## 强制安全红线（不可违背）
1. **绝不要求用户在聊天框发送 API Key**：必须调用脚本弹出的本机系统原生密文输入框，让用户亲自粘贴。
2. **零明文泄漏**：绝不把 API Key 写入 `config.toml`、脚本、日志、plist 或终端回显；macOS 仅存 `~/.codex/env.sh`（`chmod 600`），Windows 仅存用户级环境变量。
3. **修改前必备份**：覆盖 `~/.codex/config.toml` 前必须备份为 `config.toml.bak-YYYYMMDD-HHMMSS`。
4. **不绕过系统安全机制**：全电脑权限（`sandbox_mode = "danger-full-access"` / `approval_policy = "never"`）默认关闭，仅在用户明确要求时开启；严禁任何绕过 macOS SIP/TCC 或 Windows UAC 的操作。
5. **不写入已弃用字段**：不要写 `preferred_auth_method`；新装不写 `model_catalog_json`。

## 默认参数
| 参数 | 可选值 | 默认值 |
| :--- | :--- | :--- |
| 默认通道 | `ark`（火山方舟） / `deepseek`（DeepSeek 官方） | 弹窗让用户二选一（默认 `ark`） |
| 默认模型 | `ark`: `deepseek-v4-1-flash-261214`；`deepseek`: `deepseek-flash` / `deepseek-v4-pro` | 按通道默认 |
| 安装桌面端 | 开启 / 跳过（`--skip-desktop` / `-SkipDesktop`） | **默认开启** |
| 全电脑权限 | 关闭 / 开启（`--full-access` / `-FullAccess`） | 关闭 |

## 执行命令（Agent 直接调用）

### macOS（Apple Silicon / Intel）
```bash
bash scripts/install-codex-deepseek.sh
```
常用可选参数：
- 指定通道：`--provider ark` 或 `--provider deepseek`
- 跳过桌面端：`--skip-desktop`
- 开启全电脑权限（仅用户明确要求时）：`--full-access`

### Windows（x64）
```powershell
powershell -ExecutionPolicy Bypass -File .\scripts\install-codex-deepseek.ps1
```
常用可选参数：
- 指定通道：`-Provider ark` 或 `-Provider deepseek`
- 跳过桌面端：`-SkipDesktop`
- 开启全电脑权限（仅用户明确要求时）：`-FullAccess`

## 国内镜像源说明
- **Node.js LTS**：`https://npmmirror.com/mirrors/node`
- **Codex CLI (`@openai/codex`)**：`https://registry.npmmirror.com`
- **Codex 桌面端镜像**（开源零修改，含 SHA256 校验）：
  - macOS Apple 芯片：`https://codexapp.agentsmirror.com/latest/mac-arm64`
  - macOS Intel：`https://codexapp.agentsmirror.com/latest/mac-intel`
  - Windows x64：`https://codexapp.agentsmirror.com/latest/win-x64`
  - 校验文件：`https://codexapp.agentsmirror.com/latest/checksums`

## 执行完成后向用户汇报
仅汇报：
1. Codex CLI 版本与 Codex 桌面端安装状态；
2. 当前默认通道、模型与 `config.toml` 备份路径（不输出任何密钥）；
3. `codex --strict-config doctor` 与 `codex exec` 验收结果；
4. 若开启了全电脑权限且为 macOS，提醒用户在已打开的「完全磁盘访问权限」面板勾选 `Codex.app` 和终端并重启一次生效。
