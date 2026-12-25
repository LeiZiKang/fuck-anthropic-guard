# fuck-anthropic guard

[English](./README.md) | **简体中文** · [项目官网](https://leizikang.github.io/fuck-anthropic-guard/) · [更新日志](./CHANGELOG.md) · [系统架构](./ARCHITECTURE.md)

**原生 macOS 网络过滤系统扩展 + 菜单栏与 Dock 状态守护工具：将已识别的 Claude Desktop 与 Claude Code 流量严格约束到已验证的本机 Surge 专用路径。**

> **项目官网与 6 态交互模拟器：** [leizikang.github.io/fuck-anthropic-guard](https://leizikang.github.io/fuck-anthropic-guard/) —— 无需安装即可在线体验 6 种联动保护状态、深色 / 暖纸浅色双主题与交互式更新节奏图。

<p align="center">
  <img src="./docs/images/preview-zh.png" width="100%" alt="fuck-anthropic guard 深色主窗口 — 四段式路径流水条与连接判定日志" /><br />
  <sub>由编译期隔离的离线 Preview 目标渲染 —— 仅展示内存示例数据，并非实时抓包证据。</sub>
</p>

> [!IMPORTANT]
> **使用前必读（`v0.6.0` · MITNC-1.1 源码可用 · 保护需手动显式开启）：**
> - **不是 VPN、代理工具，也不构成任何账号安全保证。** 所有流量均由你独立管理的 Surge 转发；Guard 仅在本机审查与过滤受保护客户端套接字，无法防止由 Anthropic 服务端风控、账单或身份核验引发的限制。
> - **独立项目。** 与 Anthropic 及 Surge 无隶属、背书或赞助关系。

---

## 核心特性

- **内核级签名与父子进程归属** — 基于内核 BSM `audit_token_t` 校验 Apple 代码签名（Anthropic Team ID `Q6L2SF6YDW`），识别官方 Claude Desktop、原生 Claude Code CLI 及可可靠追溯的同用户子进程。
- **可选的 Surge 本机专用 TCP 锁定** — 启用保护且路径证据新鲜时，仅放行指向已配置 Surge 专用本地 TCP 监听端口（如 `127.0.0.1:6154`）的连接；外网直连 IP、UDP/QUIC 与共享代理端口一律丢弃。
- **滚动双快照 Surge 审计与 6 秒 XPC 租约** — 只读核验 Surge 官方签名、内核监听套接字归属（`proc_pidinfo`）、`Rule` 模式、MITM/脚本/重写/临时规则关闭状态、首条 `IN-PORT` 规则锁定 Hysteria2（零 `DIRECT`）及经同意的 `api.ipify.org` 出口探针。
- **配置漂移即时掐断既有连接** — 已放行套接字采用周期数据窗口重检；一旦租约过期、Surge 退出、网络或代理变化（`NWPathMonitor` / `SCDynamicStore`）、休眠唤醒或手动暂停，新连接与既有长连接同步吊销。
- **菜单栏与 Dock 同源六态指示** — 单一 `GuardMenuIndicator` 状态源同步驱动`保护就绪`（绿）、`就绪 · 空闲`（蓝）、`检查中` / `恢复观察`（黄）、`已暂停`（红）与`需要注意`（红）。
- **受保护启动与可选开机自启** — 一键**受保护启动 Claude** 先验 `/Applications/Claude.app` 签名与 Surge 专用监听再注入代理参数；可选 `SMAppService` 登录自启仅拉起 Guard，在核验通过前默认保持阻断。
- **纯内存 80 条连接日志与只读 IPv6 视图** — 仅在扩展内存保留最近 80 条受保护连接判定元数据（重启即清空），支持筛选、搜索、非模态详情气泡与复制，零遥测上报。

### 界面预览

| 暖纸浅色模式（Warm-Paper Light） | 故障闭合阻断 / 许可撤销态 |
| :---: | :---: |
| <img src="./docs/images/preview-light-zh.png" alt="Guard 暖纸浅色主窗口" width="100%" /> | <img src="./docs/images/blocked-preview-zh.png" alt="Guard 连接已阻断状态" width="100%" /> |

| 菜单栏弹窗 · 保护就绪 vs. 需要注意 | 菜单栏与 Dock 同源 6 态角标 |
| :---: | :---: |
| <img src="./docs/images/menubar-zh.png" alt="菜单栏 保护就绪" width="48%" /> <img src="./docs/images/menubar-blocked-zh.png" alt="菜单栏 已阻断" width="48%" /> | <img src="./docs/images/dock-badges-zh.png" alt="同源 6 态 Dock 角标" width="100%" /> |

---

## 系统架构

```mermaid
flowchart LR
    C["Claude Desktop / Code<br/>及可追溯同用户子进程"] -->|"全部出站套接字<br/>(127.0.0.0/8, ::1/128, 公网)"| F["NetworkFilter<br/>NEFilterDataProvider<br/>内核 BSM audit_token_t 核验"]
    F -->|"UDP/QUIC、直连公网、<br/>非专用端口、租约失效"| D["丢弃 / 吊销连接"]
    F -->|"TCP -> 127.0.0.1:6154<br/>有效 6 秒单调序号租约"| S["Surge 专用本地监听<br/>IN-PORT -> Hysteria2<br/>(严禁 DIRECT)"]
    H["Guard 主程序<br/>LocalSurgeAuditor"] <-->|"双向签名 Mach XPC<br/>6 秒租约 & 80 条日志环"| F
    H -.->|"只读 CLI、内核套接字<br/>与 api.ipify.org 出口审计"| S
```

完整组件说明、XPC 单调序号门禁与双重 `ESRCH` 进程代次安全回收机制请参阅 [**ARCHITECTURE.md**](./ARCHITECTURE.md)。

---

## 快速开始

| 安装方式 | 命令 / 链接 | 说明 |
| :--- | :--- | :--- |
| **Homebrew Cask** *（推荐）* | `brew install --cask leizikang/tap/fuck-anthropic-guard` | Developer ID 签名与 Apple 公证，Universal 2（`arm64` + `x86_64`），macOS 14+ |
| **Homebrew 升级** | `brew update && brew upgrade --cask leizikang/tap/fuck-anthropic-guard` | 升级网络系统扩展前请先退出运行中的 Claude 客户端 |
| **直接下载 ZIP** | [GitHub Releases（`v0.6.0`）](https://github.com/LeiZiKang/fuck-anthropic-guard/releases/latest) | 解压后将 `fuck-anthropic guard.app` 拖入 `/Applications` |
| **设置与升级指南** | [中文设置指南](./docs/UserGuide.zh-CN.md) · [在线网页版指南](https://leizikang.github.io/fuck-anthropic-guard/UserGuide.zh-CN.html) | Surge 专用 `IN-PORT` 规则配置与 macOS 系统扩展授权步骤 |

安装应用本身**不会**自动开启网络过滤。启用前请先在你独立管理的 Surge 中准备专用本地 HTTP 监听端口（如 `127.0.0.1:6154`），确保**第一条**生效规则为锁定 Hysteria2 策略的 `IN-PORT,6154,<策略名>`（严禁包含 `DIRECT`），再按 [设置与升级指南](./docs/UserGuide.zh-CN.md) 逐步启用。

<details>
<summary><strong>安全离线开发（Preview、Xcode Canvas 与仓库目录结构）</strong></summary>

```bash
git clone https://github.com/LeiZiKang/fuck-anthropic-guard.git
cd fuck-anthropic-guard
bash scripts/test.sh
open "dist/guard/fuck-anthropic guard Preview.app"
```

- **编译期隔离的离线 Preview**：默认构建与 Xcode 方案 **01 Preview (Safe)** 仅运行内存示例数据（`PreviewModel`），绝不链接或激活生产网络系统扩展、Surge CLI 或登录自启项（由 `scripts/check_scope.py` 自动门禁）。
- **无宿主单测与 Xcode Canvas**：在 `ClaudeConnectionWatcher.xcodeproj` 中运行 **00 Guard Tests**（17 项 XCTest + 925 项离线断言），或在 Xcode 画布打开 [`Guard/App/GuardPreviews.swift`](./Guard/App/GuardPreviews.swift) 审阅全部 17 个 `#Preview` 场景。
- **仅编译生产包**：运行 `CCW_BUILD_MODE=host bash scripts/build.sh`（传入 `CCW_ARCHITECTURES='arm64 x86_64'` 编译 Universal 2）即可在 `dist/` 生成生产包，不会安装到本机。

| 目录 / 文件 | 职责说明 |
| :--- | :--- |
| [`Guard/App/`](./Guard/App) | AppKit 社论风主窗口、菜单栏紧凑弹窗、`GuardMenuIndicator` 与 `GuardDockIcon`、`SMAppService` 登录自启及 17 个 `#Preview` 场景 |
| [`Guard/Shared/`](./Guard/Shared) | 主程序与扩展共享的运行时/Bundle 标识、`ProcessIdentity`、探测模型与单调计时器 `GuardianTimer` |
| [`Guard/Tests/`](./Guard/Tests) | 无宿主 `XCTest` 目标（**00 Guard Tests**）及 925 项离线协议、租约、父子链、UI 状态机与 Dock 角标 sRGB 像素断言 |
| [`Sources/`](./Sources) | `LocalSurgeAuditor`、`FilterController`、`FilterSystemExtension`、XPC `FilterProtocol`、`PolicyEvidence` 与双语本地化 |
| [`NetworkFilter/`](./NetworkFilter) | `NEFilterDataProvider` 系统扩展（`ClaudeConnectionFilter`）与 BSM `audit_token_t` C 桥接层 |
| [`docs/`](./docs) | 双语 GitHub Pages 官网（`index.html`）、[设置指南](./docs/UserGuide.zh-CN.md)、[验证状态](./docs/FEATURE-STATUS.zh-CN.md)、[发布说明](./docs/RELEASE-NOTES.zh-CN.md) 与 [自动发布流水线](./docs/AUTOMATED-RELEASES.md) |
| [`scripts/`](./scripts) | Universal 2 可复现构建、编译期范围门禁（`check_scope.py`）、`audit_token` C 存活测试、CI 校验与更新频率图脚本 |

</details>

---

## 安全模型与已知限制

### 安全保证
- **绝不提供代理、VPN 或 SSH 隧道** — 所有流量均由 Surge 转发；Guard 不接触 VPS 私钥或 Claude 账号凭据。
- **绝不改写 Surge 配置、系统代理、路由表或 DNS** — 全程仅做只读审计。
- **纯本地内存数据** — 最近 80 条受保护连接判定元数据仅驻留过滤扩展内存，扩展重启即清空；经同意的出口检查经由 Surge 访问 `api.ipify.org`，不携带任何 Claude 账号信息。
- **隔离构建与发布** — 非信任构建与自检在零密钥 CI 任务中执行；Developer ID 签名与 Apple 公证在独立任务中完成后再经二次校验发布。

### 已知限制
- **覆盖边界**：缺少有效 Anthropic 签名或无法追溯同用户父子链的孤儿/未知进程会被计为未知归属，不宣称全量覆盖。
- **未实机验证的系统生命周期场景**：物理断网恢复、冷启动早期流量、完整休眠唤醒与过滤扩展崩溃恢复尚未完成实机全量验收。
- **硬件与判定语义**：Intel 硬件仅通过编译验证；日志中的`允许`表示本机过滤器放行了发往 `127.0.0.1:<端口>` 的 TCP 套接字，不代表上游 HTTP 请求已成功完成。

使用前请完整阅读 [**安全模型**](./SECURITY.zh-CN.md) 与 [**验证状态**](./docs/FEATURE-STATUS.zh-CN.md)。

---

## 更新日志与提交节奏

完整版本记录见 [**CHANGELOG.md**](./CHANGELOG.md) 与 [**中文发布说明**](./docs/RELEASE-NOTES.zh-CN.md)。

![fuck-anthropic-guard 更新节奏](./assets/changelog-activity.svg)

---

## 许可证

[![License: MITNC-1.1](https://img.shields.io/badge/License-MITNC--1.1-red.svg)](./LICENSE)

基于 [MIT + No Capture License（`MITNC-1.1`）](./LICENSE) 以**源码可用（Source-Available，非 OSI 开源）**方式发布：对非排除主体保持 MIT 级自由，对符合第 2 条排除条件的主体保留全部权利。此前已发布的 `v0.6.0` 及更早版本仍沿用原 MIT 协议。参与贡献请参阅 [贡献指南](./CONTRIBUTING.zh-CN.md)。
