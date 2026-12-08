<p align="right">
  <a href="./README.md">English</a> | <strong>简体中文</strong>
</p>

<div align="center">
  <img src="Resources/AppIcon.png" width="96" alt="fuck-anthropic guard 图标" />

  <h1>fuck-anthropic guard</h1>

  <p><strong>原生 macOS 网络过滤系统扩展 + 菜单栏与 Dock 状态守护工具：将已识别的 Claude Desktop 与 Claude Code 流量严格约束到已验证的本机 Surge 专用路径。</strong></p>

  <p>
    <a href="ARCHITECTURE.md"><img src="https://img.shields.io/badge/Platform-macOS%2014%2B-111111?style=flat-square&logo=apple" alt="macOS 14+" /></a>
    <a href="scripts/build.sh"><img src="https://img.shields.io/badge/Arch-Universal%202%20(arm64%20%2B%20x86__64)-334155?style=flat-square" alt="Universal 2" /></a>
    <a href="ARCHITECTURE.md"><img src="https://img.shields.io/badge/Swift-5.9%2B-F05138?style=flat-square&logo=swift&logoColor=white" alt="Swift 5.9+" /></a>
    <a href="LICENSE"><img src="https://img.shields.io/badge/License-MIT-059669?style=flat-square" alt="MIT License" /></a>
    <a href="SECURITY.zh-CN.md"><img src="https://img.shields.io/badge/Backend-%E9%9B%B6%E4%B8%AD%E8%BD%AC%20%C2%B7%20%E7%BA%AF%E6%9C%AC%E5%9C%B0-2563EB?style=flat-square" alt="零中转 · 纯本地" /></a>
    <a href="https://github.com/LeiZiKang/fuck-anthropic-guard/actions/workflows/ci.yml"><img src="https://img.shields.io/github/actions/workflow/status/LeiZiKang/fuck-anthropic-guard/ci.yml?branch=main&style=flat-square&label=CI" alt="CI Status" /></a>
  </p>

  <p>
    <a href="#安装方式">安装方式</a> ·
    <a href="#界面预览">界面预览</a> ·
    <a href="#网络层保护原理">工作原理</a> ·
    <a href="ARCHITECTURE.md">系统架构</a> ·
    <a href="docs/UserGuide.zh-CN.md">设置与升级指南</a> ·
    <a href="docs/FEATURE-STATUS.zh-CN.md">验证状态</a> ·
    <a href="docs/RELEASE-NOTES.zh-CN.md">发布说明</a>
  </p>
</div>

---

> [!IMPORTANT]
> **使用前必读（`v0.5.0` · MIT 开源，保护需手动显式开启）：**
> - **不是 VPN、代理工具，也不构成任何账号安全保证。** 流量始终由你独立管理的 Surge 转发；Guard 仅在本机审查与过滤受保护客户端套接字，无法防止由 Anthropic 服务端风控、账单或身份核验引发的封禁与限制。
> - **独立开源项目。** 与 Anthropic 及 Surge 无隶属、背书或赞助关系。
> - **明确的覆盖边界。** 无法归属/孤儿进程，以及物理断网恢复、冷启动早期流量、休眠唤醒、过滤扩展崩溃等系统级生命周期场景尚未完成实机全量证明。详见 [验证状态](docs/FEATURE-STATUS.zh-CN.md) 与 [安全模型](SECURITY.zh-CN.md)。

<p align="center">
  <img src="docs/images/preview-zh.png" width="92%" alt="Guard 深色主窗口 — 四段式路径流水条与连接判定日志" /><br />
  <sub>由编译期隔离的离线 Preview 目标渲染 — 展示内存示例数据，并非实时抓包证据。</sub>
</p>

## 界面预览

### 主控制台 · 暖纸浅色主题与故障闭合（阻断）状态

| 暖纸浅色模式（Light Mode） | 连接阻断 / 许可撤销态 |
| :---: | :---: |
| <img src="docs/images/preview-light-zh.png" alt="Guard 浅色模式主窗口" width="100%" /> | <img src="docs/images/blocked-preview-zh.png" alt="Guard 连接已阻断状态" width="100%" /> |

### 菜单栏紧凑面板与同源 6 态 Dock 角标

| 菜单栏弹窗 · 保护就绪 | 菜单栏弹窗 · 需要注意 / 已阻断 |
| :---: | :---: |
| <img src="docs/images/menubar-zh.png" alt="菜单栏弹窗 保护就绪" width="320" /> | <img src="docs/images/menubar-blocked-zh.png" alt="菜单栏弹窗 已阻断" width="320" /> |

<p align="center">
  <img src="docs/images/dock-badges-zh.png" width="92%" alt="菜单栏与 Dock 同源 6 态保护指示" /><br />
  <sub>菜单栏图标与 Dock 应用角标共用单一 <code>GuardMenuIndicator</code> 状态源同步刷新 —— <strong>只有</strong>路径核验与过滤器实时同步均确认就绪且有受保护客户端运行时才显示绿色。</sub>
</p>

---

## 为什么需要 Guard？

日常全局或共享代理端口（如 `127.0.0.1:6152` / `6153`）通常会混跑大量普通分流规则并合法回退 `DIRECT`；与此同时，桌面端或 CLI 客户端在运行中可能拉起子进程、发起 UDP/QUIC 请求或在代理未就绪时抢先直连。Guard 在完全不接管其他应用流量的前提下，为已识别的 Claude 客户端建立可审计的本机出站边界。

### Guard 做什么
- **内核级签名与父子进程归属**：基于内核 BSM `audit_token_t` 校验 Apple 代码签名（Anthropic Team ID `Q6L2SF6YDW`），识别官方 Claude Desktop、原生 Claude Code CLI 及可可靠追溯的同用户子进程。
- **可选的 Surge 本机专用 TCP 锁定**：启用保护且路径证据新鲜时，仅放行指向已配置 Surge 专用本地 TCP 监听端口（如 `127.0.0.1:6154`）的连接；外网直连 IP、UDP/QUIC 与共享代理端口一律当场丢弃。
- **菜单栏与 Dock 同源六态指示**：统一区分`保护就绪`（绿）、`就绪 · 空闲`（蓝）、`检查中` / `恢复观察`（黄）、`已暂停`（红）与`需要注意`（红）。
- **受保护启动与开机登录自启**：提供一键**受保护启动 Claude**（先验官方签名与 Surge 专用监听，再注入专用代理环境变量与 Chromium 参数，不强退运行中会话）以及基于 `SMAppService` 的**登录 Mac 后自动启动 Guard**（仅启动 Guard，核验通过前保持阻断）。
- **纯内存连接日志与只读 IPv6 可见性**：仅在扩展内存保留最近 80 条受保护连接判定元数据，支持筛选、搜索、排序、非模态详情气泡与复制，并只读展示物理网卡 IPv6 配置。

### Guard 绝不做什么
- **绝不提供代理、VPN 或 SSH 隧道** —— 所有网络转发均由你自己的 Surge 完成。
- **绝不改写 Surge 配置、系统代理、路由表或 DNS**，绝不读取 VPS 私钥或 Claude 账号凭据。
- **绝不联网上报遥测，也绝不静默回退 `DIRECT` 直连**。
- 日志中的 `127.0.0.1:6154` 表示本机 Surge 监听入口而非远端目标域名；`允许`表示本机过滤器放行了发往 Surge 的套接字，不代表上游请求已成功完成。

---

## 网络层保护原理

```text
Claude Desktop / Claude Code CLI（及已验证的同用户子进程）
          │  全部出站套接字（含本机回环 127.0.0.0/8、::1/128 与公网 IP）
          ▼
   NetworkFilter（NEFilterDataProvider 网络过滤系统扩展）
          ├── 内核 BSM audit_token_t -> SecCode Team ID (Q6L2SF6YDW) 与同用户父子链核验
          ├── 非 TCP（UDP/QUIC）、外网直连 IP 或非专用本地端口 -> 立即丢弃（DROP）
          └── 6 秒有效期内带单调序号的 XPC 许可 -> 仅放行 TCP -> 127.0.0.1:6154（持续跟踪吊销）
                                                               │
                                                               ▼
   Guard 主程序 (LocalSurgeAuditor)  ──(只读 CLI / 套接字 / 出口审计)──▶  Surge 专用监听端口 -> 锁定的 Hysteria2 策略
```

1. **覆盖本机回环的系统级流拦截（`NEFilterDataProvider`）**：显式注册 `127.0.0.0/8` 与 `::1/128` 回环规则及默认出站规则，确保发往本地代理端口的连接同样经过 `handleNewFlow`。未命中缓存的代码签名检查移出串行租约队列异步执行，并具备有界等待队列与重复登记单流取消机制。
2. **内核 `audit_token_t` 身份核验与安全代次回收**：核对 Anthropic 官方 Team ID（`Q6L2SF6YDW`）及外层签名 `.app` 包归属，追踪同 UID 子进程；已退出进程代次仅在 `audit_token` 与独立 PID 检查均返回 `ESRCH` 时安全回收。
3. **滚动双快照 Surge 审计与 6 秒短期 XPC 租约**：`LocalSurgeAuditor` 在独立控制队列只读核验 Surge 官方签名、`127.0.0.1:<端口>` 内核监听套接字归属、`Rule` 模式、MITM/脚本/重写/临时规则关闭状态、首条 `IN-PORT` 规则锁定 Hysteria2（支持可选已审阅 HTTPS 备用节点且不含 `DIRECT`）以及经同意的 `api.ipify.org` 出口探针后，才通过双向签名 XPC 续期 6 秒短期许可。
4. **配置漂移即时掐断**：已放行套接字采用周期数据窗口重检而非一次性永久放行；一旦许可过期、Surge 退出、网络或代理发生变化（`NWPathMonitor` / `SCDynamicStore`）、系统休眠唤醒或手动暂停，新连接与既有长连接均会被撤销放行。

完整的 Mermaid 组件架构图与子系统说明请参阅 [**ARCHITECTURE.md**](ARCHITECTURE.md)。

---

## 仓库目录结构

| 目录 / 文件 | 职责说明 |
| :--- | :--- |
| [`Guard/App/`](Guard/App) | AppKit 社论风主窗口、菜单栏紧凑弹窗、`GuardMenuIndicator` 与 `GuardDockIcon`、`SMAppService` 登录自启封装及 17 个 Xcode Canvas `#Preview` 场景 |
| [`Guard/Shared/`](Guard/Shared) | 主程序与扩展共享的运行时/Bundle 标识、`ProcessIdentity`、探测模型与单调计时器 `GuardianTimer` |
| [`Guard/Tests/`](Guard/Tests) | 无宿主 `XCTest` 测试目标（**00 Guard Tests**）及 925 项离线协议、租约、父子链、UI 状态机与 Dock 角标 sRGB 像素断言 |
| [`Sources/`](Sources) | `LocalSurgeAuditor`、`FilterController`、`FilterSystemExtension`、XPC `FilterProtocol`、`PolicyEvidence` 与双语本地化 |
| [`NetworkFilter/`](NetworkFilter) | `NEFilterDataProvider` 系统扩展（`ClaudeConnectionFilter`）与 BSM `audit_token_t` C 桥接层 |
| [`ARCHITECTURE.md`](ARCHITECTURE.md) | 端到端 Mermaid 系统架构图、XPC 短期租约协议与安全覆盖边界说明 |
| [`docs/`](docs) | 双语 [设置与升级指南](docs/UserGuide.zh-CN.md)、[验证状态](docs/FEATURE-STATUS.zh-CN.md)、[发布说明](docs/RELEASE-NOTES.zh-CN.md) 与 [自动发布流水线](docs/AUTOMATED-RELEASES.md) |
| [`scripts/`](scripts) | Universal 2 可复现构建、编译期范围门禁（`check_scope.py`）、`audit_token` C 存活测试与 CI 签名公证独立校验脚本 |

---

## 安装方式

### 方式一：Homebrew Cask（推荐）

通过 [`LeiZiKang/homebrew-tap`](https://github.com/LeiZiKang/homebrew-tap) 安装经 Developer ID 签名与 Apple 公证的 Universal 2 正式版（`0.5.0 / build 25.0`）：

```bash
# 首次安装
brew install --cask leizikang/tap/fuck-anthropic-guard

# 升级已有安装
brew update && brew upgrade --cask leizikang/tap/fuck-anthropic-guard
```

### 方式二：直接下载

从 [**GitHub Releases**](https://github.com/LeiZiKang/fuck-anthropic-guard/releases/latest) 下载最新签名公证的 Universal 2 归档（`fuck-anthropic-guard-0.5.0.zip`），解压后将 `fuck-anthropic guard.app` 拖入 `/Applications`。

### 启用保护前的准备

安装应用本身**不会**自动安装或激活系统过滤扩展。首次启用或升级前：
1. 在你独立管理的 Surge 中准备专用本地 HTTP 监听端口（如 `127.0.0.1:6154`），并将**第一条**生效规则设为锁定 Hysteria2 策略的 `IN-PORT,6154,<策略名>`（严禁包含 `DIRECT`）。
2. 保存工作并先关闭正在运行的 Claude 客户端，保持 Surge 运行。
3. 按 [**设置与升级指南**](docs/UserGuide.zh-CN.md) 完成配置与 macOS 系统扩展授权，确认主窗口、菜单栏与 Dock 角标均就绪后再打开 Claude。

---

## 安全离线开发（Preview 与 Xcode Canvas）

```bash
git clone https://github.com/LeiZiKang/fuck-anthropic-guard.git
cd fuck-anthropic-guard
bash scripts/test.sh
open "dist/guard/fuck-anthropic guard Preview.app"
```

- **编译期隔离的离线 Preview**：默认构建与 Xcode 运行（**01 Preview (Safe)**）仅加载内存示例数据（`PreviewModel`），绝不链接或激活生产网络系统扩展、Surge CLI 或登录自启项。
- **无宿主单测与 Xcode Canvas**：在 `ClaudeConnectionWatcher.xcodeproj` 中运行 **00 Guard Tests** 执行快速无宿主 `XCTest`，或在 Xcode 画布打开 [`Guard/App/GuardPreviews.swift`](Guard/App/GuardPreviews.swift) 审阅深浅色主窗口、菜单栏弹窗与 Dock 角标全部 17 个 `#Preview` 场景。
- **仅编译生产包**：运行 `CCW_BUILD_MODE=host bash scripts/build.sh`（传入 `CCW_ARCHITECTURES='arm64 x86_64'` 可编译 Universal 2）即可在 `dist/` 生成生产主程序与系统扩展包，不会安装到本机。

---

## 隐私、文档与许可证

- **纯本地内存数据**：最近 80 条受保护连接元数据仅驻留过滤扩展内存，扩展重启即清空；经同意的出口检查通过 Surge 访问 `api.ipify.org`，不携带任何 Claude 账号信息。
- **文档导航**：[系统架构](ARCHITECTURE.md) · [设置与升级指南](docs/UserGuide.zh-CN.md) · [发布说明](docs/RELEASE-NOTES.zh-CN.md) · [验证状态](docs/FEATURE-STATUS.zh-CN.md) · [安全模型](SECURITY.zh-CN.md) · [贡献指南](CONTRIBUTING.zh-CN.md) · [自动发布流水线](docs/AUTOMATED-RELEASES.md)
- **开源许可**：基于 [MIT License](LICENSE) 开源发布。
