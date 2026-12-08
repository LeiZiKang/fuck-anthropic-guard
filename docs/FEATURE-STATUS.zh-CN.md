# 验证状态 — 0.5.0 / build 25.0

[English](FEATURE-STATUS.md) | **简体中文**

| 项目 | 证据 | 边界 |
|---|---|---|
| 源码与构建 | Preview 906 项 / 主程序 925 项离线检查；无宿主 `00 Guard Tests` 17 项 XCTest；`audit-token` 存活 C 集成测试；Xcode 各 scheme 与 Universal 2（`arm64` + `x86_64`）编译通过 | 计数含共享检查项；Intel 真机未实测 |
| 过滤与路径审计 | 新连接身份检查异步化与重复登记单流取消、20000 代次已退出身份安全回收回归、滚动双快照 Surge 审计、出口探测 `URLSession` 任务隔离及首条专用规则摘要校验 | 完成离线单元与集成回归核验；生产系统扩展替换需在明确授权的签名 macOS 环境中验收 |
| 菜单栏与 Dock 状态 | 菜单栏图标与 Dock 应用角标共用 `GuardMenuIndicator` 状态源，覆盖就绪、空闲、检查中、已暂停、恢复观察、阻断与失联过期转换，并通过 Dock 角标渲染像素级 sRGB 断言 | 仅在路径与过滤器实时同步确认就绪且有客户端运行时显示绿色 |
| 界面与 Canvas 预览 | 暖纸/炭灰社论风界面、四段式路径流水条、允许/拒绝胶囊标签、非模态详情气泡、受保护启动 Claude 与 `SMAppService` 登录自启封装；`GuardPreviews.swift` 17 个独立场景通过 Xcode `RenderPreview` 静态渲染 | Canvas 验证视图排版与离线状态，不替代系统菜单弹窗箭头定位或完整无障碍审计 |
| 分发 | GitHub Actions `Release Guard` 管道在无凭据环境编译测试 Universal 2，独立任务执行 Developer ID 签名与 Apple 公证、校验元数据与票据后发布 GitHub Release 并按精确 SHA-256 更新 Homebrew tap | 签名公证在独立源码审计通过并合入 `main` 后由受控流水线执行 |

## 尚未覆盖

物理断网恢复、整机重启/唤醒、过滤器崩溃、开机早期流量以及完整未知归属覆盖。程序在运行、离线测试通过或公证通过均不证明这些场景。

## 数据与控制

过滤器内存仅保留最近 80 条受保护客户端的连接元数据，扩展重启后重置；不含包正文、聊天、URL 路径或账号凭据。未知归属只计数，不记录其他应用的历史。出口探针使用经同意的 Surge 路径，无直连备用。

正式保护需主动启用。默认开发测试入口为无宿主 **00 Guard Tests** 与离线 **01 Preview (Safe)**，主程序/扩展 scheme 只构建不激活。详见[安全模型](../SECURITY.zh-CN.md)、[系统架构](../ARCHITECTURE.md)、[使用说明](UserGuide.zh-CN.md)和[发布说明](RELEASE-NOTES.zh-CN.md)。
