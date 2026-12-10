import AppKit
import Foundation

/// Custom table cell rendering an Allowed / Denied capsule badge.
final class GuardDecisionCellView: NSView {
    private let pill = GuardStatusPill(compact: true)

    init(allowed: Bool) {
        super.init(frame: .zero)
        pill.configure(title: allowed ? L10n.text("允许", "Allowed") : L10n.text("拒绝", "Denied"),
                       symbol: allowed ? "checkmark" : "xmark",
                       color: allowed ? GuardTheme.sage : GuardTheme.clay)
        pill.translatesAutoresizingMaskIntoConstraints = false
        addSubview(pill)
        NSLayoutConstraint.activate([
            pill.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 2),
            pill.centerYAnchor.constraint(equalTo: centerYAnchor)
        ])
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }
}

/// Custom table cell rendering a recognized process row with icon and monospaced PID.
final class GuardProcessRowView: NSView {
    init(name: String, pid: Int32) {
        super.init(frame: .zero)
        let symbol = name.lowercased().contains("code") ? "terminal" : "app.badge.checkmark"
        let icon = NSImageView(image: NSImage(systemSymbolName: symbol, accessibilityDescription: nil) ?? NSImage())
        icon.symbolConfiguration = .init(pointSize: 13, weight: .medium)
        icon.contentTintColor = GuardTheme.sage
        icon.setContentHuggingPriority(.required, for: .horizontal)

        let title = NSTextField(labelWithString: name)
        title.font = .systemFont(ofSize: 13, weight: .medium)
        title.textColor = GuardTheme.ink
        title.lineBreakMode = .byTruncatingTail

        let pidBadge = NSTextField(labelWithString: "PID \(pid)")
        pidBadge.font = GuardTheme.mono(11.5, weight: .regular)
        pidBadge.textColor = GuardTheme.muted
        pidBadge.setContentHuggingPriority(.required, for: .horizontal)

        let row = NSStackView(views: [icon, title, NSView(), pidBadge])
        row.orientation = .horizontal
        row.alignment = .centerY
        row.spacing = 9
        row.translatesAutoresizingMaskIntoConstraints = false
        addSubview(row)
        NSLayoutConstraint.activate([
            row.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 8),
            row.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -8),
            row.centerYAnchor.constraint(equalTo: centerYAnchor)
        ])
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }
}

/// Two-column architecture and read-only IPv6 visibility tab view.
final class GuardNetworkArchitectureView: NSView {
    let ipv6Field = NSTextField(wrappingLabelWithString: "")

    init() {
        super.init(frame: .zero)
        let leftCard = GuardCard()
        leftCard.useRecessedFill = true
        let leftTitle = Self.heading(L10n.text("四步连接约束模型（非 VPN）", "Four-step socket boundary (not a VPN)"))
        let stepsText = L10n.text(
            "1. 系统拦截：NEFilterDataProvider 接管回环与出站流，不解析请求正文或凭据。\n" +
            "2. 身份归属：校验内核 audit_token 与 Anthropic 代码签名及同用户子进程血缘。\n" +
            "3. 专用入口：仅放行发往本机 Surge 专用 TCP 端口的连接，阻断直连与 UDP/QUIC。\n" +
            "4. 短租约熔断：持续只读核验 Surge 监听、置顶 IN-PORT 规则与出口探针，失效即掐断长连接。",
            "1. System filter: NEFilterDataProvider intercepts loopback and outbound sockets without inspecting payloads.\n" +
            "2. Identity check: Verifies kernel audit_token, Anthropic code signature, and same-user child lineage.\n" +
            "3. Dedicated ingress: Permits TCP only to the configured local Surge port; drops direct IP and UDP/QUIC.\n" +
            "4. Short-lease fail-stop: Audits Surge listener, top IN-PORT rule, and exit probe; revokes live flows on drift."
        )
        let stepsLabel = Self.body(stepsText, size: 12)
        let noteLabel = Self.body(
            L10n.text("日志中的 127.0.0.1:6154 是本机 Surge 代理入口而非目标网站；加密传输由 Surge 负责。",
                      "127.0.0.1:6154 in the journal is the local Surge proxy ingress, not the final website. Surge handles transport."),
            size: 11, muted: true
        )
        Self.embedStack([leftTitle, stepsLabel, noteLabel], in: leftCard, spacing: 9)

        let rightCard = GuardCard()
        rightCard.useRecessedFill = true
        let rightTitle = Self.heading(L10n.text("物理网卡 IPv6 设置（只读）", "Physical interface IPv6 (read-only)"))
        let readOnlyPill = GuardStatusPill(compact: true)
        readOnlyPill.configure(title: L10n.text("只读观察", "Read-only"), symbol: "eye", color: GuardTheme.cobalt)
        let rightHeader = NSStackView(views: [rightTitle, NSView(), readOnlyPill])
        rightHeader.orientation = .horizontal
        rightHeader.alignment = .centerY

        ipv6Field.font = GuardTheme.mono(12, weight: .medium)
        ipv6Field.textColor = GuardTheme.ink
        let ipv6Help = Self.body(GuardString.ipv6Help.text, size: 11, muted: true)
        Self.embedStack([rightHeader, ipv6Field, NSView(), ipv6Help], in: rightCard, spacing: 10)
        rightHeader.widthAnchor.constraint(equalTo: ipv6Field.widthAnchor).isActive = true

        let columns = NSStackView(views: [leftCard, rightCard])
        columns.orientation = .horizontal
        columns.distribution = .fillEqually
        columns.alignment = .top
        columns.spacing = 14
        columns.translatesAutoresizingMaskIntoConstraints = false
        addSubview(columns)
        NSLayoutConstraint.activate([
            columns.leadingAnchor.constraint(equalTo: leadingAnchor),
            columns.trailingAnchor.constraint(equalTo: trailingAnchor),
            columns.topAnchor.constraint(equalTo: topAnchor),
            columns.bottomAnchor.constraint(lessThanOrEqualTo: bottomAnchor),
            leftCard.heightAnchor.constraint(greaterThanOrEqualToConstant: 245),
            rightCard.heightAnchor.constraint(equalTo: leftCard.heightAnchor)
        ])
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    fileprivate static func heading(_ value: String) -> NSTextField {
        let f = NSTextField(labelWithString: value)
        f.font = .systemFont(ofSize: 13.5, weight: .semibold)
        f.textColor = GuardTheme.ink
        return f
    }

    fileprivate static func body(_ value: String, size: CGFloat = 12, muted: Bool = false) -> NSTextField {
        let f = NSTextField(wrappingLabelWithString: value)
        f.font = .systemFont(ofSize: size)
        f.textColor = muted ? GuardTheme.muted : GuardTheme.ink
        return f
    }

    fileprivate static func embedStack(_ views: [NSView], in card: NSView, spacing: CGFloat) {
        let stack = NSStackView(views: views)
        stack.orientation = .vertical
        stack.alignment = .leading
        stack.spacing = spacing
        stack.translatesAutoresizingMaskIntoConstraints = false
        card.addSubview(stack)
        for v in views where !(v is NSStackView) {
            v.widthAnchor.constraint(equalTo: stack.widthAnchor).isActive = true
        }
        NSLayoutConstraint.activate([
            stack.leadingAnchor.constraint(equalTo: card.leadingAnchor, constant: 16),
            stack.trailingAnchor.constraint(equalTo: card.trailingAnchor, constant: -16),
            stack.topAnchor.constraint(equalTo: card.topAnchor, constant: 14),
            stack.bottomAnchor.constraint(lessThanOrEqualTo: card.bottomAnchor, constant: -14)
        ])
    }
}

/// Two-column Settings, Login Item, and Live Filter Diagnostics tab view.
final class GuardSettingsDiagnosticsView: NSView {
    let configureButton = NSButton()
    let checkButton = NSButton()
    let enableButton = NSButton()
    let disableButton = NSButton()
    let hotReloadButton = NSButton()
    let desktopUpdateButton = NSButton()
    let loginToggle = NSButton()
    let loginSettingsButton = NSButton()
    let loginStatusLabel = NSTextField(wrappingLabelWithString: "")
    let autoUpdateToggle = NSButton()
    let updateCheckButton = NSButton()
    let updateStatusLabel = NSTextField(wrappingLabelWithString: "")
    let versionLabel = NSTextField(labelWithString: "")
    let reasonLabel = NSTextField(wrappingLabelWithString: "")
    let capacityLabel = NSTextField(wrappingLabelWithString: "")
    let checkTimeLabel = NSTextField(wrappingLabelWithString: "")
    let notificationsLabel = NSTextField(wrappingLabelWithString: "")

    init(target: AnyObject,
         onConfigure: Selector,
         onRecheck: Selector,
         onEnable: Selector,
         onDisable: Selector,
         onHotReload: Selector,
         onToggleDesktopUpdate: Selector,
         onLoginToggle: Selector,
         onOpenLoginSettings: Selector,
         onCheckUpdates: Selector,
         onToggleAutoUpdates: Selector,
         isPreview: Bool) {
        super.init(frame: .zero)

        let leftCard = GuardCard()
        leftCard.useRecessedFill = true
        let controlsTitle = GuardNetworkArchitectureView.heading(L10n.text("保护控制与启动项", "Protection controls & startup"))

        Self.styleButton(configureButton, title: "", symbol: "slider.horizontal.3", target: target, action: onConfigure)
        Self.styleButton(checkButton, title: L10n.text("重新检查", "Recheck"), symbol: "arrow.clockwise", target: target, action: onRecheck)
        Self.styleButton(enableButton, title: "", symbol: "checkmark.shield", target: target, action: onEnable)
        Self.styleButton(disableButton, title: GuardString.disable.text, symbol: "xmark.shield", target: target, action: onDisable)
        Self.styleButton(hotReloadButton, title: L10n.text("热更新绑定…", "Hot Reload Binding…"), symbol: "arrow.triangle.2.circlepath", target: target, action: onHotReload)
        Self.styleButton(desktopUpdateButton, title: L10n.text("允许 Claude 自更新 (15m)", "Allow Claude Update (15m)"), symbol: "arrow.down.app", target: target, action: onToggleDesktopUpdate)

        let row1 = NSStackView(views: [configureButton, checkButton])
        row1.orientation = .horizontal; row1.spacing = 8; row1.distribution = .fillEqually
        let row2 = NSStackView(views: [enableButton, disableButton])
        row2.orientation = .horizontal; row2.spacing = 8; row2.distribution = .fillEqually
        let row3 = NSStackView(views: [hotReloadButton, desktopUpdateButton])
        row3.orientation = .horizontal; row3.spacing = 8; row3.distribution = .fillEqually
        let divider = NSBox(); divider.boxType = .separator

        loginToggle.setButtonType(.switch)
        loginToggle.allowsMixedState = true
        loginToggle.title = L10n.text("登录 Mac 后自动启动 Guard", "Open Guard at login")
        loginToggle.font = .systemFont(ofSize: 12.5, weight: .medium)
        loginToggle.target = target
        loginToggle.action = onLoginToggle

        Self.styleButton(loginSettingsButton, title: L10n.text("系统登录项…", "System Login Items…"), symbol: nil, target: target, action: onOpenLoginSettings)
        loginSettingsButton.controlSize = .small
        loginSettingsButton.isEnabled = !isPreview

        let loginRow = NSStackView(views: [loginToggle, NSView(), loginSettingsButton])
        loginRow.orientation = .horizontal
        loginRow.alignment = .centerY

        loginStatusLabel.font = .systemFont(ofSize: 11.5)
        loginStatusLabel.textColor = GuardTheme.muted
        let loginHelp = GuardNetworkArchitectureView.body(
            L10n.text("仅启动 Guard，不打开 Claude、不修改 Surge；路径核验通过前保持阻断。",
                      "Starts Guard only, never Claude or Surge. Connections stay blocked until route checks pass."),
            size: 11, muted: true
        )
        GuardNetworkArchitectureView.embedStack([controlsTitle, row1, row2, row3, divider, loginRow, loginStatusLabel, loginHelp], in: leftCard, spacing: 9)
        for full in [row1, row2, row3, loginRow] { full.widthAnchor.constraint(equalTo: divider.widthAnchor).isActive = true }

        let rightCard = GuardCard()
        rightCard.useRecessedFill = true
        let diagTitle = GuardNetworkArchitectureView.heading(L10n.text("运行诊断与跟踪容量", "Runtime diagnostics & tracking"))
        let ver = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "Preview"
        let bld = Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String ?? "—"
        versionLabel.stringValue = "Guard \(ver) · " + L10n.text("构建 ", "Build ") + bld
        versionLabel.font = GuardTheme.mono(12, weight: .semibold)
        versionLabel.textColor = GuardTheme.ink

        Self.styleButton(updateCheckButton, title: L10n.text("检查更新…", "Check for Updates…"), symbol: "arrow.down.circle", target: target, action: onCheckUpdates)
        updateCheckButton.controlSize = .small
        let versionRow = NSStackView(views: [versionLabel, NSView(), updateCheckButton])
        versionRow.orientation = .horizontal
        versionRow.alignment = .centerY

        autoUpdateToggle.setButtonType(.switch)
        autoUpdateToggle.title = L10n.text("自动检查更新（手动确认安装）", "Check for updates automatically (manual install)")
        autoUpdateToggle.font = .systemFont(ofSize: 12, weight: .medium)
        autoUpdateToggle.target = target
        autoUpdateToggle.action = onToggleAutoUpdates
        updateStatusLabel.font = .systemFont(ofSize: 11)
        updateStatusLabel.textColor = GuardTheme.muted
        let diagDivider = NSBox(); diagDivider.boxType = .separator

        reasonLabel.font = .systemFont(ofSize: 12, weight: .medium)
        reasonLabel.textColor = GuardTheme.ink
        capacityLabel.font = GuardTheme.mono(11, weight: .regular)
        capacityLabel.textColor = GuardTheme.muted
        checkTimeLabel.font = GuardTheme.mono(11, weight: .regular)
        checkTimeLabel.textColor = GuardTheme.muted
        notificationsLabel.font = .systemFont(ofSize: 11.5)
        notificationsLabel.textColor = GuardTheme.muted

        GuardNetworkArchitectureView.embedStack([diagTitle, versionRow, autoUpdateToggle, updateStatusLabel, diagDivider, reasonLabel, capacityLabel, checkTimeLabel, notificationsLabel], in: rightCard, spacing: 8)
        versionRow.widthAnchor.constraint(equalTo: diagDivider.widthAnchor).isActive = true

        let columns = NSStackView(views: [leftCard, rightCard])
        columns.orientation = .horizontal
        columns.distribution = .fillEqually
        columns.alignment = .top
        columns.spacing = 14
        columns.translatesAutoresizingMaskIntoConstraints = false
        addSubview(columns)
        NSLayoutConstraint.activate([
            columns.leadingAnchor.constraint(equalTo: leadingAnchor),
            columns.trailingAnchor.constraint(equalTo: trailingAnchor),
            columns.topAnchor.constraint(equalTo: topAnchor),
            columns.bottomAnchor.constraint(lessThanOrEqualTo: bottomAnchor),
            leftCard.heightAnchor.constraint(greaterThanOrEqualToConstant: 245),
            rightCard.heightAnchor.constraint(equalTo: leftCard.heightAnchor)
        ])
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    private static func styleButton(_ button: NSButton, title: String, symbol: String?, target: AnyObject, action: Selector) {
        button.title = title
        button.target = target
        button.action = action
        button.bezelStyle = .rounded
        button.controlSize = .regular
        if let symbol {
            button.image = NSImage(systemSymbolName: symbol, accessibilityDescription: nil)
            button.imagePosition = .imageLeading
        }
    }
}
