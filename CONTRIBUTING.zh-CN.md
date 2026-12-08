# 贡献指南

[English](CONTRIBUTING.md) | **简体中文**

请将产品范围严格保持在已识别 Claude 进程可见性、只读 IPv6 检查与可选的本机 Surge 连接过滤。**不要**增加代理转发、VPN／SSH 隧道、VPS 凭据、自动改写 Surge 或系统网络配置、遥测上报或账号清理功能。

## 安全的离线开发

- 打开 `ClaudeConnectionWatcher.xcodeproj`，默认使用 **00 Guard Tests**（无宿主 `XCTest` 单元测试）与 **01 Preview (Safe)**（纯内存样本数据离线界面，绝不激活生产网络扩展或注册登录项）。
- 使用 `Guard/App/GuardPreviews.swift` 中的 17 个独立场景 `#Preview` 在 Xcode Canvas 中审阅主窗口深浅色及各状态、菜单栏弹窗与 Dock 状态角标。
- 保持单个 Swift 文件职责清晰（`≤ 400` 行），代码注释统一使用英文。
- 提交 PR 前在本地执行完整离线校验：

```bash
python3 scripts/test_publish_release.py
python3 scripts/ci/test_release.py
bash scripts/test.sh
CCW_BUILD_MODE=host bash scripts/build.sh
```

- 自动化测试绝不能激活生产系统扩展、修改代理／路由／DNS 或终止用户的真实应用。生产系统扩展实机验收必须在隔离且明确获准的签名 macOS 环境进行。

## 分支、文档与发布

- 在聚焦的 `feature/<topic>` 分支开发并通过 PR 合入 `main`；用户可见行为变更时同步更新双语文档（`README.md` / `README.zh-CN.md`、`docs/UserGuide.md` / `docs/UserGuide.zh-CN.md`、`docs/FEATURE-STATUS.md` / `docs/FEATURE-STATUS.zh-CN.md`，并运行 `python3 scripts/render-guide.py` 重新生成内置 HTML 说明书）。
- 如实披露尚未验证的运行边界；不宣称零 IP 泄漏、所有系统异常下绝对闭合或任何账号安全保证。
- 严禁提交私钥、API Token、真实 Surge 配置、描述文件、`.p12`/`.p8` 签名导出件或个人本机路径。
- 正式版本合入 `main` 后由受控 GitHub Actions 流水线完成编译、签名、公证、独立校验与发布，详见 [自动发布说明](docs/AUTOMATED-RELEASES.md)。
