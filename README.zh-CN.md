<div align="center">
  <img src="Resources/AppIcon.png" width="80" alt="fuck-anthropic guard 图标">
  <h1>fuck-anthropic guard</h1>
  <p><strong>看清本机 Claude 连接，将已识别客户端限制在指定的 Surge 路径上。</strong></p>
  <p>开源 macOS 菜单栏与 Dock 状态工具：Surge 负责代理转发，Guard 负责审计与约束本机客户端连接。</p>
  <p><a href="README.md">English</a> · <strong>简体中文</strong></p>
  <p><code>macOS 14+</code> · <code>Apple Silicon + Intel</code> · <code>v0.5.0</code> · <code>MIT 开源协议</code></p>
</div>

> [!IMPORTANT]
> **使用前必读（v0.5.0 · 开源发布，保护默认关闭需主动启用）：**
> - **不是 VPN、代理工具，也不构成任何账号安全保证。** Guard 仅在本机侧检查和过滤已识别客户端的网络连接，无法阻止 Anthropic 基于服务端风控、身份核验、账单/App Store 信号或使用行为做出的限流或封禁。
> - **独立开源项目。** 与 Anthropic 或 Surge 官方无任何隶属、背书或合作关系。
> - **仍存在覆盖边界。** 未知进程归属以及物理断网、开机、唤醒、过滤器崩溃等系统生命周期场景尚未完成全部实机验收，详见[验证状态](docs/FEATURE-STATUS.zh-CN.md)与[安全模型](SECURITY.zh-CN.md)。

<p align="center">
  <img src="docs/images/preview-zh.png" width="760" alt="离线 Guard 预览中的连接判定与路径条"><br>
  <sub>Preview 模式的离线示例数据，不代表真实过滤已生效。</sub>
</p>

## 它做什么（以及不做什么）

### Guard 提供的能力
- **识别 Claude 客户端**：验证并识别签名通过的 Claude Desktop、原生 Claude Code 以及可追溯的同用户子进程。
- **可选的 Surge 路径边界**：在主动启用且路径证据有效时，将已识别客户端的连接限制到你指定的 Surge 本机 TCP 监听入口。
- **菜单栏与 Dock 同源状态指示**：菜单栏图标、菜单栏面板与 Dock 应用角标共用同一状态源同步刷新，**只有确认保护与过滤器实时同步就绪且有受保护进程运行时才显示绿色**（空闲为蓝、启动短暂检查/恢复观察为黄、暂停/阻断/未知为红）。
- **受保护启动与登录自启**：提供**受保护启动 Claude**（启动前校验官方签名与 Surge 专用监听并注入代理参数，不强退已有任务）以及基于 `SMAppService` 的**登录 Mac 后自动启动 Guard**（仅启动 Guard，路径核验通过前保持阻断）。
- **内存连接日志**：在内存中保留最近 80 条连接判定（进程、PID、目标、协议、允许/拒绝胶囊标签与触发依据），支持搜索、排序、非模态气泡详情与复制。
- **显式安全控制**：清晰区分就绪、空闲、检查中、已暂停、恢复观察与阻断状态；手动阻断与退出客户端前二次确认；提供只读物理网卡 IPv6 状态展示与限频合并的安全通知。

### Guard 不会做的事
- **不提供**代理、VPN 或 SSH 隧道——**所有流量仍由 Surge 转发**。
- **不修改** Surge 配置、系统代理、路由表或 DNS，也绝不读取 VPS 私钥。
- **无遥测、不上传数据、不自动回退直连**。
- 日志中出现的 `127.0.0.1:6154` 表示本机 Surge 代理入口而非最终网站；“允许”仅代表本机过滤器放行，不代表上游网站请求成功。

## 网络层防护原理

Guard 本质上是一个面向 Claude Desktop 与原生 Claude Code CLI 的**本机出站套接字防火墙**（不解析、不记录也不修改任何数据包内容）：

1. **系统级流量拦截（`NEFilterDataProvider`）**：通过 macOS Network System Extension 显式接管回环地址（`127.0.0.0/8`、`::1/128`）及默认出站流。未缓存的身份签名校验移出许可续期串行队列，在有界待核验票据与内核血缘前后一致性校验通过后再恢复流裁决。
2. **代码签名与进程血缘归属**：针对每条出站连接读取内核 `audit_token_t`（PID/UID），校验证书 Team ID（Anthropic `Q6L2SF6YDW`）与签名标识，覆盖 **Claude Desktop**（`com.anthropic.claudefordesktop`）、**原生 Claude Code CLI**（`com.anthropic.claude-code`）、签名一致的宿主 `.app` 以及同用户下派生的子进程；已退出子进程记录仅在 `audit_token` 与独立 PID 查询均明确返回 `ESRCH` 时安全回收。
3. **强制锁定 Surge 本机 TCP 入口**：被识别为 Claude 客户端的流量，**仅允许 TCP 连接至已配置的 Surge 本机回环端口**（如 `127.0.0.1:<port>`）；任何尝试直连公网 IP、走 UDP/QUIC 或连向其他端口的连接都会被立即丢弃（`wrong-endpoint`）。
4. **基于 Surge 滚动实时审计的短租约放行**：主程序在独立控制队列上通过签名校验过的 `surge-cli` 与内核监听套接字归属检查，滚动对比独立快照（Rule 模式、`mitm`/`scripting`/`rewrite` 与临时规则关闭、签名验证通过的 `Surge` 进程监听该端口、首条 `IN-PORT` 规则匹配目标策略、专用路径摘要一致及经同意的出口探针），全部满足后才通过签名校验的 XPC 通道续签 6 秒短租约。
5. **异常漂移时主动吊销现有连接**：已放行连接持续受控追踪。一旦租约过期、Surge 进程退出、网络或代理配置变动（`NWPathMonitor` / `SCDynamicStore`）、系统休眠/唤醒或用户手动暂停/阻断，过滤器立刻吊销租约并掐断**新连接与已建立的长连接**。

## 安装方式

### 方式一：Homebrew（推荐）

[Homebrew tap](https://github.com/LeiZiKang/homebrew-tap) 已同步 Developer ID 签名并通过 Apple 公证的 Universal 2 归档包（**0.5.0 / build 25.0**）：

```bash
# 全新安装
brew install --cask leizikang/tap/fuck-anthropic-guard

# 升级已有安装
brew update && brew upgrade --cask leizikang/tap/fuck-anthropic-guard
```

### 方式二：直接下载

前往 [GitHub Releases](https://github.com/LeiZiKang/fuck-anthropic-guard/releases/latest) 下载最新的签名公证 Universal 2 ZIP 包。

### 启用保护前请注意

仅安装应用**不会**激活过滤或建立保护。启用保护前需要满足：
1. 在 Surge 中单独配置专用监听入口，并将首条 `IN-PORT` 规则固定到受支持的 Hysteria2 节点（支持可选的已审阅 HTTPS 备用节点）。
2. 应用签名有效，并在 macOS 系统设置中明确批准 Network System Extension。
3. 首次配置或升级替换正在运行的过滤器前，先关闭 Claude 客户端、保持 Surge 运行，确认就绪后再重新打开客户端。

启用或升级前，请先仔细阅读[设置与升级说明](docs/UserGuide.md)。

## 安全开发

```bash
git clone https://github.com/LeiZiKang/fuck-anthropic-guard.git
cd fuck-anthropic-guard
bash scripts/test.sh
open "dist/guard/fuck-anthropic guard Preview.app"
```

- 默认 **Preview** 构建仅运行离线示例数据，绝不激活生产环境网络过滤器，也不修改系统登录项。
- 在 Xcode 中打开 `ClaudeConnectionWatcher.xcodeproj`：选择 **00 Guard Tests** 运行无宿主 `XCTest` 回归检查，选择 **01 Preview (Safe)** 查看 `Guard/App/GuardPreviews.swift` 中覆盖主窗口、菜单栏弹窗与 Dock 角标各状态的 17 个独立 Xcode Canvas `#Preview`。
- 生产 scheme 仅用于构建：`CCW_BUILD_MODE=host bash scripts/build.sh` 仅编译不安装；设置 `CCW_ARCHITECTURES='arm64 x86_64'` 可编译双架构。

## 隐私、安全与文档

- **数据仅留本地**：进程与连接元数据仅保存在本机内存中。经用户同意触发的出口探针通过 Surge 访问 `api.ipify.org`，不携带任何 Claude 凭据。
- **完整文档**：[设置与升级说明](docs/UserGuide.md) · [发布说明](docs/RELEASE-NOTES.zh-CN.md) · [验证状态](docs/FEATURE-STATUS.zh-CN.md) · [安全模型](SECURITY.zh-CN.md) · [贡献指南](CONTRIBUTING.zh-CN.md) · [分支与发布流程](docs/BRANCHES.md) · [自动发布管道](docs/AUTOMATED-RELEASES.md)
- **开源协议**：本项目以 [MIT 协议](LICENSE)开源。
