import AppKit
import Foundation

final class AppDelegate: NSObject, NSApplicationDelegate, NSWindowDelegate, NSTableViewDataSource, NSTableViewDelegate, NSSearchFieldDelegate {
    var window: NSWindow!
    var rootContainerView: NSView?
    let model: WatcherModel
    var renderOnly = false
    var syncSystemDockIcon = true
    private let uptime: () -> TimeInterval
    private var menuStartedAt: TimeInterval
    private var baseAppIcon: NSImage?
    private(set) var currentStatusIndicator: GuardMenuIndicator?
    private(set) var currentDockIconImage: NSImage?
    var statusItem: NSStatusItem?
    private var lastMenuTitle = ""
    let popover = NSPopover()
    let infoPopover = GuardInfoPopover()
    var menuPanel: GuardMenuPanel?
    var stateLabel = NSTextField(wrappingLabelWithString: "")
    var detailLabel = NSTextField(wrappingLabelWithString: "")
    var heroBadge = GuardStatusPill()
    var emblemBox = NSView()
    var stateIcon = NSImageView()
    var heroCard = GuardCard()
    var routeStrip = GuardRouteStripView()
    var primaryButton = NSButton()
    var hotReloadButton = NSButton()
    var launchButton = NSButton()
    var updateBannerCard = GuardCard()
    var updateBannerLabel = NSTextField(wrappingLabelWithString: "")
    var updateBannerActionButton = NSButton()
    private var launchingClaude = false
    var launchFeedback = NSTextField(wrappingLabelWithString: "")
    var metrics: [GuardMetric] = []
    var processCountLabel = NSTextField(labelWithString: "")
    var emptyProcessesLabel = NSTextField(wrappingLabelWithString: "")
    var processTable = NSTableView()
    var eventTable = NSTableView()
    var eventFilter = NSSegmentedControl()
    var eventNoteLabel = NSTextField(wrappingLabelWithString: "")
    var eventEmptyLabel = NSTextField(wrappingLabelWithString: "")
    var visibleEvents: [GuardConnectionEvent] = []
    var eventSignature = ""
    var searchField = NSSearchField()
    var query = ""
    var sortKey = "time"
    var sortAscending = false
    var detailButton = NSButton()
    var copyButton = NSButton()
    var architectureView: GuardNetworkArchitectureView?
    var settingsView: GuardSettingsDiagnosticsView?
    let loginItem = GuardLoginItem.system()
    let updater: GuardUpdater
    var installingSparkleUpdate = false
    var checkUpdatesMenuItem: NSMenuItem?
    var selectedEventFilter = 0
    var tabSelector = NSSegmentedControl()
    var panels: [NSView] = []
    var selectedPanel = 0
    var rowsSignature = ""
    var contentWidth: NSLayoutConstraint?
    var contentHeight: NSLayoutConstraint?

    init(model: WatcherModel, uptime: @escaping () -> TimeInterval = { ProcessInfo.processInfo.systemUptime }) {
        self.model = model
        self.uptime = uptime
        self.menuStartedAt = uptime()
        self.updater = GuardUpdater(isPreview: model.isPreview || GuardUpdater.isRunningInPreview)
        super.init()
        self.updater.onChange = { [weak self] in self?.updateUpdaterUI() }
        self.updater.onWillRelaunchForUpdate = { [weak self] in
            guard let self else { return }
            self.installingSparkleUpdate = true
            self.model.lock()
        }
        self.updater.onUpdateCycleFinished = { [weak self] in
            self?.installingSparkleUpdate = false
        }
        if let url = Bundle.main.url(forResource: "Watcher", withExtension: "icns"),
           let icon = NSImage(contentsOf: url) {
            baseAppIcon = icon
        }
    }

    func text(_ value: String, size: CGFloat = 13, weight: NSFont.Weight = .regular, secondary: Bool = false) -> NSTextField {
        let v = NSTextField(wrappingLabelWithString: value)
        v.font = .systemFont(ofSize: size, weight: weight)
        v.textColor = secondary ? GuardTheme.muted : GuardTheme.ink
        v.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        return v
    }

    func stack(_ views: [NSView], axis: NSUserInterfaceLayoutOrientation = .vertical, spacing: CGFloat = 12) -> NSStackView {
        let v = NSStackView(views: views)
        v.orientation = axis; v.spacing = spacing; v.distribution = .fill
        v.alignment = axis == .vertical ? .leading : .centerY
        return v
    }

    func fill(_ child: NSView, in parent: NSView, padding: CGFloat = 18) {
        child.translatesAutoresizingMaskIntoConstraints = false
        parent.addSubview(child)
        NSLayoutConstraint.activate([
            child.leadingAnchor.constraint(equalTo: parent.leadingAnchor, constant: padding),
            child.trailingAnchor.constraint(equalTo: parent.trailingAnchor, constant: -padding),
            child.topAnchor.constraint(equalTo: parent.topAnchor, constant: padding),
            child.bottomAnchor.constraint(equalTo: parent.bottomAnchor, constant: -padding)
        ])
    }

    func button(_ title: String, _ action: Selector, symbol: String? = nil) -> NSButton {
        let b = NSButton(title: title, target: self, action: action)
        b.bezelStyle = .rounded; b.controlSize = .regular
        if let symbol { b.image = NSImage(systemSymbolName: symbol, accessibilityDescription: nil); b.imagePosition = .imageLeading }
        b.setContentHuggingPriority(.required, for: .horizontal)
        return b
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        menuStartedAt = uptime()
        if !renderOnly { NSApp.setActivationPolicy(.regular) }
        window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 1060, height: 840),
                          styleMask: [.titled, .closable, .miniaturizable, .resizable],
                          backing: .buffered, defer: false)
        window.delegate = self; window.isReleasedWhenClosed = false
        window.minSize = NSSize(width: 920, height: 750)
        window.backgroundColor = GuardTheme.canvas
        buildInterface(targetSize: window.contentLayoutRect.size)
        window.setContentSize(NSSize(width: 1060, height: 840))
        window.contentMinSize = NSSize(width: 920, height: 750)
        window.center()
        if !renderOnly { show() }
    }

    func buildCanvasRootView(size: NSSize = NSSize(width: 1060, height: 840)) -> NSView {
        renderOnly = true
        syncSystemDockIcon = false
        menuStartedAt = uptime()
        buildInterface(targetSize: size)
        contentWidth?.constant = size.width
        contentHeight?.constant = size.height
        rootContainerView?.layoutSubtreeIfNeeded()
        return rootContainerView ?? NSView()
    }

    func setLaunchingState(busy: Bool, feedback: String) {
        launchingClaude = busy
        launchFeedback.stringValue = feedback
        launchFeedback.isHidden = feedback.isEmpty
    }

    /// Synchronizes both Menu Bar and Dock status indicators from a single resolved `GuardMenuIndicator`.
    func applyStatusIndicator(_ indicator: GuardMenuIndicator, snapshot: GuardUISnapshot) {
        let menuTitle = "Guard · " + indicator.title + " · " + GuardMenuPanel.title(for: snapshot.state)
        if currentStatusIndicator != indicator {
            currentStatusIndicator = indicator
            statusItem?.button?.image = indicator.image()
            let dockImage = GuardDockIcon.image(base: baseAppIcon, indicator: indicator)
            currentDockIconImage = dockImage
            if syncSystemDockIcon && !renderOnly {
                NSApp.applicationIconImage = dockImage
                NSApp.dockTile.display()
            }
        }
        if lastMenuTitle != menuTitle {
            statusItem?.button?.toolTip = menuTitle
            statusItem?.button?.setAccessibilityLabel(menuTitle)
            lastMenuTitle = menuTitle
        }
    }

    func render() {
        let snapshot = model.presentation
        let startupGrace = uptime() - menuStartedAt < 8
        let indicator = GuardMenuIndicator.resolve(snapshot, processCount: model.rows.count, startupGrace: startupGrace)
        let tone = GuardTheme.tone(for: indicator)

        let title: String; let subtitle: String; let symbol: String
        switch snapshot.state {
        case .verified:
            title = snapshot.recentlyRecovered ? L10n.text("连接已恢复 · 观察稳定性", "Connection restored · Observing stability") : L10n.text("连接保护已就绪", "Connection protection is ready")
            subtitle = L10n.text("已识别客户端可通过已验证的 Surge 专用路径连接。", "Recognized clients may connect through the verified Surge route.")
                + (snapshot.recentInterruptions > 0 ? L10n.text("  ·  最近10分钟中断 \(snapshot.recentInterruptions) 次", "  ·  \(snapshot.recentInterruptions) interruptions in 10 min") : "")
            symbol = snapshot.recentlyRecovered ? "exclamationmark.shield.fill" : "checkmark.shield.fill"
        case .paused:
            title = L10n.text("连接检查已暂停", "Connection checks are paused")
            subtitle = snapshot.pausedExplanation
            symbol = "pause.circle.fill"
        case .blocked:
            title = L10n.text("已识别连接已阻断", "Recognized connections are blocked")
            subtitle = snapshot.hotReloadAvailable
                ? L10n.text("Surge 配置摘要已变更且仍满足安全契约；过滤器持续保持阻断，审阅并热更新绑定即可恢复。",
                            "Surge profile digest changed while the security contract still holds. Review and hot-reload without disabling protection.")
                : L10n.text("当前未发放连接许可。确认 Surge 入口与策略后再恢复检查。", "Connection permission is withheld. Verify Surge ingress and policy before resuming.")
            symbol = "hand.raised.fill"
        case .disabled:
            title = L10n.text("系统保护尚未开启", "System protection is not enabled")
            subtitle = L10n.text("先配置 Surge 专用入口与预期出口 IP，再启用系统级过滤保护。", "Configure a dedicated Surge port and expected exit IP, then enable protection.")
            symbol = "shield.slash.fill"
        case .checking:
            title = L10n.text("正在确认保护状态", "Confirming protection status")
            subtitle = L10n.text("系统过滤执行或路径证据尚未确认，请勿视为已保护。", "Filter enforcement or route evidence is unconfirmed; do not treat as protected.")
            symbol = "clock.badge.exclamationmark"
        }

        stateLabel.stringValue = title; detailLabel.stringValue = subtitle
        stateIcon.image = NSImage(systemSymbolName: symbol, accessibilityDescription: title)
        stateIcon.contentTintColor = tone
        emblemBox.layer?.backgroundColor = tone.withAlphaComponent(0.14).cgColor
        heroBadge.configure(title: indicator.title, symbol: indicator.glyphSymbol, color: tone)
        heroCard.accent = snapshot.state == .disabled ? nil : tone

        routeStrip.update(port: model.config.proxy?.port, policy: model.config.surgePolicy, lastStatusAt: snapshot.lastStatusAt, fresh: snapshot.journalFresh)
        applyStatusIndicator(indicator, snapshot: snapshot)
        menuPanel?.update(snapshot, processCount: model.rows.count, port: model.config.proxy?.port, preview: model.isPreview, startupGrace: startupGrace)

        let canLaunch = !launchingClaude && ProtectedDesktopLaunch.ready(snapshot)
        launchButton.isHidden = snapshot.hotReloadAvailable
        launchButton.isEnabled = canLaunch; launchButton.title = ProtectedDesktopLaunch.title
        menuPanel?.launchButton.isEnabled = canLaunch

        hotReloadButton.isHidden = !snapshot.hotReloadAvailable
        hotReloadButton.isEnabled = snapshot.canHotReload
        hotReloadButton.title = L10n.text("审阅并热更新…", "Review & Hot Reload…")

        if snapshot.desktopUpdateActive {
            let countdown = GuardUISnapshot.formattedCountdown(snapshot.desktopUpdateRemainingSeconds)
            updateBannerCard.isHidden = false
            updateBannerCard.accent = GuardTheme.amber
            updateBannerLabel.stringValue = L10n.text(
                "Claude Desktop 自更新窗口已开启 · 剩余 \(countdown) · 仅限官方 Claude Desktop 使用已验证 Surge 代理或官方下载域更新，结束或异常时立即撤销。",
                "Claude Desktop self-update window open · \(countdown) left · Official Claude Desktop only via verified Surge proxy or official download hosts; revokes immediately on close or drift."
            )
            updateBannerActionButton.title = L10n.text("结束更新窗口", "End update window")
            updateBannerActionButton.action = #selector(toggleDesktopUpdateWindow)
            updateBannerActionButton.isEnabled = !snapshot.pending
        } else if snapshot.desktopVersionUpdated {
            updateBannerCard.isHidden = false
            updateBannerCard.accent = GuardTheme.sage
            updateBannerLabel.stringValue = L10n.text(
                "检测到 Claude Desktop 已完成更新，自更新窗口已自动关闭。若更新器已重开 Claude，请点击右侧以受保护模式重启。",
                "Claude Desktop update detected and self-update window auto-closed. Relaunch Claude protected if the updater reopened it."
            )
            updateBannerActionButton.title = L10n.text("受保护重启 Claude", "Relaunch protected")
            updateBannerActionButton.action = #selector(relaunchProtectedClaudeAfterUpdate)
            updateBannerActionButton.isEnabled = canLaunch
        } else {
            updateBannerCard.isHidden = true
        }

        let resumeTitle = snapshot.configured == true ? L10n.text("恢复连接检查…", "Resume checks…") : GuardString.enable.text
        if !snapshot.monitoring && snapshot.configured == true {
            primaryButton.title = resumeTitle; primaryButton.action = #selector(enable)
        } else if snapshot.state == .verified {
            primaryButton.title = L10n.text("阻断 Claude 连接…", "Block Claude…"); primaryButton.action = #selector(lock)
        } else if snapshot.state == .checking || snapshot.monitoring {
            primaryButton.title = L10n.text("重新检查", "Recheck"); primaryButton.action = #selector(recheck)
        } else {
            primaryButton.title = resumeTitle; primaryButton.action = #selector(enable)
        }
        primaryButton.isEnabled = !snapshot.pending

        for (i, pair) in zip(metrics, [snapshot.allowed, snapshot.denied, snapshot.unknown]).enumerated() {
            pair.0.value.stringValue = pair.1.map(String.init) ?? "—"
            pair.0.isSelectedFilter = selectedPanel == 0 && ((i == 0 && selectedEventFilter == 1) || (i == 1 && selectedEventFilter == 2))
        }

        processCountLabel.stringValue = L10n.text("已识别 \(model.rows.count) 个客户端进程", "\(model.rows.count) recognized client processes")
        emptyProcessesLabel.isHidden = !model.rows.isEmpty
        let signature = model.rows.map { "\($0.pid):\($0.name)" }.joined(separator: "|")
        if signature != rowsSignature { rowsSignature = signature; processTable.reloadData() }

        architectureView?.ipv6Field.stringValue = model.ipv6
        if let settings = settingsView {
            settings.configureButton.title = snapshot.canEdit ? L10n.text("配置入口…", "Configure endpoint…") : L10n.text("查看入口…", "View endpoint…")
            settings.configureButton.isEnabled = !snapshot.pending
            settings.enableButton.title = snapshot.state == .verified ? L10n.text("保护已启用", "Protection enabled") : resumeTitle
            settings.enableButton.isEnabled = snapshot.canEnable
            settings.disableButton.isEnabled = !snapshot.pending && snapshot.configured == true
            settings.hotReloadButton.title = L10n.text("热更新绑定…", "Hot Reload Binding…")
            settings.hotReloadButton.isEnabled = snapshot.canHotReload
            if snapshot.desktopUpdateActive {
                let countdown = GuardUISnapshot.formattedCountdown(snapshot.desktopUpdateRemainingSeconds)
                settings.desktopUpdateButton.title = L10n.text("结束自更新 (\(countdown))", "End Update (\(countdown))")
                settings.desktopUpdateButton.isEnabled = !snapshot.pending
            } else {
                settings.desktopUpdateButton.title = L10n.text("允许 Claude 自更新 (15m)", "Allow Claude Update (15m)")
                settings.desktopUpdateButton.isEnabled = snapshot.canStartDesktopUpdate
            }
            settings.checkButton.title = snapshot.state == .paused ? L10n.text("刷新过滤器状态", "Refresh filter status") : L10n.text("重新检查", "Recheck")
            settings.checkButton.isEnabled = !snapshot.pending
            settings.reasonLabel.stringValue = snapshot.displayedReason.isEmpty ? model.state : snapshot.displayedReason
            settings.capacityLabel.stringValue = model.isPreview ? L10n.text("示例容量：进程记录 4/4096 · 已回收 128 · 待核验 0", "Sample capacity: records 4/4096 · Reclaimed 128 · Pending 0") : snapshot.capacityDetail
            if let date = snapshot.lastStatusAt {
                let f = DateFormatter(); f.dateFormat = "HH:mm:ss"
                settings.checkTimeLabel.stringValue = L10n.text("最后过滤器心跳：", "Last filter status: ") + f.string(from: date) + (snapshot.journalFresh ? "" : L10n.text("（已过期）", " (stale)"))
            } else {
                settings.checkTimeLabel.stringValue = L10n.text("尚未收到过滤器状态", "No filter status received yet")
            }
            settings.notificationsLabel.stringValue = snapshot.notifications
            updateUpdaterUI()
        }
        renderEvents(snapshot)
    }

    func renderEvents(_ snapshot: GuardUISnapshot) {
        let selectedID = visibleEvents.indices.contains(eventTable.selectedRow) ? visibleEvents[eventTable.selectedRow].id : nil
        visibleEvents = GuardEventQuery.apply(snapshot.events, filter: selectedEventFilter, query: query, key: sortKey, ascending: sortAscending)
        let signature = String(selectedEventFilter) + query + sortKey + String(sortAscending) + L10n.language.rawValue + String(describing: snapshot.events)
        if signature != eventSignature {
            eventSignature = signature; eventTable.reloadData()
            if let id = selectedID, let index = visibleEvents.firstIndex(where: { $0.id == id }) {
                eventTable.selectRowIndexes(IndexSet(integer: index), byExtendingSelection: false)
            } else { eventTable.deselectAll(nil) }
        }
        let hasSelection = visibleEvents.indices.contains(eventTable.selectedRow)
        detailButton.isEnabled = hasSelection; copyButton.isEnabled = hasSelection
        eventEmptyLabel.isHidden = !visibleEvents.isEmpty
        eventEmptyLabel.stringValue = !snapshot.journalAvailable
            ? L10n.text("当前过滤扩展尚未提供连接明细。", "The current filter does not provide connection details yet.")
            : (query.isEmpty ? L10n.text("暂无此类记录；等待已识别客户端产生新连接。", "No records in this category yet.") : L10n.text("没有匹配结果，请调整关键词或清空搜索。", "No matches. Adjust or clear your search."))
        eventNoteLabel.stringValue = (!snapshot.journalFresh ? L10n.text("状态未同步 · ", "Status not current · ") : "")
            + L10n.text("最近 80 条仅存过滤器内存，重启扩展后清空。拒绝含已有长连接被撤销；未知归属只计数，不记录其他应用历史。",
                        "Latest 80 events live only in filter memory and clear on restart. Denials include revoked flows; unknown owners count without logging unrelated apps.")
    }
}
