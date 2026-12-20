# codex-deepseek-skill · 国内一步装 Codex（CLI + 桌面端）

一个可直接导入 **WorkBuddy / Codex / Claude Code / Cursor** 的标准 Agent Skill：在国内网络环境下，一步完成 **Codex CLI + Codex 桌面端**安装、火山方舟 / DeepSeek 双通道配置，并通过**系统原生密文弹窗**安全填写 API Key（密钥全程不进聊天框，重启电脑桌面端也不掉 Key）。

仓库地址：https://github.com/varaluz9928-debug/codex-deepseek-skill

## 给 WorkBuddy 的一句话用法

把下面这句话直接发给 WorkBuddy：

> 请读取 https://github.com/varaluz9928-debug/codex-deepseek-skill 里的 `SKILL.md`，帮我一键安装 Codex CLI 和 Codex 桌面端，并弹出输入框让我自己填写 API Key。

全程只需要你做两件事：
1. 系统询问安装/运行确认时点一次「允许」；
2. 弹出本机密文对话框时，选好通道（火山方舟 / DeepSeek 官方）并粘贴你自己的 API Key。

## 也可以直接在终端一键运行

- **macOS（Apple 芯片 / Intel 自动识别）**：
  ```bash
  bash scripts/install-codex-deepseek.sh
  ```
- **Windows（PowerShell）**：
  ```powershell
  powershell -ExecutionPolicy Bypass -File .\scripts\install-codex-deepseek.ps1
  ```

## 核心特性
- **双端一步到位**：同时装齐 `@openai/codex` 命令行工具与 **Codex 桌面端**（国内镜像 `codexapp.agentsmirror.com` 下载并自动校验 SHA256）。
- **原生弹窗填 Key**：macOS 使用系统原生 `osascript` 密文框，Windows 使用 PowerShell WinForms 密文框；API Key 全程不经过聊天记录与大模型上下文。
- **桌面端重启不掉 Key**：macOS 自动配置 `chmod 600 ~/.codex/env.sh` + `launchctl setenv` + 用户级 `LaunchAgent`（plist 内不含密钥）；Windows 写入用户级环境变量。
- **双通道随时切换**：`~/.codex/config.toml` 同时内置 `ark`（火山方舟）与 `deepseek`（DeepSeek 官方）两个通道，切通道只需改顶部的 `model_provider` 和 `model`。
- **自动绿灯验收**：装完自动跑 `codex --strict-config doctor` + `codex exec` 实测并自动拉起 Codex 桌面端。

## 目录结构
```text
codex-deepseek-skill/
├── SKILL.md                           # 标准 Agent Skill 指令（WorkBuddy 等直接读取）
├── README.md                          # 使用说明
└── scripts/
    ├── install-codex-deepseek.sh      # macOS 一键安装脚本（CLI + 桌面端 + 原生弹窗）
    └── install-codex-deepseek.ps1     # Windows 一键安装脚本（CLI + 桌面端 + WinForms 弹窗）
```

## 开源镜像致谢
- Node.js / npm 国内镜像：[npmmirror](https://npmmirror.com/)
- Codex 桌面端国内镜像：[Wangnov/codex-app-mirror](https://github.com/Wangnov/codex-app-mirror)（零修改原包转发，支持 SHA256 校验）
