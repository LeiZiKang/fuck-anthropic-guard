import Foundation
import NetworkExtension
import Network
import SystemConfiguration
import Security
import Darwin
import OSLog

/// No packet payloads are parsed, retained, logged, or sent to the host.
@objc(CCWFilterDataProvider)
final class CCWFilterDataProvider: NEFilterDataProvider, NSXPCListenerDelegate {
    let policyQueue = DispatchQueue(label: "CCW.Filter.Policy")
    private let queueKey = DispatchSpecificKey<Bool>()
    var policy = FilterDecisionState()
    private var ownerUID: uid_t?
    private var flows = FilterFlowRegistry<NEFilterSocketFlow>()
    private var updateFlows = FilterFlowRegistry<NEFilterSocketFlow>()
    var sourceCache = ProtectedIdentityCache<FilterSourceIdentity>()
    let identityCleanupQueue = DispatchQueue(label: "CCW.IdentityCleanup", qos: .utility)
    private var identityCleanupTimer: DispatchSourceTimer?
    var unknownLiveness = 0
    var pendingIdentities = PendingFlowChecks()
    private let identityWorkers: OperationQueue = {
        let q = OperationQueue(); q.name = "CCW.Identity"; q.qualityOfService = .userInitiated; q.maxConcurrentOperationCount = 4; return q
    }()
    private let controlIdentityQueue = DispatchQueue(label: "CCW.ControlIdentity", qos: .userInitiated)
    let sourceIdentifier = FilterSourceIdentifier()
    var denied = 0
    var proxyEndpoint: ProxyEndpoint?
    var expectedProfileDigest = ""
    var scopeDigest = ""
    var desktopUpdateUntil: TimeInterval?
    var desktopUpdateProxy: ProxyEndpoint?
    var journal = GuardConnectionJournal()
    var lastBlockCause = "startup"
    var routeAllowed = 0
    var routeDenied = 0
    var unknownOwnerFlows = 0
    private var listener: NSXPCListener?
    private var expiryTimer: DispatchSourceTimer?
    var enforcing = false
    var lifecycleGeneration = 0
    var leaseEpoch = ProviderLeaseEpoch()
    private var controlConnection: NSXPCConnection?
    private var pathMonitor: NWPathMonitor?
    private var networkStore: SCDynamicStore?
    private let transportLog = Logger(subsystem: "com.leizikang.claude-connection-watcher.filter", category: "TransportLifecycle")
    private var dataDropLogCount = 0
    private var surgeOwner: ProcessIdentity?
    var sequenceGate = PolicySequenceGate()

    override init() {
        super.init()
        policyQueue.setSpecific(key: queueKey, value: true)
    }

    func withState<T>(_ body: () -> T) -> T {
        if DispatchQueue.getSpecific(key: queueKey) == true { return body() }
        return policyQueue.sync(execute: body)
    }

    override func startFilter(completionHandler: @escaping (Error?) -> Void) {
        let parsed: VerifiedFilterVendorConfig
        do { parsed = try VerifiedFilterVendorConfig.parse(filterConfiguration.vendorConfiguration) }
        catch { completionHandler(error); return }
        let generation = withState { () -> Int in
            leaseEpoch.invalidate("filter-start"); lifecycleGeneration += 1; ownerUID = parsed.uid
            policy = FilterDecisionState(); policy.protectedBundleIDs = Set(parsed.approved)
            proxyEndpoint = parsed.endpoint; enforcing = false
            expectedProfileDigest = parsed.profileDigest; scopeDigest = parsed.scopeDigest
            return lifecycleGeneration
        }
        let paths = NWPathMonitor()
        paths.pathUpdateHandler = { [weak self] path in
            self?.withState { if path.status != .satisfied { self?.revoke("network-change") } }
        }
        paths.start(queue: policyQueue); pathMonitor = paths
        var context = SCDynamicStoreContext(version: 0, info: Unmanaged.passUnretained(self).toOpaque(), retain: nil, release: nil, copyDescription: nil)
        networkStore = SCDynamicStoreCreate(nil, "CCWProviderNetwork" as CFString, { _, _, info in
            guard let info else { return }
            let provider = Unmanaged<CCWFilterDataProvider>.fromOpaque(info).takeUnretainedValue()
            provider.withState { provider.revoke("configuration-change") }
        }, &context)
        if let store = networkStore {
            SCDynamicStoreSetNotificationKeys(store, nil, ["State:/Network/Global/.*", "Setup:/Network/Service/.*/Proxies"] as CFArray)
            SCDynamicStoreSetDispatchQueue(store, policyQueue)
        }
        let listener = NSXPCListener(machServiceName: FilterConstants.machService)
        listener.delegate = self; listener.resume(); self.listener = listener
        let timer = DispatchSource.makeTimerSource(queue: policyQueue)
        timer.schedule(deadline: .now(), repeating: 1)
        timer.setEventHandler { [weak self] in
            guard let self else { return }
            if let owner = self.surgeOwner, KernelIdentity.capture(owner.pid) != owner { self.revoke("surge-process-lost") }
            self.dropTrackedFlowsIfNeeded()
        }
        expiryTimer = timer; timer.resume()
        let cleanup = DispatchSource.makeTimerSource(queue: identityCleanupQueue)
        cleanup.schedule(deadline: .now() + 5, repeating: 5, leeway: .milliseconds(250))
        cleanup.setEventHandler { [weak self] in self?.reclaimRetiredIdentities() }
        identityCleanupTimer = cleanup; cleanup.resume()
        let loopback4 = NENetworkRule(destinationNetwork: NWHostEndpoint(hostname: "127.0.0.0", port: "0"), prefix: 8, protocol: .any)
        let loopback6 = NENetworkRule(destinationNetwork: NWHostEndpoint(hostname: "::1", port: "0"), prefix: 128, protocol: .any)
        let rules = [loopback4, loopback6].map { NEFilterRule(networkRule: $0, action: .filterData) }
        apply(NEFilterSettings(rules: rules, defaultAction: .filterData)) { [weak self] error in
            self?.withState {
                guard let self, self.lifecycleGeneration == generation else { return }
                self.enforcing = error == nil
                if error != nil {
                    self.expiryTimer?.cancel(); self.expiryTimer = nil; self.identityCleanupTimer?.cancel()
                    self.identityCleanupTimer = nil; self.listener?.invalidate(); self.listener = nil
                }
            }
            completionHandler(error)
        }
    }

    override func sleep(completionHandler: @escaping () -> Void) { withState { revoke("sleep") }; completionHandler() }
    override func wake() { withState { revoke("wake") } }

    override func stopFilter(with reason: NEProviderStopReason, completionHandler: @escaping () -> Void) {
        identityWorkers.cancelAllOperations()
        identityCleanupTimer?.cancel(); identityCleanupTimer = nil
        pathMonitor?.cancel(); pathMonitor = nil
        if let store = networkStore { SCDynamicStoreSetDispatchQueue(store, nil) }; networkStore = nil
        controlConnection?.invalidate(); controlConnection = nil
        expiryTimer?.cancel(); expiryTimer = nil
        listener?.invalidate(); listener = nil
        withState {
            lifecycleGeneration += 1; enforcing = false; _ = flows.withdraw(); _ = updateFlows.withdraw()
            desktopUpdateUntil = nil; desktopUpdateProxy = nil
            pendingIdentities.reset(); sourceCache.removeAll(); policy = FilterDecisionState(); ownerUID = nil
        }
        completionHandler()
    }

    override func handleNewFlow(_ flow: NEFilterFlow) -> NEFilterNewFlowVerdict {
        guard let socket = flow as? NEFilterSocketFlow, socket.direction == .outbound else { return .allow() }
        let token = socket.sourceProcessAuditToken ?? socket.sourceAppAuditToken
        let context = withState {
            (FlowAttributionContext(owner: ownerUID, approved: policy.protectedBundleIDs, lifecycle: lifecycleGeneration),
             token.flatMap { sourceCache[$0] })
        }
        let uid = token.flatMap { data -> uid_t? in
            guard data.count == MemoryLayout<audit_token_t>.size else { return nil }
            return data.withUnsafeBytes { ccw_audit_euid($0.baseAddress, $0.count) }
        }
        if token == nil || context.1?.requiresProtectedRoute == true || (uid != nil && context.0.owner != nil && uid != context.0.owner) {
            let result = resolveIdentity(token, context: context)
            return decideNewFlow(socket, token: token, context: context.0, source: result.0, identityFailed: result.1)
        }
        guard let token, let owner = context.0.owner else { return .drop() }
        let pid = token.withUnsafeBytes { ccw_audit_pid($0.baseAddress, $0.count) }
        guard let lineage = KernelIdentity.lineage(pid, owner: owner), !lineage.isEmpty else { return .drop() }
        let id = socket.identifier
        let ticket: PendingFlowChecks.Ticket? = withState {
            guard context.0.matches(owner: ownerUID, approved: policy.protectedBundleIDs, lifecycle: lifecycleGeneration, enforcing: enforcing) else { return nil }
            switch pendingIdentities.begin(id) {
            case .accepted(let ticket): return ticket
            case .duplicate: return nil
            case .capacity: revoke("identity-check-capacity"); return nil
            }
        }
        guard let ticket else { return .drop() }
        let began = LeaseClock.now
        let work: () -> Void = { [weak self] in
            guard let self else { return }
            let result = self.resolveIdentity(token, context: context)
            let lineageMatches = FlowLineageConsistency.valid(lineage, KernelIdentity.lineage(pid, owner: owner))
            self.withState {
                guard self.pendingIdentities.finish(ticket), self.enforcing,
                      self.lifecycleGeneration == context.0.lifecycle else { return }
                let verdict: NEFilterNewFlowVerdict
                if LeaseClock.now - began >= 5 || !lineageMatches { verdict = .drop() }
                else { verdict = self.decideNewFlow(socket, token: token, context: context.0, source: result.0, identityFailed: result.1) }
                self.resumeFlow(socket, with: verdict)
            }
        }
        let path = lineage.first?.identity.executablePath
        if path == "/Applications/Surge.app/Contents/Applications/surge-cli"
            || path == "/Applications/fuck-anthropic guard.app/Contents/MacOS/ClaudeConnectionWatcher" {
            controlIdentityQueue.async(execute: work)
        } else { identityWorkers.addOperation(work) }
        return .pause()
    }

    private func decideNewFlow(_ socket: NEFilterSocketFlow, token: Data?, context: FlowAttributionContext, source: FilterSourceIdentity?, identityFailed: Bool) -> NEFilterNewFlowVerdict {
        withState { () -> NEFilterNewFlowVerdict in
            guard context.matches(owner: ownerUID, approved: policy.protectedBundleIDs,
                                  lifecycle: lifecycleGeneration, enforcing: enforcing) else { return .drop() }
            if identityFailed { unknownOwnerFlows += 1; return .allow() }
            if let token, let source, source.requiresProtectedRoute {
                if !sourceCache.insert(source, for: token) { revoke("identity-cache-capacity") }
            }
            let scope = FilterScope.classify(owner: ownerUID, source: source,
                                             hostname: socket.remoteHostname, approved: policy.protectedBundleIDs, dedicatedEndpoint: false)
            if scope == .unknownOwner || scope == .unattributedUserFlow { unknownOwnerFlows += 1; return .allow() }
            guard scope == .protectedFlow else { return .allow() }
            if let token, Self.liveness(token) == 0 { return .drop() }
            if source == nil || source?.bundleID.isEmpty == true { unknownOwnerFlows += 1 }
            if source?.infrastructure != true || source?.requiresProtectedRoute == true {
                let remote = socket.remoteEndpoint as? NWHostEndpoint
                let isTCP = socket.socketProtocol == IPPROTO_TCP
                let now = LeaseClock.now
                let blockingNow = policy.blocking(at: now) || surgeOwner.map({ KernelIdentity.capture($0.pid) != $0 }) != false
                if proxyEndpoint?.matches(address: remote?.hostname, port: remote?.port, tcp: isTCP) != true {
                    if DesktopSelfUpdatePolicy.allowFlow(
                        mainBlocking: blockingNow, windowUntil: desktopUpdateUntil, now: now,
                        source: source, tcp: isTCP, remoteAddress: remote?.hostname, remotePort: remote?.port,
                        remoteHostname: socket.remoteHostname, verifiedSystemProxy: desktopUpdateProxy
                    ) {
                        guard updateFlows.insert(socket, id: socket.identifier) else {
                            denied += 1; record(socket, source: source, allowed: false, reason: "flow-capacity"); return .drop()
                        }
                        routeAllowed += 1
                        record(socket, source: source, allowed: true, reason: "desktop-update-window")
                        let verdict = NEFilterNewFlowVerdict.filterDataVerdict(withFilterInbound: true, peekInboundBytes: 1, filterOutbound: true, peekOutboundBytes: 1)
                        verdict.shouldReport = true
                        return verdict
                    }
                    routeDenied += 1; denied += 1; record(socket, source: source, allowed: false, reason: "wrong-endpoint"); return .drop()
                }
                routeAllowed += 1
            }
            if policy.blocking(at: LeaseClock.now) || surgeOwner.map({ KernelIdentity.capture($0.pid) != $0 }) != false {
                denied += 1; record(socket, source: source, allowed: false, reason: "permission-unavailable"); return .drop()
            }
            guard flows.insert(socket, id: socket.identifier) else {
                denied += 1; record(socket, source: source, allowed: false, reason: "flow-capacity"); return .drop()
            }
            record(socket, source: source, allowed: true, reason: "verified-route")
            let verdict = NEFilterNewFlowVerdict.filterDataVerdict(withFilterInbound: true, peekInboundBytes: 1, filterOutbound: true, peekOutboundBytes: 1)
            verdict.shouldReport = true
            return verdict
        }
    }

    override func handleInboundData(from flow: NEFilterFlow, readBytesStartOffset offset: Int, readBytes: Data) -> NEFilterDataVerdict {
        handleOutboundData(from: flow, readBytesStartOffset: offset, readBytes: readBytes)
    }

    private func logDataDrop(reason: String) {
        guard dataDropLogCount < 16 else { return }; dataDropLogCount += 1
        transportLog.info("protected-flow-drop reason=\(reason, privacy: .public)")
    }

    override func handleOutboundData(from flow: NEFilterFlow, readBytesStartOffset offset: Int, readBytes: Data) -> NEFilterDataVerdict {
        withState {
            enforceClientTransportExpiry()
            let now = LeaseClock.now
            let isUpdateFlow = updateFlows.entries[flow.identifier] != nil
            guard flows.entries[flow.identifier] != nil || isUpdateFlow else { return .drop() }
            if policy.blocking(at: now) || (isUpdateFlow && !DesktopSelfUpdatePolicy.isWindowActive(until: desktopUpdateUntil, at: now)) {
                logDataDrop(reason: isUpdateFlow ? "desktop-update-ended" : "client-data-policy")
                if let socket = flow as? NEFilterSocketFlow {
                    if isUpdateFlow && !policy.blocking(at: now) { lastBlockCause = "desktop-update-ended" }
                    record(socket, allowed: false, reason: "permission-withdrawn")
                }
                denied += 1; flows.closed(flow.identifier); updateFlows.closed(flow.identifier); return .drop()
            }
            return NEFilterDataVerdict(passBytes: 4096, peekBytes: 1)
        }
    }

    override func handleOutboundDataComplete(for flow: NEFilterFlow) -> NEFilterDataVerdict {
        withState {
            enforceClientTransportExpiry()
            let now = LeaseClock.now
            let isUpdateFlow = updateFlows.entries[flow.identifier] != nil
            if policy.blocking(at: now) || (isUpdateFlow && !DesktopSelfUpdatePolicy.isWindowActive(until: desktopUpdateUntil, at: now)) {
                logDataDrop(reason: isUpdateFlow ? "desktop-update-ended" : "client-complete-policy")
                if (flows.entries[flow.identifier] != nil || isUpdateFlow), let socket = flow as? NEFilterSocketFlow {
                    record(socket, allowed: false, reason: "permission-withdrawn")
                }
                flows.closed(flow.identifier); updateFlows.closed(flow.identifier); denied += 1; return .drop()
            }
            return .allow()
        }
    }

    override func handle(_ report: NEFilterReport) {
        guard report.event == .flowClosed, let flow = report.flow else { return }
        withState { pendingIdentities.cancel(flow.identifier); flows.closed(flow.identifier); updateFlows.closed(flow.identifier) }
    }

    private func enforceClientTransportExpiry() {
        if let owner = surgeOwner, KernelIdentity.capture(owner.pid) != owner { revoke("surge-process-lost") }
    }

    private func dropTrackedFlowsIfNeeded() {
        enforceClientTransportExpiry()
        let now = LeaseClock.now
        let mainBlocking = policy.blocking(at: now)
        if mainBlocking || !DesktopSelfUpdatePolicy.isWindowActive(until: desktopUpdateUntil, at: now) {
            let updateTargets = updateFlows.withdraw()
            if !mainBlocking && !updateTargets.isEmpty { lastBlockCause = "desktop-update-ended" }
            desktopUpdateUntil = nil; desktopUpdateProxy = nil
            for flow in updateTargets { record(flow, allowed: false, reason: "permission-withdrawn"); update(flow, using: .drop(), for: .any); denied += 1 }
        }
        guard mainBlocking else { return }
        let targets = flows.withdraw()
        for flow in targets { record(flow, allowed: false, reason: "permission-withdrawn"); update(flow, using: .drop(), for: .any); denied += 1 }
    }

    func revoke(_ reason: String) {
        lastBlockCause = GuardConnectionJournal.causes.contains(reason) ? reason : "host-blocked"
        surgeOwner = nil; desktopUpdateUntil = nil; desktopUpdateProxy = nil
        let knownReasons = ["network-change", "configuration-change", "sleep", "wake", "scope-capacity", "identity-cache-capacity", "identity-check-capacity", "identity-check-duplicate", "coverage-unknown", "identity-unknown", "relay-control-expired", "control-connected", "control-lost", "user-stopped-relay", "relay-identity-lost", "binding-reloaded"]
        transportLog.notice("revoke reason=\(knownReasons.contains(reason) ? reason : "other", privacy: .public)")
        leaseEpoch.invalidate(reason)
        policy.accept(FilterPolicyUpdate(block: true), at: LeaseClock.now)
        dropTrackedFlowsIfNeeded()
    }

    func listener(_ listener: NSXPCListener, shouldAcceptNewConnection connection: NSXPCConnection) -> Bool {
        guard connection.effectiveUserIdentifier == withState({ ownerUID }) else { return false }
        guard let caller = KernelIdentity.capture(connection.processIdentifier), caller.effectiveUID == connection.effectiveUserIdentifier, KernelIdentity.verified(caller, requirement: FilterConstants.hostRequirement) else { return false }
        connection.setCodeSigningRequirement(FilterConstants.hostRequirement)
        let id = UUID()
        let accepted = withState { () -> Bool in
            guard enforcing, leaseEpoch.session == nil else { return false }
            leaseEpoch.connect(id); sequenceGate = PolicySequenceGate(); controlConnection = connection; revoke("control-connected"); return true
        }
        guard accepted else { return false }
        connection.exportedInterface = NSXPCInterface(with: FilterControlProtocol.self)
        connection.exportedObject = ProviderControlSession(provider: self, id: id)
        let lost: () -> Void = { [weak self] in
            self?.withState {
                guard let self, self.leaseEpoch.disconnect(id) else { return }
                self.controlConnection = nil; self.revoke("control-lost")
            }
        }
        connection.invalidationHandler = lost; connection.interruptionHandler = lost
        connection.resume(); return true
    }

    func updatePolicy(_ data: Data, session: UUID, reply: @escaping (Bool) -> Void) {
        guard data.count <= 16384, let update = try? JSONDecoder().decode(FilterPolicyUpdate.self, from: data), update.protocolVersion == 2 else { reply(false); return }
        policyQueue.async {
            guard self.enforcing, self.leaseEpoch.session == session, self.sequenceGate.accept(update.sequence) else { reply(false); return }
            if update.block {
                self.lastBlockCause = update.blockReason.flatMap { GuardConnectionJournal.causes.contains($0) ? $0 : nil } ?? "host-blocked"
                self.desktopUpdateUntil = nil; self.desktopUpdateProxy = nil
                self.policy.accept(update, at: LeaseClock.now)
                self.enforceClientTransportExpiry()
            } else {
                guard let listener = update.policyEvidence?.surgeOwner, listener.effectiveUID == self.ownerUID, KernelIdentity.verifiedSurge(listener),
                      self.leaseEpoch.accepts(session: session, generation: update.providerGeneration),
                      update.bootID == self.leaseEpoch.bootID, update.controlSessionID == session.uuidString,
                      PolicyEvidenceVerifier.valid(update.policyEvidence, challenge: self.leaseEpoch.challenge,
                                                   scope: self.scopeDigest, profileDigest: self.expectedProfileDigest, now: Date(), uptime: LeaseClock.now),
                      let evidenceExpiry = update.policyEvidence?.expiresClock else {
                    self.lastBlockCause = "policy-rejected"
                    self.desktopUpdateUntil = nil; self.desktopUpdateProxy = nil
                    self.policy.accept(FilterPolicyUpdate(block: true), at: LeaseClock.now)
                    self.dropTrackedFlowsIfNeeded(); reply(false); return
                }
                self.surgeOwner = listener
                let now = LeaseClock.now
                let clampedUpdateUntil = DesktopSelfUpdatePolicy.clampedDeadline(requested: update.desktopUpdateUntil, now: now)
                self.desktopUpdateUntil = clampedUpdateUntil
                self.desktopUpdateProxy = clampedUpdateUntil == nil ? nil : self.verifiedDesktopUpdateProxy(from: update, listener: listener)
                var bounded = update
                bounded.validUntil = min(update.validUntil ?? 0, evidenceExpiry) - 1
                if let expiry = bounded.validUntil {
                    let nextWake = clampedUpdateUntil.map { min(expiry, $0) } ?? expiry
                    self.expiryTimer?.schedule(deadline: .now() + max(0, nextWake - now), repeating: .seconds(1), leeway: .milliseconds(10))
                }
                self.policy.accept(bounded, at: now)
            }
            self.dropTrackedFlowsIfNeeded(); reply(true)
        }
    }
}

NEProvider.startSystemExtensionMode()
dispatchMain()
