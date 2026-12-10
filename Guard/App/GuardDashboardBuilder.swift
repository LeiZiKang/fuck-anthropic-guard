import AppKit
import Foundation

extension AppDelegate {
    func buildInterface(targetSize: NSSize? = nil) {
        window?.title = model.isPreview ? GuardString.previewTitle.text : "fuck-anthropic guard"
        popover.close(); infoPopover.close()
        rowsSignature = ""; eventSignature = ""; panels.removeAll(); metrics.removeAll()

        let scroll = NSScrollView()
        scroll.hasVerticalScroller = true; scroll.autohidesScrollers = true
        scroll.drawsBackground = true; scroll.backgroundColor = GuardTheme.canvas

        let body = TopAlignedStack()
        body.distribution = .fill; body.setHuggingPriority(.required, for: .vertical)
        body.orientation = .vertical; body.alignment = .leading; body.spacing = 14
        body.edgeInsets = NSEdgeInsets(top: 20, left: 26, bottom: 18, right: 26)
        body.translatesAutoresizingMaskIntoConstraints = false
        scroll.documentView = body

        let resolvedSize = targetSize ?? window?.contentLayoutRect.size ?? NSSize(width: 1060, height: 840)
        let container = NSView(frame: NSRect(origin: .zero, size: resolvedSize))
        container.autoresizingMask = [.width, .height]
        rootContainerView = container
        window?.contentView = container
        contentWidth = container.widthAnchor.constraint(equalToConstant: resolvedSize.width)
        contentHeight = container.heightAnchor.constraint(equalToConstant: resolvedSize.height)
        contentWidth?.isActive = true; contentHeight?.isActive = true
        fill(scroll, in: container, padding: 0)
        NSLayoutConstraint.activate([
            body.leadingAnchor.constraint(equalTo: scroll.contentView.leadingAnchor),
            body.trailingAnchor.constraint(equalTo: scroll.contentView.trailingAnchor),
            body.topAnchor.constraint(equalTo: scroll.contentView.topAnchor),
            body.heightAnchor.constraint(greaterThanOrEqualTo: scroll.contentView.heightAnchor)
        ])
        func add(_ v: NSView) {
            body.addArrangedSubview(v)
            v.widthAnchor.constraint(equalTo: body.widthAnchor, constant: -52).isActive = true
        }

        let wordmark = text("Guard", size: 30); wordmark.font = GuardTheme.editorial(30)
        let subtitle = text(L10n.text("Claude 本机连接防火墙 · Surge 专用路径核验", "Local Claude socket firewall · Verified Surge route boundary"), size: 12, secondary: true)
        let titleBlock = stack([wordmark, subtitle], spacing: 2)
        titleBlock.setContentHuggingPriority(.required, for: .horizontal)

        let picker = NSPopUpButton()
        picker.addItems(withTitles: ["简体中文", "English"])
        picker.selectItem(at: L10n.language == .chinese ? 0 : 1)
        picker.controlSize = .regular; picker.target = self; picker.action = #selector(changeLanguage(_:))
        picker.setAccessibilityLabel(GuardString.language.text)

        let head = stack([titleBlock, NSView(), picker,
                          button(L10n.text("外观", "Theme"), #selector(toggleTheme), symbol: "circle.lefthalf.filled"),
                          button(GuardString.manual.text, #selector(manual), symbol: "book")], axis: .horizontal, spacing: 8)
        add(head)

        if model.isPreview {
            let banner = GuardCard(); banner.accent = GuardTheme.amber; banner.cornerRadiusValue = 9
            let demo = text(L10n.text("离线界面预览 · 示例数据仅供审阅，不操作真实进程、系统扩展或 Surge", "OFFLINE UI PREVIEW · Sample data only. Does not touch live processes, System Extensions, or Surge."), size: 11.5, weight: .medium)
            demo.textColor = GuardTheme.amber
            fill(demo, in: banner, padding: 10); add(banner)
        }

        heroCard = GuardCard()
        emblemBox = NSView(); emblemBox.wantsLayer = true; emblemBox.layer?.cornerRadius = 12
        emblemBox.widthAnchor.constraint(equalToConstant: 48).isActive = true
        emblemBox.heightAnchor.constraint(equalToConstant: 48).isActive = true
        stateIcon = NSImageView()
        stateIcon.symbolConfiguration = .init(pointSize: 23, weight: .semibold)
        stateIcon.translatesAutoresizingMaskIntoConstraints = false
        emblemBox.addSubview(stateIcon)
        NSLayoutConstraint.activate([
            stateIcon.centerXAnchor.constraint(equalTo: emblemBox.centerXAnchor),
            stateIcon.centerYAnchor.constraint(equalTo: emblemBox.centerYAnchor)
        ])

        stateLabel = text("", size: 22); stateLabel.font = GuardTheme.editorial(22)
        detailLabel = text("", size: 12.5, secondary: true)
        let titleLine = stack([stateLabel, heroBadge], axis: .horizontal, spacing: 10)
        let stateBlock = stack([titleLine, detailLabel], spacing: 5)

        launchButton = button(ProtectedDesktopLaunch.title, #selector(startProtectedClaude), symbol: "play.fill")
        launchButton.toolTip = ProtectedDesktopLaunch.help
        hotReloadButton = button(L10n.text("审阅并热更新…", "Review & Hot Reload…"), #selector(reviewHotReload), symbol: "arrow.triangle.2.circlepath")
        hotReloadButton.isHidden = true
        primaryButton = button("", #selector(enable))
        let heroActions = stack([hotReloadButton, launchButton, primaryButton], axis: .horizontal, spacing: 8)
        let topRow = stack([emblemBox, stateBlock, NSView(), heroActions], axis: .horizontal, spacing: 14)

        routeStrip = GuardRouteStripView()
        updateBannerCard = GuardCard(); updateBannerCard.useRecessedFill = true; updateBannerCard.cornerRadiusValue = 9
        updateBannerLabel = text("", size: 11.5, weight: .medium)
        updateBannerLabel.setContentHuggingPriority(.defaultLow, for: .horizontal)
        updateBannerActionButton = button("", #selector(toggleDesktopUpdateWindow))
        updateBannerActionButton.setContentCompressionResistancePriority(.required, for: .horizontal)
        let updateRow = stack([updateBannerLabel, updateBannerActionButton], axis: .horizontal, spacing: 12)
        fill(updateRow, in: updateBannerCard, padding: 10)
        updateBannerCard.isHidden = true
        launchFeedback = text("", size: 11, secondary: true)
        launchFeedback.isHidden = true
        let heroBody = stack([topRow, routeStrip, updateBannerCard, launchFeedback], spacing: 12)
        topRow.widthAnchor.constraint(equalTo: heroBody.widthAnchor).isActive = true
        routeStrip.widthAnchor.constraint(equalTo: heroBody.widthAnchor).isActive = true
        updateBannerCard.widthAnchor.constraint(equalTo: heroBody.widthAnchor).isActive = true
        launchFeedback.widthAnchor.constraint(equalTo: heroBody.widthAnchor).isActive = true
        fill(heroBody, in: heroCard, padding: 18); add(heroCard)

        metrics = [
            GuardMetric(title: L10n.text("允许连接", "Allowed"), subtitle: L10n.text("通过专用入口与租约核验", "Verified Surge ingress & lease"), symbol: "arrow.up.right", color: GuardTheme.sage),
            GuardMetric(title: L10n.text("拒绝 / 撤销", "Denied / Revoked"), subtitle: L10n.text("含错误端口拦截与租约吊销", "Blocked direct/UDP & revoked flows"), symbol: "hand.raised.fill", color: GuardTheme.clay),
            GuardMetric(title: L10n.text("归属未知", "Unknown Owner"), subtitle: L10n.text("覆盖边界计数，非泄漏统计", "Coverage boundary counter"), symbol: "questionmark", color: GuardTheme.cobalt)
        ]
        metrics[0].actionButton.target = self; metrics[0].actionButton.action = #selector(showAllowed)
        metrics[1].actionButton.target = self; metrics[1].actionButton.action = #selector(showDenied)
        metrics[2].actionButton.target = self; metrics[2].actionButton.action = #selector(explainUnknown)
        let counts = stack(metrics, axis: .horizontal, spacing: 12); counts.distribution = .fillEqually; add(counts)

        let panelCard = GuardCard()
        panelCard.setContentHuggingPriority(.defaultLow, for: .vertical)
        tabSelector = NSSegmentedControl(labels: [
            L10n.text("连接记录", "Connections"),
            L10n.text("客户端进程", "Clients"),
            L10n.text("工作原理与 IPv6", "Architecture & IPv6"),
            L10n.text("设置与诊断", "Settings & Diagnostics")
        ], trackingMode: .selectOne, target: self, action: #selector(changePanel(_:)))
        tabSelector.selectedSegment = selectedPanel; tabSelector.segmentStyle = .rounded

        let content = NSView()
        content.heightAnchor.constraint(greaterThanOrEqualToConstant: 310).isActive = true
        let arch = GuardNetworkArchitectureView(); architectureView = arch
        let settings = GuardSettingsDiagnosticsView(
            target: self, onConfigure: #selector(openEndpointSettings), onRecheck: #selector(recheck),
            onEnable: #selector(enable), onDisable: #selector(disable),
            onHotReload: #selector(reviewHotReload), onToggleDesktopUpdate: #selector(toggleDesktopUpdateWindow),
            onLoginToggle: #selector(changeLoginItem(_:)), onOpenLoginSettings: #selector(openLoginSettings),
            onCheckUpdates: #selector(checkForUpdates), onToggleAutoUpdates: #selector(toggleAutomaticUpdateChecks(_:)),
            isPreview: model.isPreview
        )
        settingsView = settings
        panels = [connectionsPanel(), processPanel(), arch, settings]
        for (i, panel) in panels.enumerated() { fill(panel, in: content, padding: 0); panel.isHidden = i != selectedPanel }
        let panelBody = stack([tabSelector, content], spacing: 14)
        content.widthAnchor.constraint(equalTo: panelBody.widthAnchor).isActive = true
        fill(panelBody, in: panelCard, padding: 18); add(panelCard)

        let footer = text(L10n.text("仅保护已识别客户端及可追溯子进程 · Surge 负责转发 · 关闭窗口后 Guard 继续在菜单栏与 Dock 显示保护状态", "Recognized clients & traceable children only · Surge forwards traffic · Closing keeps Guard active in Menu Bar & Dock"), size: 11, secondary: true)
        add(footer)

        if !renderOnly { buildMenus(); buildPopover() }
        updateLoginItem()
        model.onChange = { [weak self] in self?.render() }
        render()
    }

    func connectionsPanel() -> NSView {
        eventFilter = NSSegmentedControl(labels: [L10n.text("全部", "All"), L10n.text("允许", "Allowed"), L10n.text("拒绝", "Denied")],
                                         trackingMode: .selectOne, target: self, action: #selector(filterEvents(_:)))
        eventFilter.selectedSegment = selectedEventFilter
        eventNoteLabel = text("", size: 11, secondary: true)
        eventEmptyLabel = text("", size: 13, secondary: true)

        eventTable = NSTableView()
        eventTable.rowHeight = 46; eventTable.backgroundColor = .clear; eventTable.usesAlternatingRowBackgroundColors = false
        eventTable.dataSource = self; eventTable.delegate = self
        eventTable.columnAutoresizingStyle = .lastColumnOnlyAutoresizingStyle
        eventTable.intercellSpacing = NSSize(width: 10, height: 2)
        eventTable.target = self; eventTable.doubleAction = #selector(eventDetails)
        let columns: [(String, String, CGFloat)] = [
            ("time", L10n.text("时间", "Time"), 70), ("decision", L10n.text("判定", "Verdict"), 84),
            ("client", L10n.text("客户端进程", "Client"), 155), ("destination", L10n.text("目标入口", "Destination"), 175),
            ("transport", L10n.text("协议", "Proto"), 54), ("reason", L10n.text("原因与触发依据", "Reason & Trigger"), 230)
        ]
        for (id, title, width) in columns {
            let c = NSTableColumn(identifier: NSUserInterfaceItemIdentifier(id))
            c.title = title; c.width = width; c.minWidth = 48
            c.sortDescriptorPrototype = NSSortDescriptor(key: id, ascending: id != "time")
            eventTable.addTableColumn(c)
        }
        eventTable.sortDescriptors = [NSSortDescriptor(key: sortKey, ascending: sortAscending)]
        let scroller = NSScrollView()
        scroller.documentView = eventTable; scroller.hasVerticalScroller = true; scroller.hasHorizontalScroller = true
        scroller.autohidesScrollers = true; scroller.drawsBackground = false

        let tableBox = GuardCard(); tableBox.useRecessedFill = true; tableBox.cornerRadiusValue = 9
        fill(scroller, in: tableBox, padding: 4)
        eventEmptyLabel.translatesAutoresizingMaskIntoConstraints = false; tableBox.addSubview(eventEmptyLabel)
        NSLayoutConstraint.activate([
            eventEmptyLabel.centerXAnchor.constraint(equalTo: tableBox.centerXAnchor),
            eventEmptyLabel.centerYAnchor.constraint(equalTo: tableBox.centerYAnchor),
            eventEmptyLabel.widthAnchor.constraint(lessThanOrEqualTo: tableBox.widthAnchor, constant: -24)
        ])

        searchField = NSSearchField()
        searchField.placeholderString = L10n.text("搜索进程、PID 或目标", "Search process, PID or endpoint")
        searchField.stringValue = query; searchField.delegate = self; searchField.target = self
        searchField.action = #selector(searchChanged); searchField.sendsSearchStringImmediately = true
        searchField.widthAnchor.constraint(equalToConstant: 235).isActive = true

        detailButton = button(L10n.text("详情", "Details"), #selector(eventDetails), symbol: "info.circle")
        copyButton = button(L10n.text("复制", "Copy"), #selector(copyEvent), symbol: "doc.on.doc")
        let toolbar = stack([eventFilter, NSView(), searchField, detailButton, copyButton], axis: .horizontal, spacing: 8)
        let v = stack([toolbar, tableBox, eventNoteLabel], spacing: 10)
        toolbar.widthAnchor.constraint(equalTo: v.widthAnchor).isActive = true
        tableBox.widthAnchor.constraint(equalTo: v.widthAnchor).isActive = true
        tableBox.heightAnchor.constraint(greaterThanOrEqualToConstant: 195).isActive = true
        eventNoteLabel.widthAnchor.constraint(equalTo: v.widthAnchor).isActive = true
        return v
    }

    func processPanel() -> NSView {
        processCountLabel = text("", size: 13, weight: .semibold)
        emptyProcessesLabel = text(GuardString.noProcesses.text, size: 13, secondary: true)
        processTable = NSTableView()
        processTable.headerView = nil; processTable.rowHeight = 36; processTable.backgroundColor = .clear
        processTable.intercellSpacing = NSSize(width: 0, height: 3); processTable.focusRingType = .none
        processTable.dataSource = self; processTable.delegate = self
        processTable.columnAutoresizingStyle = .firstColumnOnlyAutoresizingStyle
        let col = NSTableColumn(identifier: NSUserInterfaceItemIdentifier("process"))
        col.width = 600; col.minWidth = 200
        processTable.addTableColumn(col)

        let scroller = NSScrollView()
        scroller.documentView = processTable; scroller.hasVerticalScroller = true
        scroller.autohidesScrollers = true; scroller.drawsBackground = false
        let tableBox = GuardCard(); tableBox.useRecessedFill = true; tableBox.cornerRadiusValue = 9
        fill(scroller, in: tableBox, padding: 6)
        emptyProcessesLabel.translatesAutoresizingMaskIntoConstraints = false; tableBox.addSubview(emptyProcessesLabel)
        NSLayoutConstraint.activate([
            emptyProcessesLabel.centerXAnchor.constraint(equalTo: tableBox.centerXAnchor),
            emptyProcessesLabel.centerYAnchor.constraint(equalTo: tableBox.centerYAnchor)
        ])

        let heading = stack([processCountLabel, NSView(),
                             button(GuardString.refresh.text, #selector(refresh), symbol: "arrow.clockwise"),
                             button(L10n.text("退出所列客户端…", "Quit listed clients…"), #selector(quitClients), symbol: "xmark.circle")],
                            axis: .horizontal, spacing: 10)
        let v = stack([heading, tableBox], spacing: 10)
        heading.widthAnchor.constraint(equalTo: v.widthAnchor).isActive = true
        tableBox.widthAnchor.constraint(equalTo: v.widthAnchor).isActive = true
        tableBox.heightAnchor.constraint(greaterThanOrEqualToConstant: 215).isActive = true
        return v
    }

    func buildMenus() {
        let menu = NSMenu(); let appItem = NSMenuItem(); menu.addItem(appItem); let items = NSMenu(); appItem.submenu = items
        let open = items.addItem(withTitle: GuardString.open.text, action: #selector(show), keyEquivalent: "1"); open.target = self
        let checkUpdates = items.addItem(withTitle: L10n.text("检查更新…", "Check for Updates…"), action: #selector(checkForUpdates), keyEquivalent: ""); checkUpdates.target = self
        checkUpdatesMenuItem = checkUpdates
        checkUpdates.isEnabled = updater.snapshot.canCheckForUpdates
        items.addItem(.separator())
        items.addItem(withTitle: GuardString.quitMenu.text, action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
        let editItem = NSMenuItem(); menu.addItem(editItem); let edit = NSMenu(title: GuardString.edit.text); editItem.submenu = edit
        for (name, action, key) in [(GuardString.copy.text, "copy:", "c"), (GuardString.paste.text, "paste:", "v"), (GuardString.selectAll.text, "selectAll:", "a")] {
            edit.addItem(withTitle: name, action: Selector(action), keyEquivalent: key)
        }
        let wItem = NSMenuItem(); menu.addItem(wItem); let wm = NSMenu(title: GuardString.window.text); wItem.submenu = wm
        wm.addItem(withTitle: GuardString.closeWindow.text, action: #selector(NSWindow.performClose(_:)), keyEquivalent: "w")
        NSApp.mainMenu = menu; NSApp.windowsMenu = wm
        if statusItem == nil { statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength) }
        statusItem?.button?.target = self; statusItem?.button?.action = #selector(togglePopover)
    }

    func buildPopover() {
        let panel = GuardMenuPanel(open: { [weak self] in self?.show() },
                                   recheck: { [weak self] in self?.recheck() },
                                   quit: { [weak self] in self?.quitClients() },
                                   launch: { [weak self] in self?.startProtectedClaude() })
        menuPanel = panel
        let controller = NSViewController(); controller.view = panel
        controller.preferredContentSize = GuardMenuPanel.panelSize
        popover.contentViewController = controller; popover.behavior = .transient
        popover.contentSize = GuardMenuPanel.panelSize
    }
}
