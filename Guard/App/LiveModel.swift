#if !CCW_PREVIEW
import AppKit
import Foundation
import SystemConfiguration
import UserNotifications
import Darwin

final class SafetyNotifier: NSObject, UNUserNotificationCenterDelegate {
    private let center = UNUserNotificationCenter.current()
    private var statusMessage = GuardString.notifyUnknown.message
    var status: String { statusMessage.value }
    private var authorized = false
    var onChange: (() -> Void)?

    override init() { super.init(); center.delegate = self }

    func requestPermission() {
        center.requestAuthorization(options: [.alert, .sound]) { [weak self] allowed, error in
            GuardControlQueue.queue.async {
                guard let self else { return }
                self.authorized = allowed && error == nil
                self.statusMessage = self.authorized ? GuardString.notifyAllowed.message : GuardString.notifyDenied.message
                self.onChange?()
            }
        }
    }

    func warn(enforcementConfirmed: Bool, reason: String) {
        guard authorized else { return }
        let content = UNMutableNotificationContent()
        content.title = enforcementConfirmed ? L10n.text("Claude 连接已暂停", "Claude connections paused") : L10n.text("无法确认 Claude 保护状态", "Claude protection is unconfirmed")
        content.body = enforcementConfirmed
            ? L10n.text("Guard 已阻断已识别的 Claude 连接，正在自动检查。原因：", "Guard has blocked recognized Claude connections and is rechecking. Reason: ") + reason
            : L10n.text("尚未确认系统过滤器已执行阻断，请暂停使用 Claude。原因：", "Blocking by the system filter is not confirmed. Pause Claude use. Reason: ") + reason
        content.sound = .default
        center.add(UNNotificationRequest(identifier: "surge-guard-unsafe", content: content, trigger: nil)) { [weak self] error in
            guard error != nil else { return }
            GuardControlQueue.queue.async { self?.statusMessage = GuardString.notifyFailed.message }
        }
    }

    func userNotificationCenter(_ center: UNUserNotificationCenter, willPresent notification: UNNotification, withCompletionHandler completionHandler: @escaping (UNNotificationPresentationOptions) -> Void) {
        completionHandler([.banner, .sound])
    }

    func userNotificationCenter(_ center: UNUserNotificationCenter, didReceive response: UNNotificationResponse, withCompletionHandler completionHandler: @escaping () -> Void) {
        DispatchQueue.main.async { NSApp.activate(ignoringOtherApps: true); NSApp.windows.first?.makeKeyAndOrderFront(nil) }
        completionHandler()
    }
}

final class LiveModel: WatcherModel {
    var onChange: (() -> Void)?
    private var runtimeRows: [ClientRow] = []
    var rows: [ClientRow] { GuardControlQueue.sync { runtimeRows } }
    private var ipv6Messages = [GuardString.ipv6Reading.message]
    var ipv6: String { GuardControlQueue.sync { ipv6Messages.map(\.value).joined(separator: "\n") } }
    private var stateMessage = GuardString.readingState.message
    var state: String { GuardControlQueue.sync { stateMessage.value } }
    private var runtimeDetail = ""
    var detail: String { GuardControlQueue.sync { runtimeDetail } }
    let isPreview = false
    private var runtimePresentation = GuardUISnapshot()
    var presentation: GuardUISnapshot { GuardControlQueue.sync { runtimePresentation } }
    private let uiUpdates = LatestUIUpdate()
    private func notifyUI() { uiUpdates.submit { [weak self] in self?.onChange?() } }
    private let controller = FilterController()
    private let notifier = SafetyNotifier()
    private var alertGate = SafetyAlertGate()
    private var history = ProtectionInterruptionHistory()
    private var monitoringBegan: TimeInterval?
    private var everVerified = false
    private let queue = DispatchQueue(label: "Watcher.inventory", qos: .utility)
    private let probeQueue = DispatchQueue(label: "Watcher.egressProbe", qos: .utility)
    private let probe = GuardProbe()
    private var leaseTimer: DispatchSourceTimer?
    private var timer: DispatchSourceTimer?
    private var records: [ProcessRecord] = []
    private var sampling = false
    private var probing = false
    private var generation = 0
    private var report: RegionReport?
    private var renewalActivity: NSObjectProtocol?
    private var monitoring = false {
        didSet {
            if monitoring && renewalActivity == nil {
                monitoringBegan = LeaseClock.now; everVerified = false
                renewalActivity = ProcessInfo.processInfo.beginActivity(options: .userInitiatedAllowingIdleSystemSleep,
                    reason: "Maintain short-lived Claude connection protection")
            } else if !monitoring, let activity = renewalActivity {
                ProcessInfo.processInfo.endActivity(activity); renewalActivity = nil; monitoringBegan = nil
            }
        }
    }
    var config: RouteRequirements { GuardControlQueue.sync { controller.requirements } }

    init() {
        notifier.onChange = { [weak self] in self?.renderState() }
        controller.onUpdate = { [weak self] in self?.renderState() }
        controller.onPolicyInvalidated = { [weak self] in self?.report = nil; self?.renderState() }
        controller.onPolicyUpdated = { [weak self] in guard let self, self.monitoring else { return }; self.controller.send(report: self.report) }
        GuardControlQueue.queue.async { [weak self] in
            guard let self else { return }
            self.controller.readConfigurationOnly()
            self.timer = GuardControlQueue.repeating(2) { [weak self] in self?.tick() }
            self.leaseTimer = GuardControlQueue.repeating(1) { [weak self] in
                guard let self, self.monitoring else { return }
                self.controller.send(report: self.report)
            }
            self.refresh()
        }
    }

    private func renderState() {
        let safe = GuardPresentation.isSafe(monitoring: monitoring, routeMatched: controller.routeGate == .matched,
            probeFresh: report?.canProvideFilterLease(at: Date(), uptime: LeaseClock.now) == true,
            active: controller.active, blocking: controller.blocking)
        history.update(monitoring: monitoring, safe: safe, reason: controller.protectionExplanation, clock: LeaseClock.now, now: Date())
        if safe { everVerified = true }
        if controller.configured == false { stateMessage = GuardString.disabled.message }
        else if !controller.active { stateMessage = GuardString.unknownEnforcement.message }
        else if controller.blocking { stateMessage = GuardString.blocked.message }
        else if safe { stateMessage = GuardString.allowed.message }
        else { stateMessage = GuardString.awaitingBlock.message }
        runtimeDetail = "\(controller.protectionExplanation)\n" + L10n.text("放行判定 \(controller.routeAllowed) · 拒绝判定 \(controller.routeDenied) · 未知归属 \(controller.unknownOwnerFlows)\n未知归属和系统过滤器故障不在已验证覆盖保证内。", "Allowed \(controller.routeAllowed) · Denied \(controller.routeDenied) · Unknown owner \(controller.unknownOwnerFlows)\nUnknown attribution and filter failures are outside verified coverage.") + "\n" + notifier.status
        let uiState = GuardUIState.resolved(configured: controller.configured, active: controller.active, blocking: controller.blocking, safe: safe, monitoring: monitoring, pending: controller.pending)
        runtimePresentation = GuardUISnapshot(state: uiState, allowed: controller.connectionAllowed,
            denied: controller.connectionDenied, unknown: controller.unknownOwnerFlows,
            reason: controller.protectionExplanation,
            notifications: notifier.status, events: controller.connectionEvents, journalAvailable: controller.journalAvailable, journalFresh: controller.active, configured: controller.configured, pending: controller.pending, monitoring: monitoring, lastStatusAt: controller.lastStatusAt)
        runtimePresentation.recentInterruptions = history.entries.count
        runtimePresentation.lastInterruptionAt = history.entries.last?.date
        runtimePresentation.lastInterruptionReason = history.entries.last?.reason ?? ""
        runtimePresentation.recentlyRecovered = history.recentlyRecovered(safe: safe, clock: LeaseClock.now)
        runtimePresentation.capacityDetail = controller.capacityDetail
        runtimePresentation.hotReloadAvailable = controller.hotReloadAvailable
        runtimePresentation.desktopUpdateActive = controller.desktopUpdateActive
        runtimePresentation.desktopUpdateRemainingSeconds = controller.desktopUpdateRemainingSeconds
        runtimePresentation.desktopVersionUpdated = controller.desktopVersionUpdated
        let initialCheck = !everVerified && monitoringBegan.map { LeaseClock.now - $0 < 8 } == true
        if !initialCheck && alertGate.update(monitoring: monitoring, safe: safe, urgent: !controller.active) {
            notifier.warn(enforcementConfirmed: controller.active && controller.blocking, reason: controller.protectionExplanation)
        }
        notifyUI()
    }

    func recheck() {
        if !GuardControlQueue.isCurrent { GuardControlQueue.queue.async { [weak self] in self?.recheck() }; return }
        guard !controller.pending else { return }
        controller.retryStatus()
        refresh()
        if monitoring { tick() }
    }

    func languageDidChange() { GuardControlQueue.queue.async { [weak self] in self?.renderState() } }

    private func tick() {
        refresh()
        if !monitoring, controller.configured == true, config.localAuditConfigured,
           UserDefaults.standard.bool(forKey: "SurgeGuardProbeConsentV1") {
            monitoring = true; notifier.requestPermission(); controller.connect()
        }
        guard monitoring else { return }
        controller.send(report: report)
        guard !probing, let endpoint = config.proxy else { return }
        probing = true; let epoch = generation; let probeContext = controller.policyChallenge
        probeQueue.async {
            let owner = LocalSurgeAuditor.listener(endpoint)
            let result = owner.flatMap { self.probe.collect(endpoint: endpoint, owner: $0, context: probeContext) }
            if owner == nil { self.probe.reset() }
            GuardControlQueue.queue.async {
                self.probing = false
                guard self.monitoring, self.generation == epoch else { return }
                self.report = result; self.controller.send(report: result); self.renderState()
            }
        }
    }

    func refresh() {
        if !GuardControlQueue.isCurrent { GuardControlQueue.queue.async { [weak self] in self?.refresh() }; return }
        guard !sampling else { return }; sampling = true
        queue.async {
            let all = ProcessInventory().collect()
            let selected = all.values.filter { row in
                row.isOfficialClient || VerifiedAncestry.containsOfficialParent(of: row.identity.pid, uid: row.identity.effectiveUID) { pid in
                    guard let node = all[pid], let fresh = captureProcessIdentity(pid: pid), fresh == node.identity else { return nil }
                    var info = proc_bsdinfo(); let size = Int32(MemoryLayout<proc_bsdinfo>.stride)
                    guard proc_pidinfo(pid, PROC_PIDTBSDINFO, 0, &info, size) == size else { return nil }
                    return AncestryNode(pid: pid, parent: Int32(info.pbi_ppid), uid: info.pbi_uid, startedBefore: fresh.startSeconds * 1_000_000 + fresh.startMicroseconds, startedAfter: info.pbi_start_tvsec * 1_000_000 + info.pbi_start_tvusec, officialSignature: node.isOfficialClient)
                }
            }.sorted { $0.identity.pid < $1.identity.pid }
            let ip = Self.ipv6Status()
            GuardControlQueue.queue.async {
                self.records = selected
                self.runtimeRows = selected.map { ClientRow(pid: $0.identity.pid, name: $0.owner.name) }
                self.ipv6Messages = ip; self.sampling = false; self.notifyUI()
            }
        }
    }

    static func ipv6Status() -> [LocalizedMessage] {
        guard let prefs = SCPreferencesCreate(nil, "Watcher Read Only" as CFString, nil),
              let set = SCNetworkSetCopyCurrent(prefs),
              let services = SCNetworkSetCopyServices(set) as? [SCNetworkService] else { return [GuardString.ipv6Unreadable.message] }
        var lines: [LocalizedMessage] = []
        for service in services {
            guard let iface = SCNetworkServiceGetInterface(service),
                  let kind = SCNetworkInterfaceGetInterfaceType(iface),
                  [kSCNetworkInterfaceTypeIEEE80211, kSCNetworkInterfaceTypeEthernet].contains(kind) else { continue }
            let serviceName = SCNetworkServiceGetName(service) as String?
            let name = serviceName.map { LocalizedMessage($0, $0) } ?? GuardString.physicalNetwork.message
            guard let proto = SCNetworkServiceCopyProtocol(service, kSCNetworkProtocolTypeIPv6) else {
                lines.append(LocalizedMessage(name.chinese + "：未配置IPv6", name.english + ": IPv6 not configured")); continue
            }
            let value = SCNetworkProtocolGetConfiguration(proto) as? [String: Any]
            let enabled = SCNetworkProtocolGetEnabled(proto) && SCNetworkServiceGetEnabled(service)
            let method = value?[kSCPropNetIPv6ConfigMethod as String] as? String ?? ""
            let mode: LocalizedMessage
            switch method {
            case "Automatic": mode = GuardString.automatic.message
            case "Manual": mode = GuardString.manualMode.message
            case "LinkLocal": mode = GuardString.linkLocal.message
            default: mode = GuardString.unknown.message
            }
            lines.append(LocalizedMessage(name.chinese + "：" + (enabled ? "已启用（" + mode.chinese + "）" : "已关闭"),
                                          name.english + ": " + (enabled ? "Enabled (" + mode.english + ")" : "Off")))
        }
        return lines.isEmpty ? [GuardString.noServices.message] : lines
    }

    func configure(_ input: RouteRequirements, completion: @escaping (String?) -> Void) {
        GuardControlQueue.queue.async {
            let finish: (String?) -> Void = { error in DispatchQueue.main.async { completion(error) } }
            guard self.controller.configured == false, !self.controller.active else { finish(GuardString.disableBeforeConfig.text); return }
            self.queue.async {
                var value = input
                guard LocalSurgeAuditor.verifiedCLI(), let profile = LocalSurgeAuditor.json(["dump", "profile", "effective"])?["profile"] as? String else { finish(GuardString.surgeReadFailed.text); return }
                value.expectedProfileDigest = SurgeContract.reviewDigest(profile)
                guard SurgeContract.validate(profile: profile, requirements: value) else { finish(GuardString.contractFailed.text); return }
                GuardControlQueue.queue.async { finish(self.controller.saveRequirements(value) ? nil : GuardString.changedNotSaved.text) }
            }
        }
    }

    func prepareHotReload(completion: @escaping (Result<HotReloadProposal, LocalizedMessage>) -> Void) {
        controller.prepareHotReloadProposal(completion: completion)
    }

    func cancelHotReloadReview() {
        controller.cancelHotReloadReview()
    }

    func commitHotReload(_ proposal: HotReloadProposal, completion: @escaping (Result<Void, LocalizedMessage>) -> Void) {
        controller.commitHotReload(proposal) { [weak self] result in
            if case .success = result { self?.recheck() }
            completion(result)
        }
    }

    func startDesktopUpdateWindow() -> Bool {
        GuardControlQueue.sync {
            let started = controller.startDesktopUpdateWindow()
            if started { controller.send(report: report); renderState() }
            return started
        }
    }

    func stopDesktopUpdateWindow() {
        GuardControlQueue.queue.async { [weak self] in
            guard let self else { return }
            self.controller.stopDesktopUpdateWindow()
            self.controller.send(report: self.report)
            self.renderState()
        }
    }

    func clearDesktopVersionUpdated() {
        GuardControlQueue.queue.async { [weak self] in
            self?.controller.clearDesktopVersionUpdatedFlag()
        }
    }

    func enable() {
        if !GuardControlQueue.isCurrent { GuardControlQueue.queue.async { [weak self] in self?.enable() }; return }
        guard config.localAuditConfigured else { stateMessage = GuardString.configureFirst.message; notifyUI(); return }
        UserDefaults.standard.set(true, forKey: "SurgeGuardProbeConsentV1")
        generation += 1; report = nil; monitoring = true; notifier.requestPermission(); controller.activate(protectedBundleIDs: [])
    }

    func lock() {
        if !GuardControlQueue.isCurrent { GuardControlQueue.sync { self.lock() }; return }
        generation += 1; monitoring = false; report = nil; probeQueue.async { self.probe.reset() }
        UserDefaults.standard.set(false, forKey: "SurgeGuardProbeConsentV1")
        controller.stopDesktopUpdateWindow()
        controller.send(report: nil, blockReason: "manual-block"); renderState()
    }

    func disable(_ completion: @escaping (Bool) -> Void) {
        GuardControlQueue.queue.async {
            self.lock()
            self.controller.disable { success in DispatchQueue.main.async { completion(success) } }
        }
    }

    func prepareTermination() -> () -> Void {
        let selected = GuardControlQueue.sync { records }
        return { [weak self] in
            guard let self else { return }
            self.queue.async {
                for row in selected where !ProcessInventory.isProtected(row.identity) {
                    guard captureProcessIdentity(pid: row.identity.pid) == row.identity else { continue }
                    _ = kill(row.identity.pid, SIGTERM)
                }
                GuardControlQueue.queue.async { self.refresh() }
            }
        }
    }

    func stop() {
        GuardControlQueue.sync { timer?.cancel(); leaseTimer?.cancel(); timer = nil; leaseTimer = nil; lock() }
    }
}
#endif
