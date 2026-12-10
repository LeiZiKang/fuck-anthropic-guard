import AppKit
import NetworkExtension
import SystemExtensions
import OSLog

final class FilterController: NSObject {
    var onUpdate: (() -> Void)?
    var onPolicyInvalidated: (() -> Void)?
    var providerGeneration: Int?
    var providerBootID: String?
    var controlSessionID: String?
    var providerProfileDigest: String?
    private(set) var policyChallenge = ""
    private(set) var policyScopeDigest = ""
    var policyEvidence: LocalPolicyEvidence?
    let auditor = LocalSurgeAuditor()
    let hotReloadQueue = DispatchQueue(label: "CCW.HotReload", qos: .userInitiated)
    var hotReload = HotReloadCoordinator()
    var hotReloadDisconnectHandler: (() -> Void)?
    var onPolicyUpdated: (() -> Void)?
    var policyAuditReason: String { auditor.reason }
    private(set) var invalidationReason = "startup"
    var acknowledgement = FilterAcknowledgement()
    var configured: Bool? = nil
    var extensionApproval = LocalizedMessage("未确认", "Unconfirmed")
    var callbacks = FilterCallbackGate()
    var statusTimer: DispatchSourceTimer?
    private var reconnectAttempts = 0
    var retryScheduled = false
    var policyRequestID = 0
    var lastPolicyPayload: Data?
    var issuedBlockReason: String?
    var desktopUpdateUntil: TimeInterval?
    var providerDesktopUpdateActive = false
    var providerDesktopUpdateRemaining = 0
    var desktopUpdateTracker = DesktopUpdateTracker()
    var desktopVersionUpdated = false
    private let evidenceLog = Logger(subsystem: "com.leizikang.claude-connection-watcher", category: "EvidenceDiagnostics")
    private var evidenceLogBudget = 40
    private var lastEvidenceLog: TimeInterval = -.infinity

    var hasBindingMismatch: Bool {
        HotReloadCoordinator.hasBindingMismatch(configured: configured, active: active,
            hostDigest: requirements.expectedProfileDigest, providerDigest: providerProfileDigest)
    }

    var hotReloadAvailable: Bool {
        configured == true && active && !pending && !hotReload.isBusy && (auditor.hasDigestDrift || hasBindingMismatch)
    }

    var desktopUpdateActive: Bool {
        DesktopSelfUpdatePolicy.isWindowActive(until: desktopUpdateUntil, at: LeaseClock.now)
            && !blocking && active && providerDesktopUpdateActive
    }

    var desktopUpdateRemainingSeconds: Int {
        guard desktopUpdateActive else { return 0 }
        let hostRemaining = DesktopSelfUpdatePolicy.remainingSeconds(until: desktopUpdateUntil, at: LeaseClock.now)
        return providerDesktopUpdateRemaining > 0 ? min(hostRemaining, providerDesktopUpdateRemaining) : hostRemaining
    }

    var protectionExplanation: String {
        if let message { return message.value }
        if let issuedBlockReason { return ProtectionReason.title(issuedBlockReason) }
        if blocking {
            if let event = connectionEvents.last(where: { $0.decision == "deny" && $0.cause != nil }),
               Date().timeIntervalSince1970 - event.timestamp < 10 { return ProtectionReason.title(event.cause!) }
            return L10n.text("正在核对代理出口与分流规则，通过后自动恢复", "Checking proxy egress and rules; connections resume when verified")
        }
        return ProtectionReason.title(policyAuditReason)
    }

    var requirements = RouteRequirements()
    private(set) var connectionEvents: [GuardConnectionEvent] = []
    private(set) var connectionAllowed: Int?
    private(set) var connectionDenied: Int?
    private(set) var journalAvailable = false
    private(set) var lastStatusAt: Date?
    private(set) var routeAllowed = 0
    private(set) var routeDenied = 0
    private(set) var unknownOwnerFlows = 0
    private(set) var capacityDetail = ""
    var removalRequest: OSSystemExtensionRequest?
    var routeGate: RouteGateResult = .unconfigured
    var active: Bool { acknowledgement.current(at: LeaseClock.now)?.enforcing == true }
    var pending = false
    private(set) var blockedFlows = 0
    private(set) var blocking = true
    var message: LocalizedMessage?
    var connection: NSXPCConnection?
    var selectedBundleIDs: [String] = []

    override init() {
        super.init()
        auditor.onUpdate = { [weak self] in self?.onPolicyUpdated?() }
        if let data = UserDefaults.standard.data(forKey: "SurgeGuardRequirementsV1"), data.count < 4096,
           let value = try? JSONDecoder().decode(RouteRequirements.self, from: data), value.isConfigured { requirements = value }
    }

    func saveRequirements(_ value: RouteRequirements) -> Bool {
        guard value.isConfigured, !pending, !active, !bundled || configured == false,
              let data = try? JSONEncoder().encode(value) else { return false }
        requirements = value; UserDefaults.standard.set(data, forKey: "SurgeGuardRequirementsV1")
        routeGate = .probeUnavailable; onUpdate?(); return true
    }

    var bundled: Bool {
        FileManager.default.fileExists(atPath: Bundle.main.bundlePath + "/Contents/Library/SystemExtensions/" + FilterConstants.bundleID + ".systemextension")
    }

    func connect(resetRetries: Bool = true) {
        guard bundled else { return }
        if resetRetries { reconnectAttempts = 0 }
        callbacks.reconnect()
        providerGeneration = nil; providerBootID = nil; controlSessionID = nil; providerProfileDigest = nil
        policyChallenge = ""; policyScopeDigest = ""; policyEvidence = nil
        desktopUpdateUntil = nil; providerDesktopUpdateActive = false; providerDesktopUpdateRemaining = 0
        auditor.invalidate()
        onPolicyInvalidated?()
        let generation = callbacks.generation
        retryScheduled = false
        acknowledgement.invalidate()
        connection?.invalidate()
        statusTimer?.cancel()
        statusTimer = GuardControlQueue.repeating(2) { [weak self] in
            self?.onUpdate?()
            self?.readStatus()
        }
        let connection = NSXPCConnection(machServiceName: FilterConstants.machService, options: .privileged)
        connection.setCodeSigningRequirement(FilterConstants.providerRequirement)
        connection.remoteObjectInterface = NSXPCInterface(with: FilterControlProtocol.self)
        connection.invalidationHandler = { [weak self] in GuardControlQueue.queue.async {
            guard let self, self.callbacks.generation == generation else { return }
            self.connectionFailed()
        } }
        connection.interruptionHandler = { [weak self] in GuardControlQueue.queue.async {
            guard let self, self.callbacks.generation == generation else { return }
            self.connectionFailed()
        } }
        self.connection = connection
        let manager = NEFilterManager.shared()
        manager.loadFromPreferences { [weak self] error in
            GuardControlQueue.queue.async {
                guard let self, self.callbacks.generation == generation else { return }
                self.applyLoadedConfiguration(manager: manager, error: error)
                self.onUpdate?()
            }
        }
        connection.resume()
        readStatus()
    }

    func readConfigurationOnly() {
        let manager = NEFilterManager.shared()
        manager.loadFromPreferences { [weak self] error in
            GuardControlQueue.queue.async {
                guard let self else { return }
                self.applyLoadedConfiguration(manager: manager, error: error)
                self.onUpdate?()
            }
        }
    }

    private func applyLoadedConfiguration(manager: NEFilterManager, error: Error?) {
        if error != nil { configured = nil }
        else if manager.providerConfiguration == nil { configured = false }
        else if manager.providerConfiguration?.filterDataProviderBundleIdentifier == FilterConstants.bundleID,
                FilterScope.ownerUID(manager.providerConfiguration?.vendorConfiguration?["ownerUID"] as? NSNumber) == geteuid() {
            configured = manager.isEnabled
            if manager.providerConfiguration?.vendorConfiguration?["fixedRelayPolicy"] != nil {
                message = LocalizedMessage("检测到旧版专用代理配置，请保持旧保护停用后重新配置。", "Legacy proxy configuration found. Disable the old protection before setup.")
            }
        } else { configured = nil }
    }

    /// Explicit Refresh retries IPC only; it never installs or enables a filter.
    func retryStatus() {
        guard !pending else { return }
        if connection == nil || !active { connect() } else { readStatus() }
    }

    private func connectionFailed() {
        callbacks.reconnect()
        providerGeneration = nil; providerBootID = nil; controlSessionID = nil; providerProfileDigest = nil
        policyChallenge = ""; policyScopeDigest = ""; policyEvidence = nil
        desktopUpdateUntil = nil; providerDesktopUpdateActive = false; providerDesktopUpdateRemaining = 0
        auditor.invalidate()
        onPolicyInvalidated?()
        abortInFlightHotReloadOnDisconnect()
        let generation = callbacks.generation
        connection?.invalidate(); connection = nil
        statusTimer?.cancel(); statusTimer = nil
        acknowledgement.invalidate()
        lastPolicyPayload = nil
        message = LocalizedMessage("扩展失联；执行未知。最多重试三次，可点刷新重试。", "Provider unavailable; enforcement unknown. Up to three retries; Refresh retries manually.")
        onUpdate?()
        guard reconnectAttempts < 3, !retryScheduled else { return }
        reconnectAttempts += 1; retryScheduled = true
        let delay = pow(2.0, Double(reconnectAttempts))
        GuardControlQueue.queue.asyncAfter(deadline: .now() + delay) { [weak self] in
            guard let self, self.callbacks.generation == generation, self.retryScheduled else { return }
            self.retryScheduled = false
            self.connect(resetRetries: false)
        }
    }

    func send(report: RegionReport?, blockReason: String? = nil) {
        defer { onUpdate?() }
        routeGate = requirements.evaluateProbe(report: report, now: Date(), uptime: LeaseClock.now)
        auditor.refresh(requirements: requirements, challenge: policyChallenge, scope: policyScopeDigest)
        policyEvidence = auditor.evidence
        if routeGate == .matched && !PolicyEvidenceVerifier.valid(policyEvidence, challenge: policyChallenge,
            scope: policyScopeDigest, profileDigest: requirements.expectedProfileDigest, now: Date(), uptime: LeaseClock.now) { routeGate = .policyUnverified }
        if routeGate == .matched && report?.proxyOwner != policyEvidence?.surgeOwner { routeGate = .policyUnverified }
        if routeGate == .policyUnverified, evidenceLogBudget > 0, LeaseClock.now - lastEvidenceLog >= 1 {
            evidenceLogBudget -= 1; lastEvidenceLog = LeaseClock.now
            let now = LeaseClock.now
            let wallAge = policyEvidence.map { Date().timeIntervalSince1970 - $0.checkedAt } ?? -999
            let monoAge = policyEvidence.map { now - $0.checkedClock } ?? -999
            let remaining = policyEvidence.map { $0.expiresClock - now } ?? -999
            let span = policyEvidence.map { $0.expiresClock - $0.checkedClock } ?? -999
            let challenge = policyEvidence?.challenge == policyChallenge
            let scope = policyEvidence?.scopeDigest == policyScopeDigest
            let profile = policyEvidence?.activeProfileDigest == requirements.expectedProfileDigest
            let owner = report?.proxyOwner == policyEvidence?.surgeOwner
            let flags = policyEvidence.map { $0.dedicatedPortVerified && $0.listenerVerified && $0.runtimeStable && $0.surgeOwner != nil } ?? false
            evidenceLog.notice("unverified wallAge=\(wallAge, privacy: .public) monoAge=\(monoAge, privacy: .public) remaining=\(remaining, privacy: .public) span=\(span, privacy: .public) challenge=\(challenge, privacy: .public) scope=\(scope, privacy: .public) profile=\(profile, privacy: .public) owner=\(owner, privacy: .public) flags=\(flags, privacy: .public)")
        }
        guard let connection else { return }
        let generation = callbacks.generation
        let bindingMismatch = hasBindingMismatch
        let block = routeGate != .matched || bindingMismatch || hotReload.state != .idle
        if block || !DesktopSelfUpdatePolicy.isWindowActive(until: desktopUpdateUntil, at: LeaseClock.now) {
            desktopUpdateUntil = nil
        } else if desktopUpdateTracker.observe(currentVersion: DesktopUpdateTracker.installedDesktopVersion()) {
            desktopVersionUpdated = true
            desktopUpdateUntil = nil
        }
        let diagnostic: String
        if let blockReason, GuardConnectionJournal.causes.contains(blockReason) { diagnostic = blockReason }
        else if bindingMismatch { diagnostic = "binding-mismatch" }
        else {
            switch routeGate {
            case .matched: diagnostic = "host-blocked"
            case .unconfigured: diagnostic = "requirements-incomplete"
            case .probeUnavailable: diagnostic = "probe-unavailable"
            case .exitUnknown: diagnostic = "exit-unknown"
            case .exitMismatch: diagnostic = "exit-mismatch"
            case .policyUnverified: diagnostic = GuardConnectionJournal.causes.contains(policyAuditReason) ? policyAuditReason : "policy-unverified"
            }
        }
        issuedBlockReason = block ? diagnostic : nil
        let expiry = block ? nil : report.map {
            min($0.checkedUptime + FilterDecisionState.lease, policyEvidence?.expiresClock ?? 0)
        }
        let updateUntil = block ? nil : desktopUpdateUntil
        let updateProxy = updateUntil == nil ? nil : policyEvidence?.systemProxyEndpoint
        let encoder = JSONEncoder(); encoder.outputFormatting = .sortedKeys
        let payload = FilterPolicyUpdate(providerGeneration: providerGeneration, policyEvidence: policyEvidence,
            bootID: providerBootID, controlSessionID: controlSessionID, block: block, validUntil: expiry,
            blockReason: block ? diagnostic : nil, desktopUpdateUntil: updateUntil, desktopUpdateProxy: updateProxy)
        guard let fingerprint = try? encoder.encode(payload), fingerprint != lastPolicyPayload else { return }
        policyRequestID += 1
        let requestID = policyRequestID
        var sequenced = payload; sequenced.sequence = UInt64(requestID)
        guard let data = try? encoder.encode(sequenced) else { return }
        lastPolicyPayload = fingerprint
        let proxy = connection.remoteObjectProxyWithErrorHandler { [weak self] _ in
            GuardControlQueue.queue.async {
                guard let self, self.callbacks.generation == generation, self.policyRequestID == requestID else { return }
                self.connectionFailed()
            }
        } as? FilterControlProtocol
        proxy?.updatePolicy(data) { [weak self] accepted in
            GuardControlQueue.queue.async {
                guard let self, self.callbacks.generation == generation, self.policyRequestID == requestID else { return }
                if !accepted { self.acknowledgement.invalidate(); self.lastPolicyPayload = nil }
                self.readStatus()
            }
        }
    }

    func readStatus() {
        guard let connection, let token = callbacks.begin() else { return }
        let requestedAt = LeaseClock.now
        GuardControlQueue.queue.asyncAfter(deadline: .now() + 5) { [weak self] in
            guard let self, self.callbacks.finish(token) else { return }
            self.connectionFailed()
        }
        let proxy = connection.remoteObjectProxyWithErrorHandler { [weak self] _ in
            GuardControlQueue.queue.async {
                guard let self, self.callbacks.finish(token) else { return }
                self.connectionFailed()
            }
        } as? FilterControlProtocol
        proxy?.status { [weak self] data in
            GuardControlQueue.queue.async {
                guard let self, self.callbacks.finish(token) else { return }
                guard LeaseClock.now - requestedAt < 5,
                      data.count < 131072, let status = try? JSONDecoder().decode(FilterStatus.self, from: data),
                      status.protocolVersion == 2, status.networkGeneration != nil, status.bootID != nil, status.controlSessionID != nil, status.policyChallenge != nil, status.scopeDigest != nil,
                      status.proxyEndpoint == self.requirements.proxy,
                      status.routeAllowed != nil, status.routeDenied != nil, status.unknownOwnerFlows != nil,
                      status.blockedFlows >= 0,
                      (status.connectionEvents?.count ?? 0) <= GuardConnectionJournal.limit,
                      status.connectionEvents?.allSatisfy({ $0.valid }) != false,
                      (status.connectionAllowed ?? 0) >= 0, (status.connectionDenied ?? 0) >= 0 else { self.connectionFailed(); return }
                self.policyChallenge = status.policyChallenge ?? ""
                self.policyScopeDigest = status.scopeDigest ?? ""
                self.providerProfileDigest = status.expectedProfileDigest
                self.providerDesktopUpdateActive = status.desktopUpdateActive == true
                self.providerDesktopUpdateRemaining = max(0, status.desktopUpdateRemainingSeconds ?? 0)
                if self.providerGeneration != status.networkGeneration || self.providerBootID != status.bootID || self.controlSessionID != status.controlSessionID {
                    self.providerBootID = status.bootID; self.controlSessionID = status.controlSessionID
                    self.providerGeneration = status.networkGeneration
                    self.auditor.invalidate()
                    self.onPolicyInvalidated?()
                }
                self.invalidationReason = status.invalidationReason ?? "unknown"
                self.reconnectAttempts = 0
                self.acknowledgement = FilterAcknowledgement(status: status, receivedAt: LeaseClock.now)
                self.blocking = status.blocking; self.blockedFlows = status.blockedFlows
                self.routeAllowed = status.routeAllowed ?? 0; self.routeDenied = status.routeDenied ?? 0
                self.unknownOwnerFlows = status.unknownOwnerFlows ?? 0
                if let count = status.identityCacheCount, let limit = status.identityCacheLimit,
                   let reclaimed = status.identityCacheReclaimed, let pending = status.pendingIdentityChecks,
                   let unknown = status.identityCacheUnknown, let overflows = status.identityCacheOverflows,
                   count >= 0, limit > 0, count <= limit, reclaimed >= 0, pending >= 0, unknown >= 0, overflows >= 0 {
                    self.capacityDetail = L10n.text("进程记录 \(count)/\(limit) · 已回收 \(reclaimed) · 待核验 \(pending) · 状态未知 \(unknown) · 满额次数 \(overflows)", "Process records \(count)/\(limit) · Reclaimed \(reclaimed) · Pending \(pending) · Unknown \(unknown) · Full \(overflows)")
                } else { self.capacityDetail = L10n.text("等待进程跟踪容量状态", "Waiting for process tracking counters") }
                self.connectionEvents = status.connectionEvents ?? []
                self.connectionAllowed = status.connectionAllowed; self.connectionDenied = status.connectionDenied
                self.journalAvailable = status.connectionEvents != nil && status.connectionAllowed != nil && status.connectionDenied != nil
                self.lastStatusAt = Date()
                self.message = nil; self.onUpdate?()
            }
        }
    }

    func finishDisable() {
        message = nil; configured = false; callbacks.reconnect(); retryScheduled = false
        providerProfileDigest = nil; desktopUpdateUntil = nil
        providerDesktopUpdateActive = false; providerDesktopUpdateRemaining = 0
        desktopUpdateTracker.clear(); desktopVersionUpdated = false
        hotReloadDisconnectHandler = nil
        hotReload.reset()
        acknowledgement.invalidate(); connection?.invalidate(); connection = nil
        statusTimer?.cancel(); statusTimer = nil
    }
}
