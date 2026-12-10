# fuck-anthropic guard — 使用说明

[English](UserGuide.md) | **简体中文**

适用 0.5.0 正式版 / build 25.0（2026-12-07），要求 macOS 14+。这是实验性 Surge 配套工具，不是旧 SSH 转发版本。

## 1. 保护范围

Guard 识别签名验证通过的 Claude Desktop、原生 Claude Code 及可可靠追溯的同用户子进程。可选系统过滤器将它们限制到已验证的本机 Surge TCP 入口。其他用户、代理基础设施及未知归属不在已证明的覆盖范围内。

**Surge 负责转发。Guard 不提供 VPN/代理/SSH，不修改系统网络，不读取 VPS 私钥。**

```text
Claude -> Guard系统过滤 -> Surge专用入口 (127.0.0.1:6154) -> 代理节点 -> 网站
```

## 2. 安装与升级

下载明确版本的公证 Universal 2 ZIP（或通过 Homebrew `brew install --cask leizikang/tap/fuck-anthropic-guard`），将一份 App 放入 `Applications`。Apple Silicon 和 Intel 均已编译，Intel 未做真机验收。安装与启用保护是两件事。

升级前保存工作并退出 Claude 客户端，保持 Surge 运行。退出 Guard 时选择“保持阻断并退出”，替换 App 后打开并明确点击“恢复连接检查…”，完成可能出现的 macOS 网络过滤扩展授权（0.5.0 包含新版过滤扩展 build 25.0）。界面与菜单栏/Dock 状态指示确认就绪前不要重开客户端。系统若要求重启，重启后复核保护再使用。不要同时运行共享同一 bundle 标识的新旧副本。

卸载时先关闭受保护客户端，在“设置与诊断”中明确停用保护并确认，最后退出 App。

## 3. 准备 Surge 专用入口

共享代理（6152/6153）可能合法地将其他流量 `DIRECT`，所以保护需要独立 HTTP 监听（例如 `127.0.0.1:6154`），并用首条 `IN-PORT` 规则固定到受支持的 Hysteria2 节点（支持可选的一个显式 IP HTTPS 备用节点 `fallback` 组，严禁包含 `DIRECT` 或嵌套组）。首条 `IN-PORT` 规则之后的普通应用分流规则变更不会影响 Claude 专用契约摘要。

将以下示例合入自己的 Surge 配置，不要整份覆盖或重复组名；Guard 不会替你修改：

```ini
[General]
http-listen = 127.0.0.1:6152, 127.0.0.1:6154

[Proxy Group]
CLAUDE-LOCKED = select, Hysteria2

[Rule]
IN-PORT,6154,CLAUDE-LOCKED
# 必须是第一条有效规则，其他规则放在后面。
```

MITM、脚本、重写及临时规则必须关闭或为空；不支持或发生变化的配置不发放许可。

## 4. 配置、启用与登录自启

1. 保护停用时，在“设置与诊断”点击 **配置入口…**。
2. 输入专用端口、预期出口 IPv4/IPv6 地址和策略名；格式错误会在弹窗内即时提示并聚焦对应输入框，取消不保存。
3. **验证并保存**会只读查询官方签名的 Surge CLI 与生效配置，保存非秘密条件及路径摘要，绝不保存节点密码。
4. 点击 **启用保护…** 并完成 macOS 扩展授权；经同意的不含账号出口探针通过 Surge 访问 `api.ipify.org`。
5. 可在“设置与诊断”按需开启 **登录 Mac 后自动启动 Guard**：通过 macOS 登录项仅自动打开 Guard（不会自动启动 Claude），在路径核验通过前保持阻断。
6. **受控热重载**：后续修改 Surge 的 `[General]`、`[Proxy]`、`[Proxy Group]` 或 `[Host]` 且仍满足安全契约时，Guard 会保持阻断并在主卡片提供 **审阅并热更新…**；审阅非秘密摘要与区块统计并批准后即可不断开保护原子同步新绑定。

## 5. 受保护启动与自更新客户端

已识别客户端必须连接专用本机 TCP 入口；外网直连、其他端口和直接 UDP/QUIC 会被丢弃。普通从访达或系统启动台直接打开的 Claude Desktop 可能未走专用入口而被拦截。

- **界面一键启动**：当保护已就绪且过滤器心跳新鲜时，主窗口与菜单栏弹窗中的 **受保护启动 Claude** 按钮可用。点击后会先校验 `/Applications/Claude.app` 官方签名与 Surge 专用端口监听，再自动注入专用代理环境变量与 Chromium 参数启动新进程（若 Claude 已在运行，不会强退或重启已有任务）。
- **Claude Desktop 受控自更新窗口**：由于 macOS Squirrel / `NSURLSession` 会忽略 Chromium 代理参数，可在保护就绪时于「设置与诊断」开启 **允许 Claude 自更新 (15m)**。该限时窗口仅允许直系 Anthropic 签名的 Claude Desktop 经 TCP 访问已验证 Surge 二级回环代理或 `downloads.claude.ai:443` / `releases.claude.com:443`，检测到升级后自动关闭并提供一键 **受保护重启 Claude**，到期、休眠或路径漂移时立即撤销。
- **命令行辅助启动**：也可使用随附脚本启动桌面版或原生 CLI：

```bash
bash scripts/launch-claude-via-surge.sh desktop 6154
bash scripts/launch-claude-via-surge.sh cli 6154
```

## 6. 菜单栏、Dock 状态与连接记录

菜单栏图标与 Dock 应用图标角标共用同一套 `GuardMenuIndicator` 状态来源实时同步，**只有确认保护和过滤器同步均就绪且有已识别客户端运行时才显示绿色**：

| 状态指示 | 颜色 | 含义 |
|---|---|---|
| 保护就绪 · Claude 正在运行 | 绿色 | 路径与过滤器实时执行已确认，且检测到已识别客户端进程。 |
| 空闲 · 未发现 Claude 进程 | 蓝色 | 保护与过滤器实时执行已确认，当前没有运行中的 Claude 进程。 |
| 正在检查 / 已恢复观察 | 黄色 | 仅用于启动最初 8 秒检查，或中断恢复后的 60 秒稳定性观察期。 |
| 检查已暂停 · 等待手动恢复 | 红色 | 手动阻断或选择“保持阻断并退出”后重开；必须点击“恢复连接检查…”才会重新核验放行。 |
| 需要注意 · 查看保护状态 | 红色 | 保护未开启、连接已阻断、证据过期或过滤器失联/执行未知。 |

连接记录仅在过滤器内存保留最近 80 条受保护客户端元数据，扩展重启后清空。支持按全部/允许/拒绝筛选、搜索进程/PID/目标、点击表头排序、双击或点“详情”弹出非模态详情气泡及一键复制。`127.0.0.1:6154` 是本机代理入口而非最终网站；“归属未知”是覆盖边界计数而非泄漏或拦截次数，不记录其他应用的连接明细。

## 7. 验收边界与安全开发

周期性配置与出口检查不是逐包密码学证明。物理断网恢复、整机重启/唤醒、过滤器崩溃、开机早期流量及未知归属仍需单独实机验收。签名和公证不构成零 IP 暴露或账号安全保证，详见[安全模型](../SECURITY.zh-CN.md)和[验证状态](FEATURE-STATUS.zh-CN.md)。

开发默认使用无宿主 **00 Guard Tests** 与离线 **01 Preview (Safe)**。`Guard/App/GuardPreviews.swift` 中的 20 个 `#Preview` 通过 Xcode Canvas 离线审阅主窗口、菜单栏弹窗与 Dock 角标各状态；生产 scheme 仅构建不激活。详见[贡献指南](../CONTRIBUTING.zh-CN.md)。
