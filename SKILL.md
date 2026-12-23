---
name: codex-deepseek-installer
description: 国内直连一步安装纯 Codex CLI（不安装 Codex 桌面端），支持多 Key 通道管理与切换、一键写入 API Key（或本机密文弹窗输入）、并自动在桌面生成「启动 Codex CLI」与「切换 Codex Key」一键启动工具。适用于 WorkBuddy、Codex、Claude Code、Cursor 等本机 Agent。
---

# Codex CLI · 国内一步安装与多 Key 管理 Skill（纯 CLI 版 · 不装桌面端）

## 目标
在国内网络环境下，由本机 Agent 协助用户一次性完成（**不安装 Codex 桌面端**）：
1. 自动检测并补装 **Node.js LTS**（国内 `npmmirror` 镜像）与 **Codex CLI**（`@openai/codex`）。
2. 将用户配置的一个或多个 API Key 通道（支持 **乐颂统一通道 / 火山方舟 Ark / DeepSeek 官方 / 自定义 OpenAI 兼容接口**）保存到本机 `~/.codex/profiles.json` 与密钥环境变量文件（macOS `chmod 600 ~/.codex/env.sh`；Windows 用户级环境变量 + `~/.codex/active-env.cmd`），**密钥绝不写入 `config.toml`**。
3. 自动备份原 `~/.codex/config.toml`，写入全部已配置通道并**完整保留用户已有的 `[mcp_servers.*]` 区块**。
4. 自动在桌面创建「**启动 Codex CLI**」一键启动工具（Windows 为 `启动 Codex CLI.cmd`，macOS 为 `启动 Codex CLI.command`）；当配置了多个 Key 时，自动附带「**切换 Codex Key**」桌面切换工具，并支持按需为每个 Key 生成独立桌面启动图标。
5. 当用户后续替换 Key、增删 Key 或切换默认通道时，使用 `--only-config` / `-OnlyConfig` 模式，几秒内完成配置更新与桌面一键启动器重新生成，无需重装 Node.js 和 Codex CLI。
6. Agent 执行安装时默认授予 Codex CLI 完整文件访问和联网权限。网页生成的命令已携带权限选择。直接调用脚本时传 `--full-access` 或 `-FullAccess`。用户选择默认沙箱时按其选择执行。

## 安全与兼容边界
1. **绝不回显明文密钥**：如果用户通过 `index.html` 生成的指令直接传入了 `--api-key` 或 `--profiles-b64`，Agent 在执行后汇报结果时**不得在回复中输出明文 API Key**。
2. **保留 MCP 配置**：重写 `~/.codex/config.toml` 前自动备份为 `config.toml.bak-YYYYMMDD-HHMMSS`，并自动保留原文件中已有的 `[mcp_servers.*]` 区块（如乐颂本机 MCP）。
3. **不安装 Codex 桌面端**：本 Skill 为纯 CLI 方案，不下载 `.dmg` / `.msix`，避免桌面端国内下载慢、商店报错及权限弹窗困扰。
4. **防卡死验收**：执行 `codex --strict-config doctor` 与 `codex exec`（关闭 stdin + 120s 超时）进行连通验证。

## 常用执行方式

### 1. 配合 `index.html` 生成器一步到位（推荐）
用户打开仓库中的 `index.html`：
- 选择 **Windows** 或 **macOS**；
- 添加并管理一个或多个 Key（设置默认通道、是否每个 Key 生成独立桌面启动图标）；
- 复制生成的「全新一键安装」或「替换 Key / 切换并重生桌面启动」指令发给 Agent 直接执行即可。

### 2. macOS 命令
```bash
# 全新安装（直接带 Key）
bash scripts/install-codex-deepseek.sh --provider lesong --api-key "<KEY>" --full-access --yes

# 仅替换 Key / 切换默认通道并重新生成桌面启动器
bash scripts/install-codex-deepseek.sh --only-config --provider ark --api-key "<NEW_KEY>" --yes

# 快速切换到已保存的某个 Key 槽位并更新桌面启动器
bash scripts/install-codex-deepseek.sh --switch-profile deepseek
```

### 3. Windows 命令（PowerShell）
```powershell
# 全新安装（直接带 Key）
powershell -ExecutionPolicy Bypass -File .\scripts\install-codex-deepseek.ps1 -Provider lesong -ApiKey "<KEY>" -FullAccess -NonInteractive

# 仅替换 Key / 切换默认通道并重新生成桌面启动器
powershell -ExecutionPolicy Bypass -File .\scripts\install-codex-deepseek.ps1 -OnlyConfig -Provider ark -ApiKey "<NEW_KEY>" -NonInteractive

# 快速切换到已保存的某个 Key 槽位并更新桌面启动器
powershell -ExecutionPolicy Bypass -File .\scripts\install-codex-deepseek.ps1 -SwitchProfile deepseek
```

## 执行完成后向用户汇报
1. Codex CLI 版本与桌面一键启动器路径（`启动 Codex CLI.cmd` / `启动 Codex CLI.command`，以及多 Key 切换工具和各通道独立启动器路径）；
2. 当前默认生效的通道名称、模型 ID、已管理的 Key 槽位总数（**不输出任何明文 Key**）；
3. `codex --strict-config doctor` 与 `codex exec` 连通验收结果，提醒用户直接双击桌面图标即可开始使用。
4. 回读 `config.toml` 中的权限设置。完整文件访问和联网模式应为 `sandbox_mode = "danger-full-access"` 与 `approval_policy = "never"`。
