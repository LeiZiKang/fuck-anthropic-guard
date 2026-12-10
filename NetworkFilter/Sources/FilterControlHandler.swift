import Foundation
import NetworkExtension
import Darwin

extension CCWFilterDataProvider {
    func reloadBinding(_ data: Data, session: UUID, reply: @escaping (Bool) -> Void) {
        guard data.count <= 16384,
              let update = try? JSONDecoder().decode(FilterBindingUpdate.self, from: data),
              update.protocolVersion == 2 else {
            reply(false); return
        }
        policyQueue.async {
            guard self.enforcing,
                  self.leaseEpoch.session == session,
                  self.sequenceGate.accept(update.sequence),
                  let newScope = BindingReloadEvaluator.validateReload(
                      update,
                      currentDigest: self.expectedProfileDigest,
                      proxy: self.proxyEndpoint,
                      approvedBundles: self.policy.protectedBundleIDs,
                      expectedSession: session,
                      expectedBootID: self.leaseEpoch.bootID,
                      expectedGeneration: self.leaseEpoch.generation
                  ) else {
                reply(false); return
            }
            self.expectedProfileDigest = update.expectedProfileDigest
            self.scopeDigest = newScope
            self.revoke("binding-reloaded")
            reply(true)
        }
    }

    func status(session: UUID, reply: @escaping (Data) -> Void) {
        policyQueue.async {
            guard self.leaseEpoch.session == session else { reply(Data()); return }
            let now = LeaseClock.now
            let blockingNow = self.policy.blocking(at: now)
            let updateActive = !blockingNow && DesktopSelfUpdatePolicy.isWindowActive(until: self.desktopUpdateUntil, at: now)
            let updateRemaining = updateActive ? DesktopSelfUpdatePolicy.remainingSeconds(until: self.desktopUpdateUntil, at: now) : 0
            let status = FilterStatus(
                enforcing: self.enforcing,
                blocking: blockingNow,
                blockedFlows: self.denied,
                protocolVersion: 2,
                proxyEndpoint: self.proxyEndpoint,
                routeAllowed: self.routeAllowed,
                routeDenied: self.routeDenied,
                unknownOwnerFlows: self.unknownOwnerFlows,
                networkGeneration: self.leaseEpoch.generation,
                invalidationReason: self.leaseEpoch.reason,
                policyChallenge: self.leaseEpoch.challenge,
                scopeDigest: self.scopeDigest,
                bootID: self.leaseEpoch.bootID,
                controlSessionID: self.leaseEpoch.session?.uuidString,
                connectionEvents: self.journal.events,
                connectionAllowed: self.journal.allowed,
                connectionDenied: self.journal.denied,
                identityCacheCount: self.sourceCache.count,
                identityCacheLimit: self.sourceCache.limit,
                identityCacheReclaimed: self.sourceCache.reclaimed,
                identityCacheOverflows: self.sourceCache.overflows,
                identityCacheUnknown: self.unknownLiveness,
                pendingIdentityChecks: self.pendingIdentities.count,
                expectedProfileDigest: self.expectedProfileDigest,
                desktopUpdateActive: updateActive,
                desktopUpdateRemainingSeconds: updateRemaining
            )
            reply((try? JSONEncoder().encode(status)) ?? Data())
        }
    }

    func verifiedDesktopUpdateProxy(from update: FilterPolicyUpdate, listener: ProcessIdentity) -> ProxyEndpoint? {
        guard let candidate = update.desktopUpdateProxy,
              candidate == update.policyEvidence?.systemProxyEndpoint,
              candidate.address == "127.0.0.1",
              candidate.kind == "http",
              candidate != proxyEndpoint,
              ccw_owns_loopback_socket(listener.pid, candidate.port, 0, 1) == 1 else {
            return nil
        }
        return candidate
    }

    func resolveIdentity(_ token: Data?, context: (FlowAttributionContext, FilterSourceIdentity?)) -> (FilterSourceIdentity?, Bool) {
        do {
            let source = try sourceIdentifier.identify(token, ownerUID: context.0.owner, approved: context.0.approved, cached: context.1)
            if source?.requiresProtectedRoute == true && context.1 == nil && withState({ sourceCache.isFull }) {
                identityCleanupQueue.sync { reclaimRetiredIdentities() }
            }
            return (source, false)
        } catch { return (nil, true) }
    }

    static func liveness(_ token: Data) -> Int32 {
        token.withUnsafeBytes { ccw_audit_liveness($0.baseAddress, $0.count) }
    }

    func reclaimRetiredIdentities() {
        let snapshot = withState { (lifecycleGeneration, sourceCache.keys) }
        guard !snapshot.1.isEmpty else { return }
        var retired: [Data] = []; var unknown = 0
        for token in snapshot.1 {
            let live = Self.liveness(token)
            if live == 0 { retired.append(token) } else if live == -1 { unknown += 1 }
        }
        withState {
            guard enforcing, lifecycleGeneration == snapshot.0 else { return }
            sourceCache.removeConfirmedRetired(retired); unknownLiveness = unknown
        }
    }

    func record(_ socket: NEFilterSocketFlow, source: FilterSourceIdentity? = nil, allowed: Bool, reason: String) {
        let token = socket.sourceProcessAuditToken ?? socket.sourceAppAuditToken
        let pid = token.map { data in data.withUnsafeBytes { ccw_audit_pid($0.baseAddress, $0.count) } } ?? 0
        let remote = socket.remoteEndpoint as? NWHostEndpoint
        let host = remote?.hostname ?? "unknown"
        let destination = (host.contains(":") ? "[\(host)]" : host) + ":" + (remote?.port ?? "?")
        let cached = token.flatMap { sourceCache[$0] }
        journal.append(pid: pid, client: source?.bundleID ?? cached?.bundleID ?? "Protected client",
            destination: destination, transport: socket.socketProtocol == IPPROTO_TCP ? "TCP" : socket.socketProtocol == IPPROTO_UDP ? "UDP" : "Other",
            allowed: allowed, reason: reason,
            cause: ["permission-unavailable", "permission-withdrawn"].contains(reason) ? GuardConnectionJournal.blockCause(shouldBlock: policy.shouldBlock, validUntil: policy.validUntil, now: LeaseClock.now, last: lastBlockCause) : nil)
    }
}

final class ProviderControlSession: NSObject, FilterControlProtocol {
    weak var provider: CCWFilterDataProvider?
    let id: UUID
    init(provider: CCWFilterDataProvider, id: UUID) { self.provider = provider; self.id = id }
    func updatePolicy(_ data: Data, reply: @escaping (Bool) -> Void) {
        guard let provider else { reply(false); return }
        provider.updatePolicy(data, session: id, reply: reply)
    }
    func reloadBinding(_ data: Data, reply: @escaping (Bool) -> Void) {
        guard let provider else { reply(false); return }
        provider.reloadBinding(data, session: id, reply: reply)
    }
    func status(reply: @escaping (Data) -> Void) {
        guard let provider else { reply(Data()); return }
        provider.status(session: id, reply: reply)
    }
}
