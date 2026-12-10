import AppKit
import Foundation
#if !CCW_PREVIEW
import ServiceManagement
#endif

extension AppDelegate {
    func numberOfRows(in tableView: NSTableView) -> Int {
        tableView === eventTable ? visibleEvents.count : model.rows.count
    }

    func tableView(_ tableView: NSTableView, viewFor tableColumn: NSTableColumn?, row: Int) -> NSView? {
        if tableView === eventTable {
            return makeEventCell(column: tableColumn?.identifier.rawValue ?? "", row: row)
        }
        guard model.rows.indices.contains(row) else { return nil }
        let item = model.rows[row]
        return GuardProcessRowView(name: item.name, pid: item.pid)
    }

    private func makeEventCell(column: String, row: Int) -> NSView? {
        guard visibleEvents.indices.contains(row) else { return nil }
        let event = visibleEvents[row]
        if column == "decision" {
            return GuardDecisionCellView(allowed: event.decision == "allow")
        }
        let label: String
        var mono = false
        switch column {
        case "time":
            let f = DateFormatter(); f.dateFormat = "HH:mm:ss"
            label = f.string(from: Date(timeIntervalSince1970: event.timestamp))
            mono = true
        case "client":
            label = GuardEventFormatter.clientDisplayName(event.client) + "\nPID " + String(event.pid)
        case "destination":
            label = event.destination
            mono = true
        case "transport":
            label = event.transport
            mono = true
        default:
            label = GuardEventFormatter.reasonTitle(event.reason)
                + (event.cause.map { "\n" + GuardEventFormatter.causeTitle($0) } ?? "")
        }
        let field = NSTextField(wrappingLabelWithString: label)
        field.font = mono ? GuardTheme.mono(11.5) : .systemFont(ofSize: 12)
        field.textColor = column == "transport" ? GuardTheme.muted : GuardTheme.ink
        field.maximumNumberOfLines = 2
        field.lineBreakMode = .byTruncatingTail
        field.toolTip = column == "client" ? "\(event.client) · PID \(event.pid)" : label
        field.translatesAutoresizingMaskIntoConstraints = false
        let cell = NSView()
        cell.addSubview(field)
        NSLayoutConstraint.activate([
            field.leadingAnchor.constraint(equalTo: cell.leadingAnchor, constant: 2),
            field.trailingAnchor.constraint(equalTo: cell.trailingAnchor, constant: -4),
            field.centerYAnchor.constraint(equalTo: cell.centerYAnchor)
        ])
        return cell
    }

    func updateLoginItem() {
        loginItem.refresh()
        guard let settings = settingsView else { return }
        settings.loginToggle.state = loginItem.state == .enabled ? .on : loginItem.state == .approval ? .mixed : .off
        settings.loginToggle.isEnabled = loginItem.canChange
        settings.loginStatusLabel.stringValue = loginItem.summary
    }

    @objc func changeLoginItem(_ sender: NSButton) {
        guard !model.isPreview else { return }
        let enabling = loginItem.state != .enabled && loginItem.state != .approval
        loginItem.setEnabled(enabling)
        updateLoginItem()
    }

    @objc func openLoginSettings() {
        #if !CCW_PREVIEW
        guard !model.isPreview else { return }
        SMAppService.openSystemSettingsLoginItems()
        #endif
    }

    func applicationDidBecomeActive(_ notification: Notification) { updateLoginItem() }

    @objc func filterEvents(_ sender: NSSegmentedControl) {
        selectedEventFilter = sender.selectedSegment
        render()
    }

    private func selectEvents(_ filter: Int) {
        selectedEventFilter = filter; selectedPanel = 0
        tabSelector.selectedSegment = 0; eventFilter.selectedSegment = filter
        for (i, panel) in panels.enumerated() { panel.isHidden = i != 0 }
        render()
    }

    @objc func showAllowed() { selectEvents(selectedEventFilter == 1 && selectedPanel == 0 ? 0 : 1) }
    @objc func showDenied() { selectEvents(selectedEventFilter == 2 && selectedPanel == 0 ? 0 : 2) }

    @objc func toggleTheme() {
        let dark = NSApp.effectiveAppearance.bestMatch(from: [.aqua, .darkAqua]) != .darkAqua
        NSApp.appearance = NSAppearance(named: dark ? .darkAqua : .aqua)
        if !model.isPreview { UserDefaults.standard.set(dark ? "dark" : "light", forKey: "GuardAppearance") }
    }

    @objc func explainUnknown() {
        let anchor: NSView = metrics.indices.contains(2) ? metrics[2] : heroCard
        infoPopover.showNote(
            title: L10n.text("关于“归属未知”计数", "About Unknown Owner count"),
            body: L10n.text(
                "归属未知既不是泄漏次数，也不是拦截次数。\n\n系统过滤器无法可靠确认部分连接是否属于受保护客户端，因此只累计次数作为覆盖边界提示，不将它们算作已保护，也不记录其他应用的连接明细。扩展重启后计数归零。",
                "Unknown ownership is neither a leak count nor a blocked count.\n\nSome sockets cannot be reliably attributed to protected clients. Guard counts them as a disclosed coverage gap without retaining unrelated applications' connection details. Resets on filter restart."
            ),
            relativeTo: anchor
        )
    }

    @objc func searchChanged() { query = searchField.stringValue; render() }

    func controlTextDidChange(_ notification: Notification) {
        guard notification.object as? NSSearchField === searchField else { return }
        query = searchField.stringValue; render()
    }

    func tableView(_ tableView: NSTableView, sortDescriptorsDidChange oldDescriptors: [NSSortDescriptor]) {
        guard tableView === eventTable, let descriptor = tableView.sortDescriptors.first else { return }
        sortKey = descriptor.key ?? "time"; sortAscending = descriptor.ascending; render()
    }

    func tableViewSelectionDidChange(_ notification: Notification) {
        guard notification.object as? NSTableView === eventTable else { return }
        let hasSelection = visibleEvents.indices.contains(eventTable.selectedRow)
        detailButton.isEnabled = hasSelection; copyButton.isEnabled = hasSelection
    }

    @objc func eventDetails() {
        guard visibleEvents.indices.contains(eventTable.selectedRow) else { return }
        let rowRect = eventTable.rect(ofRow: eventTable.selectedRow)
        let rowView = eventTable.view(atColumn: 1, row: eventTable.selectedRow, makeIfNecessary: false) ?? detailButton
        _ = rowRect
        infoPopover.showEvent(visibleEvents[eventTable.selectedRow], relativeTo: rowView)
    }

    @objc func copyEvent() {
        guard visibleEvents.indices.contains(eventTable.selectedRow) else { return }
        let payload = GuardEventFormatter.formattedDetail(visibleEvents[eventTable.selectedRow])
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(payload, forType: .string)
        copyButton.title = L10n.text("已复制", "Copied")
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) { [weak self] in
            self?.copyButton.title = L10n.text("复制", "Copy")
        }
    }

    func windowWillResize(_ sender: NSWindow, to frameSize: NSSize) -> NSSize {
        contentWidth?.constant = frameSize.width
        contentHeight?.constant = frameSize.height - (sender.frame.height - sender.contentLayoutRect.height)
        return frameSize
    }

    func windowDidResize(_ notification: Notification) {
        contentWidth?.constant = window.contentLayoutRect.width
        contentHeight?.constant = window.contentLayoutRect.height
    }

    @objc func changePanel(_ sender: NSSegmentedControl) {
        selectedPanel = sender.selectedSegment
        if selectedPanel == 3 { updateLoginItem() }
        for (i, panel) in panels.enumerated() { panel.isHidden = i != selectedPanel }
        render()
    }

    @objc func changeLanguage(_ sender: NSPopUpButton) {
        L10n.language = sender.indexOfSelectedItem == 0 ? .chinese : .english
        model.languageDidChange()
        buildInterface()
    }

    private func confirm(_ title: String, _ text: String) -> Bool {
        let a = NSAlert()
        a.messageText = title; a.informativeText = text
        a.addButton(withTitle: GuardString.cancel.text)
        a.addButton(withTitle: GuardString.proceed.text)
        return a.runModal() == .alertSecondButtonReturn
    }

    private func message(_ text: String) {
        let a = NSAlert(); a.messageText = text
        a.addButton(withTitle: L10n.text("好", "OK")); a.runModal()
    }

    @objc func togglePopover() {
        guard let button = statusItem?.button else { return }
        if popover.isShown { popover.close() }
        else { NSApp.activate(ignoringOtherApps: true); render(); popover.show(relativeTo: button.bounds, of: button, preferredEdge: .minY) }
    }

    @objc func show() {
        popover.close(); window.makeKeyAndOrderFront(nil); NSApp.activate(ignoringOtherApps: true)
    }

    @objc func startProtectedClaude() {
        popover.close()
        if model.isPreview {
            infoPopover.showNote(
                title: ProtectedDesktopLaunch.title,
                body: L10n.text("离线预览：正式版会先核验官方签名与 Surge 专用监听，再注入代理参数启动 Claude。预览模式不会启动任何客户端。",
                                "Offline preview: the live app verifies the official signature and Surge listener before launching Claude with dedicated proxy flags. Preview never opens real clients."),
                relativeTo: heroCard
            )
            return
        }
        #if !CCW_PREVIEW
        func runningDesktop() -> Bool { !NSRunningApplication.runningApplications(withBundleIdentifier: ProtectedDesktopLaunch.bundleID).isEmpty }
        guard !runningDesktop() else {
            message(L10n.text("Claude 已在运行，本按钮不会修改已有进程的代理或重启任务。如需受保护重开，请先保存任务并用 Command-Q 正常退出 Claude，再点击此按钮。",
                              "Claude is already running. This button cannot change its proxy or restart tasks. Save your work, quit Claude with Command-Q, then use this button."))
            return
        }
        let config = model.config
        guard ProtectedDesktopLaunch.ready(model.presentation), config.localAuditConfigured, let endpoint = config.proxy else {
            message(L10n.text("保护尚未就绪，未启动 Claude。请检查 Guard 状态并等待路径核验完成。",
                              "Protection is not ready. Claude was not started. Check Guard status and wait for verification."))
            return
        }
        setLaunchFeedback(L10n.text("正在核对签名与代理入口…", "Checking signature and proxy…"), busy: true)
        DispatchQueue.global(qos: .utility).async { [weak self] in
            let result = CommandRunner.run("/usr/bin/codesign", ["--verify", "--strict", "-R=anchor apple generic and identifier \"com.anthropic.claudefordesktop\" and certificate leaf[subject.OU] = \"Q6L2SF6YDW\"", ProtectedDesktopLaunch.appURL.path], timeout: 10)
            let verified = result.status == 0 && LocalSurgeAuditor.listener(endpoint) != nil
            DispatchQueue.main.async {
                guard let self else { return }
                guard verified, self.model.config == config, ProtectedDesktopLaunch.ready(self.model.presentation), !runningDesktop() else {
                    self.setLaunchFeedback(L10n.text("未启动：保护、签名或进程状态发生变化，请检查后重试。", "Not started: protection, signature or process state changed. Check and retry."), busy: false)
                    self.show(); return
                }
                let options = NSWorkspace.OpenConfiguration()
                options.arguments = ProtectedDesktopLaunch.arguments(endpoint)
                options.environment = ProtectedDesktopLaunch.environment(endpoint)
                options.activates = true
                NSWorkspace.shared.openApplication(at: ProtectedDesktopLaunch.appURL, configuration: options) { [weak self] application, error in
                    DispatchQueue.main.async {
                        guard let self else { return }
                        let note = error == nil && application != nil
                            ? L10n.text("已请求受保护启动；联网继续由 Guard 核验。", "Protected launch requested; Guard continues checking connections.")
                            : L10n.text("Claude 启动失败；保护保持开启，请检查是否已安装官方 App。", "Claude could not start. Protection remains on; check the official app is installed.")
                        self.setLaunchFeedback(note, busy: false)
                        self.model.refresh()
                        if error != nil { self.show() }
                    }
                }
            }
        }
        #endif
    }

    private func setLaunchFeedback(_ value: String, busy: Bool) {
        setLaunchingState(busy: busy, feedback: value)
        render()
    }

    @objc func refresh() { model.refresh() }
    @objc func recheck() { model.recheck() }

    @objc func quitClients() {
        guard !model.rows.isEmpty else { return }
        let selected = model.rows
        let terminate = model.prepareTermination()
        popover.close(); NSApp.activate(ignoringOtherApps: true)
        let names = selected.prefix(8).map { "\($0.name) (PID \($0.pid))" }.joined(separator: "\n")
        let extra = selected.count > 8 ? L10n.text("\n另有 \(selected.count - 8) 个进程", "\nAnd \(selected.count - 8) more processes") : ""
        if confirm(GuardString.quitTitle.text, GuardString.quitHelp.text + "\n\n" + names + extra) { terminate() }
    }

    @objc func enable() { if confirm(GuardString.enableTitle.text, GuardString.enableHelp.text) { model.enable() } }

    @objc func lock() {
        if confirm(L10n.text("阻断 Claude 连接？", "Block Claude connections?"),
                   L10n.text("这会撤销连接许可，并中断已识别客户端的现有连接。Surge 继续运行。稍后可用“恢复连接检查”重新验证后放行。",
                             "This withdraws permission and interrupts existing recognized connections. Surge stays running. Resume checks later to verify the route and allow connections again.")) {
            model.lock()
        }
    }

    @objc func disable() {
        if confirm(GuardString.disableTitle.text, GuardString.disableHelp.text) {
            model.disable { [weak self] ok in if !ok { self?.message(GuardString.disableFailed.text) } }
        }
    }

    @objc func reviewHotReload() {
        model.prepareHotReload { [weak self] result in
            guard let self else { return }
            switch result {
            case .failure(let error):
                self.message(error.value)
            case .success(let proposal):
                guard HotReloadReviewSheet(proposal: proposal).run() else {
                    self.model.cancelHotReloadReview(); return
                }
                self.model.commitHotReload(proposal) { [weak self] commitResult in
                    guard let self else { return }
                    switch commitResult {
                    case .success:
                        self.setLaunchFeedback(L10n.text("配置绑定已热更新；正在重新验证 Surge 路径。", "Binding hot-reloaded; re-verifying Surge route."), busy: false)
                    case .failure(let error):
                        self.message(error.value)
                    }
                }
            }
        }
    }

    @objc func toggleDesktopUpdateWindow() {
        if model.presentation.desktopUpdateActive {
            model.stopDesktopUpdateWindow()
            setLaunchFeedback(L10n.text("已关闭 Claude Desktop 自更新窗口。", "Claude Desktop self-update window closed."), busy: false)
            return
        }
        guard model.presentation.canStartDesktopUpdate else {
            message(L10n.text("仅在保护已就绪时才能开启 Claude Desktop 自更新窗口。", "Claude Desktop self-update window can only open while protection is verified."))
            return
        }
        let ok = confirm(
            L10n.text("开启 15 分钟 Claude Desktop 自更新窗口？", "Open 15-minute Claude Desktop self-update window?"),
            L10n.text("仅在主路径保护持续有效期间，允许官方 Claude Desktop（不含 Claude Code CLI）通过已验证 Surge 系统代理或官方下载域（downloads.claude.ai / releases.claude.com:443）拉取更新。窗口到期、手动关闭、系统休眠或 Surge 漂移时会立即撤销。",
                      "While main protection remains verified, allows only official Claude Desktop (never Claude Code CLI) to fetch updates via the verified Surge system proxy or official download hosts (downloads.claude.ai / releases.claude.com:443). Revokes immediately on expiry, close, sleep, or drift.")
        )
        guard ok else { return }
        if model.startDesktopUpdateWindow() {
            setLaunchFeedback(L10n.text("已开启 15 分钟 Claude Desktop 自更新窗口。", "Opened 15-minute Claude Desktop self-update window."), busy: false)
        }
    }

    @objc func relaunchProtectedClaudeAfterUpdate() {
        model.clearDesktopVersionUpdated()
        #if !CCW_PREVIEW
        let running = NSRunningApplication.runningApplications(withBundleIdentifier: ProtectedDesktopLaunch.bundleID)
        if !running.isEmpty {
            let ok = confirm(
                L10n.text("以受保护模式重启 Claude Desktop？", "Relaunch Claude Desktop in protected mode?"),
                L10n.text("将正常退出当前由更新器启动的 Claude Desktop，并在核验签名后通过专用 Surge 代理重新打开。",
                          "Gracefully quits the current Claude Desktop instance and reopens it through the dedicated Surge proxy after signature verification.")
            )
            guard ok else { return }
            for app in running { _ = app.terminate() }
            DispatchQueue.main.asyncAfter(deadline: .now() + 1.2) { [weak self] in self?.startProtectedClaude() }
            return
        }
        #endif
        startProtectedClaude()
    }

    @objc func manual() {
        let preferred = L10n.language == .english ? "UserGuide" : "UserGuide.zh-CN"
        let fallback = L10n.language == .english ? "UserGuide.en" : "UserGuide"
        if let url = Bundle.main.url(forResource: preferred, withExtension: "html")
            ?? Bundle.main.url(forResource: fallback, withExtension: "html") {
            NSWorkspace.shared.open(url)
        }
    }

    @objc func openEndpointSettings() {
        guard model.presentation.canEdit else {
            if let anchor = settingsView?.configureButton {
                infoPopover.showNote(
                    title: L10n.text("当前专用入口（只读）", "Current dedicated endpoint (read-only)"),
                    body: "\(model.config.proxy?.label ?? "—")  ·  \(model.config.surgePolicy)\n\n"
                        + L10n.text("保护开启或状态未确认期间不能编辑入口配置。如需修改，请先明确停用保护。",
                                    "Endpoint settings are locked while protection is enabled or unconfirmed. Disable protection first to edit."),
                    relativeTo: anchor
                )
            }
            return
        }
        guard let value = EndpointSettingsEditor(config: model.config).run() else { return }
        model.configure(value) { [weak self] error in self?.message(error ?? GuardString.saved.text) }
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool { show(); return false }
    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { false }

    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        if let directReply = GuardUpdatePolicy.terminationReply(isPreview: model.isPreview, installingSparkleUpdate: installingSparkleUpdate) { return directReply }
        let a = NSAlert(); a.messageText = GuardString.quitApp.text; a.informativeText = GuardString.quitAppHelp.text
        a.addButton(withTitle: GuardString.cancel.text)
        a.addButton(withTitle: GuardString.quitKeep.text)
        a.addButton(withTitle: GuardString.quitDisable.text)
        let choice = a.runModal()
        if choice == .alertFirstButtonReturn { return .terminateCancel }
        if choice == .alertSecondButtonReturn { model.stop(); return .terminateNow }
        model.disable { ok in sender.reply(toApplicationShouldTerminate: ok) }
        return .terminateLater
    }

    func applicationWillTerminate(_ notification: Notification) { model.stop() }
}
