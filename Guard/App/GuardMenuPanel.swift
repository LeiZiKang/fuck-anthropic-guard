import AppKit
import Foundation

final class GuardMenuPanel: NSView {
    static let panelSize = NSSize(width: 380, height: 382)
    private let statePill = GuardStatusPill(compact: true)
    private let stateLabel = NSTextField(wrappingLabelWithString: "")
    private let statusIcon = NSImageView()
    private let summaryCard = GuardCard()
    private let endpointValue = NSTextField(labelWithString: "")
    private let processValue = NSTextField(labelWithString: "")
    private let checkedLabel = NSTextField(wrappingLabelWithString: "")
    private let scopeLabel = NSTextField(wrappingLabelWithString: "")
    private let historyLabel = NSTextField(wrappingLabelWithString: "")
    private var checksPaused = false
    private let openAction: () -> Void
    private let checkAction: () -> Void
    private let quitAction: () -> Void
    private let launchAction: () -> Void
    let launchButton = NSButton()
    let quitButton = NSButton()
    let openButton = NSButton()
    let checkButton = NSButton()
    private let demoLabel = NSTextField(labelWithString: "")

    init(open: @escaping () -> Void, recheck: @escaping () -> Void, quit: @escaping () -> Void = {}, launch: @escaping () -> Void = {}) {
        openAction = open; checkAction = recheck; quitAction = quit; launchAction = launch
        super.init(frame: NSRect(origin: .zero, size: Self.panelSize))
        wantsLayer = true

        let title = NSTextField(labelWithString: "Guard")
        title.font = GuardTheme.editorial(23)
        title.textColor = GuardTheme.ink

        demoLabel.font = .systemFont(ofSize: 10, weight: .semibold)
        demoLabel.textColor = GuardTheme.clay

        let heading = NSStackView(views: [title, statePill, NSView(), demoLabel])
        heading.orientation = .horizontal
        heading.alignment = .centerY
        heading.spacing = 8

        stateLabel.font = .systemFont(ofSize: 15, weight: .semibold)
        statusIcon.symbolConfiguration = .init(pointSize: 18, weight: .semibold)
        statusIcon.widthAnchor.constraint(equalToConstant: 22).isActive = true
        let stateRow = NSStackView(views: [statusIcon, stateLabel])
        stateRow.orientation = .horizontal
        stateRow.alignment = .centerY
        stateRow.spacing = 8

        scopeLabel.font = .systemFont(ofSize: 11.5)
        scopeLabel.textColor = GuardTheme.muted

        summaryCard.useRecessedFill = true
        summaryCard.cornerRadiusValue = 10
        endpointValue.font = GuardTheme.mono(11.5, weight: .medium)
        endpointValue.textColor = GuardTheme.ink
        processValue.font = GuardTheme.mono(11.5, weight: .semibold)
        processValue.textColor = GuardTheme.ink
        checkedLabel.font = GuardTheme.mono(11, weight: .regular)
        checkedLabel.textColor = GuardTheme.muted
        historyLabel.font = .systemFont(ofSize: 11)
        historyLabel.textColor = GuardTheme.muted

        let endpointRow = Self.kvRow(key: L10n.text("专用入口", "Dedicated endpoint"), valueView: endpointValue)
        let processRow = Self.kvRow(key: L10n.text("已识别进程", "Recognized processes"), valueView: processValue)
        let boxDivider = NSBox(); boxDivider.boxType = .separator

        let cardStack = NSStackView(views: [endpointRow, processRow, boxDivider, checkedLabel, historyLabel])
        cardStack.orientation = .vertical
        cardStack.alignment = .leading
        cardStack.spacing = 7
        cardStack.translatesAutoresizingMaskIntoConstraints = false
        summaryCard.addSubview(cardStack)
        for row in [endpointRow, processRow, boxDivider, checkedLabel, historyLabel] {
            row.widthAnchor.constraint(equalTo: cardStack.widthAnchor).isActive = true
        }
        NSLayoutConstraint.activate([
            cardStack.leadingAnchor.constraint(equalTo: summaryCard.leadingAnchor, constant: 12),
            cardStack.trailingAnchor.constraint(equalTo: summaryCard.trailingAnchor, constant: -12),
            cardStack.topAnchor.constraint(equalTo: summaryCard.topAnchor, constant: 10),
            cardStack.bottomAnchor.constraint(equalTo: summaryCard.bottomAnchor, constant: -10)
        ])

        let content = NSStackView(views: [heading, stateRow, scopeLabel, summaryCard])
        content.orientation = .vertical
        content.alignment = .leading
        content.spacing = 10
        content.translatesAutoresizingMaskIntoConstraints = false
        addSubview(content)
        for child in content.arrangedSubviews {
            child.widthAnchor.constraint(equalTo: content.widthAnchor).isActive = true
            child.setContentCompressionResistancePriority(.required, for: .vertical)
        }

        openButton.target = self; openButton.action = #selector(openMain)
        checkButton.target = self; checkButton.action = #selector(checkNow)
        for button in [openButton, checkButton] {
            button.bezelStyle = .rounded
            button.controlSize = .regular
        }
        let actions = NSStackView(views: [openButton, checkButton])
        actions.orientation = .horizontal
        actions.spacing = 10
        actions.distribution = .fillEqually

        launchButton.target = self; launchButton.action = #selector(launchClaude)
        launchButton.bezelStyle = .rounded
        launchButton.image = NSImage(systemSymbolName: "play.fill", accessibilityDescription: nil)
        launchButton.imagePosition = .imageLeading
        launchButton.contentTintColor = GuardTheme.sage

        quitButton.bezelStyle = .rounded
        quitButton.contentTintColor = GuardTheme.clay
        quitButton.target = self; quitButton.action = #selector(quitAll)

        let buttons = NSStackView(views: [launchButton, actions, quitButton])
        buttons.orientation = .vertical
        buttons.spacing = 9
        actions.widthAnchor.constraint(equalTo: buttons.widthAnchor).isActive = true
        quitButton.widthAnchor.constraint(equalTo: buttons.widthAnchor).isActive = true
        launchButton.widthAnchor.constraint(equalTo: buttons.widthAnchor).isActive = true
        buttons.translatesAutoresizingMaskIntoConstraints = false
        addSubview(buttons)

        NSLayoutConstraint.activate([
            content.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 18),
            content.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -18),
            content.topAnchor.constraint(equalTo: topAnchor, constant: 18),
            buttons.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 18),
            buttons.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -18),
            buttons.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -18),
            content.bottomAnchor.constraint(lessThanOrEqualTo: buttons.topAnchor, constant: -12)
        ])
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    override var wantsUpdateLayer: Bool { true }
    override func updateLayer() { layer?.backgroundColor = GuardTheme.card.cgColor }
    override func viewDidChangeEffectiveAppearance() { super.viewDidChangeEffectiveAppearance(); needsDisplay = true }

    private static func kvRow(key: String, valueView: NSTextField) -> NSStackView {
        let keyLabel = NSTextField(labelWithString: key)
        keyLabel.font = .systemFont(ofSize: 11.5)
        keyLabel.textColor = GuardTheme.muted
        let row = NSStackView(views: [keyLabel, NSView(), valueView])
        row.orientation = .horizontal
        row.alignment = .centerY
        return row
    }

    static func symbol(for state: GuardUIState) -> String {
        switch state {
        case .paused: return "pause.circle"
        case .verified: return "checkmark.shield"
        case .blocked: return "hand.raised"
        case .checking: return "exclamationmark.shield"
        case .disabled: return "shield.slash"
        }
    }

    static func title(for state: GuardUIState) -> String {
        switch state {
        case .paused: return L10n.text("检查已暂停 · 等待手动恢复", "Checks paused · Resume manually")
        case .verified: return L10n.text("保护已就绪", "Protection ready")
        case .blocked: return L10n.text("连接已阻断", "Connections blocked")
        case .checking: return L10n.text("正在确认保护", "Checking protection")
        case .disabled: return L10n.text("保护未开启", "Protection off")
        }
    }

    func update(_ snapshot: GuardUISnapshot, processCount: Int, port: UInt16?, preview: Bool, startupGrace: Bool = false) {
        checksPaused = snapshot.state == .paused
        let indicator = GuardMenuIndicator.resolve(snapshot, processCount: processCount, startupGrace: startupGrace)
        let tone = GuardTheme.tone(for: indicator)
        statePill.configure(title: indicator.shortBadgeTitle, symbol: indicator.glyphSymbol, color: tone)
        stateLabel.stringValue = indicator.title
        stateLabel.textColor = GuardTheme.ink
        statusIcon.image = indicator.image()
        summaryCard.accent = indicator == .protected ? GuardTheme.sage : (indicator == .attention || indicator == .paused ? GuardTheme.clay : nil)

        demoLabel.stringValue = preview ? L10n.text("离线示例", "OFFLINE SAMPLE") : ""
        endpointValue.stringValue = port.map { "127.0.0.1:\($0)" } ?? L10n.text("未配置", "Not configured")
        processValue.stringValue = String(processCount)

        if let date = snapshot.lastStatusAt {
            let f = DateFormatter(); f.dateFormat = "HH:mm:ss"
            checkedLabel.stringValue = L10n.text("过滤器心跳 · ", "Filter sync · ") + f.string(from: date) +
                (snapshot.journalFresh ? "" : L10n.text(" · 已过期", " · stale"))
            checkedLabel.textColor = snapshot.journalFresh ? GuardTheme.muted : GuardTheme.clay
        } else {
            checkedLabel.stringValue = L10n.text("尚未收到过滤器状态", "No filter status received")
            checkedLabel.textColor = GuardTheme.muted
        }

        if snapshot.desktopUpdateActive {
            let countdown = GuardUISnapshot.formattedCountdown(snapshot.desktopUpdateRemainingSeconds)
            scopeLabel.stringValue = L10n.text("Claude 自更新窗口 · 剩余 \(countdown)", "Claude update window · \(countdown) left")
        } else if snapshot.hotReloadAvailable {
            scopeLabel.stringValue = L10n.text("配置摘要已变更 · 打开主窗口热更新", "Profile digest changed · Open to hot reload")
        } else {
            scopeLabel.stringValue = Self.title(for: snapshot.state) + " · " + L10n.text("仅覆盖已识别客户端", "Recognized clients only")
        }
        historyLabel.stringValue = L10n.text("最近10分钟检查中断：", "Interruptions (10 min): ") + String(snapshot.recentInterruptions)
        if let last = snapshot.lastInterruptionAt {
            let f = DateFormatter(); f.dateFormat = "HH:mm:ss"
            historyLabel.stringValue += "\n" + f.string(from: last) + " · " + snapshot.lastInterruptionReason
        }

        launchButton.title = ProtectedDesktopLaunch.title
        launchButton.toolTip = ProtectedDesktopLaunch.help
        launchButton.isEnabled = ProtectedDesktopLaunch.ready(snapshot)
        quitButton.title = L10n.text("退出全部 Claude 进程…", "Quit all Claude processes…")
        quitButton.isEnabled = processCount > 0
        quitButton.setAccessibilityLabel(quitButton.title)
        quitButton.toolTip = L10n.text("确认后退出已识别客户端及子进程；Guard 和 Surge 保持运行。", "Confirm to quit recognized clients and children; Guard and Surge stay running.")
        openButton.title = L10n.text("打开主窗口", "Open window")
        checkButton.title = checksPaused ? L10n.text("恢复连接检查…", "Resume checks…") : L10n.text("重新检查", "Recheck")
        checkButton.isEnabled = !snapshot.pending
        openButton.setAccessibilityLabel(openButton.title)
        checkButton.setAccessibilityLabel(checkButton.title)
    }

    @objc private func openMain() { openAction() }
    @objc private func checkNow() { if checksPaused { openAction() } else { checkAction() } }
    @objc private func quitAll() { quitAction() }
    @objc private func launchClaude() { launchAction() }
}
