# 0.6.0 / build 26.0

[English](RELEASE-NOTES.md) | **简体中文**

安全与工作流升级版本：新增**受控热重载**（无需停用系统过滤扩展即可审阅并原子更新 Surge 配置绑定）与 **Claude Desktop 受控自更新窗口**（默认关闭的 15 分钟限时窗口，在不削弱日常保护边界的前提下支持 Claude Desktop 自行更新）。

## 主要更新

- **受控热重载（不断开保护、零无保护空窗）**：
  - 精确区分「仅配置摘要漂移（`profile-digest-changed`）」与不安全配置违规（`unsupported-section`、`mode-or-interception-unverified`、`temporary-rules-present-or-unknown`、`first-rule-mismatch`、`policy-unsupported`），任何安全不变量不满足时严格拒绝热更新。
  - 新增非秘密**审阅并热更新**弹窗，展示原/新摘要、专用入口、受保护策略、预期出口 IP 与配置区块行数统计；整个审阅与同步期间过滤器保持启用并持续阻断。
  - 提交前二次只读核验 Surge 防止审阅期间并发改动，随后执行两阶段原子同步（`NEFilterManager` 持久化 + 代码签名约束 XPC `reloadBinding`，含 CAS 摘要核对、单调 `sequenceGate`、会话/`bootID`/`generation` 绑定、服务端重算 `scopeDigest` 及生效后立即 `revoke("binding-reloaded")` 强制重验）。
  - 扩展拒绝、超时或 XPC 断联时自动回滚 `NEFilterManager` 配置并诚实报告回滚结果；崩溃或重启后若宿主与扩展绑定失配，触发 `binding-mismatch` 强制 fail-closed 阻断。
- **Claude Desktop 受控自更新窗口**：
  - 默认关闭；仅在主路径保护已就绪时可显式开启最长 15 分钟的单调时钟窗口，仅放行直系 Anthropic 签名（Team `Q6L2SF6YDW`，`com.anthropic.claudefordesktop`）的 Claude Desktop 经 TCP 访问同一已验证 `surgeOwner` 持有的 Surge 二级回环 HTTP 监听端口，或官方下载域 `downloads.claude.ai:443` / `releases.claude.com:443`。
  - 绝不放行普通子进程继承、Claude Code CLI、未知归属、UDP/QUIC 或 `claude.ai` / `api.anthropic.com` 直连；窗口到期、手动关闭、主路径漂移/阻断、休眠/唤醒、网络变化、XPC 断联或热更新时均立即撤销所有更新连接。
  - 锚定 Anthropic Team `Q6L2SF6YDW` 识别 `ShipIt` 并避免「退出客户端」误杀更新器；直读 `/Applications/Claude.app/Contents/Info.plist` 检测版本升级并自动关闭窗口，提供一键**受保护重启 Claude**。

## 验证与边界

已完成 macOS `arm64` 与 Universal 2（`arm64` + `x86_64`）编译、无宿主 `00 Guard Tests`（22/22 通过）、Preview 915 项 / 主程序 934 项离线检查、`audit-token` 存活 C 集成测试、Python 发布门禁测试（40/40）、`GuardPreviews.swift` 新增 3 个场景的 Xcode `RenderPreview` 渲染核验与独立安全审查（PASS）。发行归档由受控流水线执行 Developer ID 签名、Apple 公证与独立任务校验后发布至 GitHub Releases 并按精确哈希同步 Homebrew tap。Intel 硬件仅编译验证。

实机系统扩展升级、真实 Surge 热重载、真实 Claude Desktop Squirrel 更新、物理断网恢复、整机重启/唤醒、过滤器崩溃、开机早期流量及完整未知归属覆盖仍属待实机验收边界，不因正式版发布而记为通过。Guard 不是 VPN 或代理工具，也不构成任何账号安全保证。

## 安装与升级

要求 macOS 14+。可通过 Homebrew（`brew install --cask leizikang/tap/fuck-anthropic-guard` 或 `brew upgrade --cask leizikang/tap/fuck-anthropic-guard`）或直接从 GitHub Releases 下载 `fuck-anthropic-guard-0.6.0.zip`。本版包含新版网络过滤扩展（build 26.0，Mach 服务 `.v26.0`）：升级前请先保存工作并退出 Claude 客户端、在 Guard 中选择「保持阻断并退出」、保持 Surge 运行，替换应用后打开并点击「恢复连接检查…」，按系统提示批准更新后的系统扩展，待主窗口、菜单栏与 Dock 状态指示就绪后再重新打开客户端。
