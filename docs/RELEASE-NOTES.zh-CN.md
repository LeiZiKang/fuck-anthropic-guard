# 0.5.0 / build 25.0

[English](RELEASE-NOTES.md) | **简体中文**

功能完善、稳定性加固与界面升级版本：新增菜单栏与 Dock 同源保护状态角标、受保护启动 Claude、登录 Mac 自动启动 Guard、显式暂停检查状态，以及过滤扩展与 Surge 审计链路的性能与可靠性强化。

## 主要更新

- **菜单栏与 Dock 同源状态指示**：Dock 应用角标与菜单栏状态图标共用单一 `GuardMenuIndicator` 状态源同步刷新，覆盖保护就绪（绿）、空闲无客户端（蓝）、启动 8 秒检查 / 中断恢复 60 秒观察（黄）、已暂停 / 已阻断 / 执行未确认（红）。**只有路径验证与过滤器实时同步均确认就绪且有已识别客户端运行时才显示绿色。**
- **社论风界面重塑与非模态详情气泡**：升级深浅色暖纸/炭灰视觉层次，新增四段式路径流水条（`Claude → Guard 过滤 → 127.0.0.1:<port> → 策略` + 实时心跳时间）、连接记录允许/拒绝胶囊标签、非模态连接详情与覆盖边界说明气泡，以及双栏架构/IPv6 与设置/诊断面板。
- **受保护启动与登录自启**：主窗口与菜单栏新增**受保护启动 Claude**（校验官方签名与 Surge 专用监听后注入专用代理参数启动新进程，不强退已有任务）；设置页新增基于 `SMAppService` 的**登录 Mac 后自动启动 Guard**（仅启动 Guard，核验通过前保持阻断）。
- **显式暂停检查态**：手动阻断或选择“保持阻断并退出”后重开 Guard 会明确显示**连接检查已暂停**，等待用户手动点击“恢复连接检查…”，不会自动恢复放行。
- **过滤扩展与审计链路加固**：新连接身份签名核验移出许可续期串行队列并支持重复登记单流取消；新增 `audit_token` 与独立 PID 双重 `ESRCH` 确认的安全身份回收；监听发现改为内核进程与套接字直接校验；独立控制队列支持滚动双快照 Surge 审计与任务级隔离的出口探测连接复用。

## 验证与边界

已完成 macOS `arm64` 与 Universal 2（`arm64` + `x86_64`）编译、无宿主 `00 Guard Tests`（17/17 通过）、Preview 906 项 / 主程序 925 项离线检查（含共享覆盖）、`audit-token` 存活 C 集成测试、Python 发布门禁测试及 `GuardPreviews.swift` 17 个场景的 Xcode `RenderPreview` 渲染核验。发行归档由受控流水线执行 Developer ID 签名、Apple 公证与独立任务校验后发布至 GitHub Releases 并按精确哈希同步 Homebrew tap。Intel 硬件仅编译验证。

物理断网恢复、整机重启/唤醒、过滤器崩溃、开机早期流量及完整未知归属覆盖仍属待实机验收边界，不因正式版发布而记为通过。Guard 不是 VPN 或代理工具，也不构成任何账号安全保证。

## 安装与升级

要求 macOS 14+。可通过 Homebrew（`brew install --cask leizikang/tap/fuck-anthropic-guard` 或 `brew upgrade --cask leizikang/tap/fuck-anthropic-guard`）或直接从 GitHub Releases 下载 `fuck-anthropic-guard-0.5.0.zip`。本版包含新版网络过滤扩展（build 25.0）：升级前请先保存工作并退出 Claude 客户端、保持 Surge 运行，替换应用后点击“恢复连接检查…”并按提示批准系统扩展，确认主窗口、菜单栏与 Dock 状态指示就绪后再重新打开客户端。
