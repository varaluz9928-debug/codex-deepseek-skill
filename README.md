# codex-deepseek-skill · 国内一步装 Codex CLI（纯 CLI + 多 Key 管理 + 桌面一键启动）

一个可直接导入 **WorkBuddy / Codex / Claude Code / Cursor** 的标准 Agent Skill，并自带可视化 **`index.html` 配置生成器**：
- **纯 Codex CLI（不安装 Codex 桌面端）**：省去桌面端大包下载与权限报错，开箱即用。
- **HTML 可视化配 Key**：打开 `index.html`，选 **Windows** 或 **macOS**，填好一个或多个 API Key，一键复制指令发给 Agent 一步装完并配好 Key。
- **桌面一键启动 + 多 Key 切换**：自动在桌面生成「**启动 Codex CLI**」双击启动工具；多 Key 时自动附带「**切换 Codex Key**」工具，并支持为每个 Key 生成独立桌面启动图标。
- **换 Key 秒级重生**：在 `index.html` 替换 Key 或切换默认通道后，复制「② 替换 Key / 切换并重生桌面启动」发给 Agent，无需重装，几秒刷新配置与桌面启动图标。

仓库地址：https://github.com/varaluz9928-debug/codex-deepseek-skill

## 推荐用法（最省事）

1. 双击打开本仓库的 **`index.html`**；
2. 顶部切换 **Windows** 或 **macOS**；
3. 在「多 Key 通道管理」里填入你的 **乐颂统一 Key / 火山方舟 Ark Key / DeepSeek 官方 Key / 自定义兼容 Key**，选好默认通道；
4. 点击「**一键复制上方指令**」，直接粘贴发给 WorkBuddy（或任意本机 Agent）；
5. Agent 执行完成后，直接双击桌面上的 **「启动 Codex CLI.cmd」**（Win）或 **「启动 Codex CLI.command」**（Mac）即可使用！

## 核心特性
- **多 Key 管理与隔离**：同时支持乐颂统一网关、火山方舟 Ark、DeepSeek 官方及任意自定义兼容接口，多 Key 自动分配独立环境变量并保存在 `~/.codex/profiles.json`。
- **完整文件访问和联网权限**：网页生成的 Agent 安装指令默认启用。安装器把 `sandbox_mode = "danger-full-access"` 和 `approval_policy = "never"` 写入 `config.toml`，重新打开 Codex CLI 即可生效。需要默认沙箱时，取消网页里的权限勾选，或使用 `--restricted-access` / `-RestrictedAccess`。
- **完整保留 MCP 配置**：重装或换 Key 改写 `~/.codex/config.toml` 时自动备份原文件，并完整保留已有的 `[mcp_servers.*]`（如乐颂工作台 MCP）。
- **支持本机弹窗模式**：如不想让 API Key 出现在聊天记录中，可在 `index.html` 勾选「密钥不进聊天框」，自动回退为系统原生密文弹窗输入。
- **自动绿灯验收**：装完自动跑 `codex --strict-config doctor` + 防卡死 `codex exec` 实测。

## 目录结构
```text
codex-deepseek-skill/
├── index.html                         # 可视化配置生成器（Win/Mac 切换 + 多 Key 管理 + 一键复制 Agent 指令）
├── SKILL.md                           # 标准 Agent Skill 指令（WorkBuddy 等直接读取）
├── README.md                          # 使用说明
└── scripts/
    ├── install-codex-deepseek.sh      # macOS 纯 CLI 一键安装 / 换 Key / 桌面启动器生成脚本
    └── install-codex-deepseek.ps1     # Windows 纯 CLI 一键安装 / 换 Key / 桌面启动器生成脚本
```
