import XCTest
import Foundation

// Source-derived production slow-path model. No live filter or sockets.
private enum OfflineVerdict: Equatable {
    case allowed, dropped, paused
    static func allow() -> Self { .allowed }
    static func drop() -> Self { .dropped }
    static func pause() -> Self { .paused }
}

private final class OfflineFlow {
    let identifier: UUID
    init(_ id: UUID = UUID()) { identifier = id }
}

private final class OfflineQueue {
    var immediate = false
    var work: [() -> Void] = []
    func addOperation(_ action: @escaping () -> Void) { if immediate { action() } else { work.append(action) } }
    func async(execute action: @escaping () -> Void) { addOperation(action) }
    func drain() { let saved = work; work = []; saved.forEach { $0() } }
}

private final class OfflineProvider {
    var ownerUID: UInt32? = 501
    var policy = FilterDecisionState()
    var enforcing = true
    var lifecycleGeneration = 1
    var pendingIdentities = PendingFlowChecks()
    var flows = FilterFlowRegistry<UUID>()
    var leaseEpoch = ProviderLeaseEpoch()
    var surgeOwner: Bool? = true
    var lastBlockCause = ""
    var dropped: [UUID] = []
    var resumeAttempts: [String] = []
    var state: [UUID: String] = [:]
    let identityWorkers = OfflineQueue()
    let controlIdentityQueue = OfflineQueue()
    let testLineage = [CapturedProcessLink(identity: ProcessIdentity(pid: 42, effectiveUID: 501, startSeconds: 1, startMicroseconds: 1, executablePath: "/fixture/unclassified"), parent: 1)]

    init() { policy.accept(FilterPolicyUpdate(block: false, validUntil: LeaseClock.now + 80), at: LeaseClock.now) }
    func withState<T>(_ body: () -> T) -> T { body() }
    func resolveIdentity(_ token: Data, context: (FlowAttributionContext, Bool?)) -> (Bool?, Bool) { (true, false) }
    func decideNewFlow(_ socket: OfflineFlow, token: Data, context: FlowAttributionContext, source: Bool?, identityFailed: Bool) -> OfflineVerdict {
        policy.blocking(at: LeaseClock.now) ? .drop() : .allow()
    }
    func resumeFlow(_ socket: OfflineFlow, with verdict: OfflineVerdict) {
        let s = state[socket.identifier] ?? "missing"
        resumeAttempts.append(s)
        if s == "paused" { state[socket.identifier] = verdict == .allowed ? "allowed" : "dropped" }
    }
    func revoke(_ reason: String) {
        lastBlockCause = reason; surgeOwner = nil; leaseEpoch.invalidate(reason)
        policy.accept(FilterPolicyUpdate(block: true), at: LeaseClock.now)
        if policy.blocking(at: LeaseClock.now) { dropped += flows.withdraw() }
    }
    func active(_ id: UUID) { _ = flows.insert(id, id: id) }
    func call(_ f: OfflineFlow) -> OfflineVerdict {
        let v = slow(f)
        state[f.identifier] = v == .paused ? "paused" : v == .dropped ? "dropped" : "allowed"
        return v
    }
    func close(_ f: OfflineFlow) {
        state.removeValue(forKey: f.identifier)
        pendingIdentities.cancel(f.identifier)
        flows.closed(f.identifier)
    }

    func slow(_ socket: OfflineFlow) -> OfflineVerdict {
        let context = (FlowAttributionContext(owner: ownerUID, approved: policy.protectedBundleIDs, lifecycle: lifecycleGeneration), nil as Bool?)
        let token = Data()
        let lineage = testLineage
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
            let lineageMatches = FlowLineageConsistency.valid(lineage, self.testLineage)
            self.withState {
                guard self.pendingIdentities.finish(ticket), self.enforcing,
                      self.lifecycleGeneration == context.0.lifecycle else { return }
                let verdict: OfflineVerdict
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
}

final class RepairedFlowLifecycleTests: XCTestCase {
    func testNormalDistinctFlowsDoNotRevoke() {
        let p = OfflineProvider(); let a = OfflineFlow(); let b = OfflineFlow(); p.active(UUID())
        XCTAssertEqual(p.call(a), .paused); XCTAssertEqual(p.call(b), .paused)
        p.identityWorkers.drain()
        XCTAssertFalse(p.policy.blocking(at: LeaseClock.now))
        XCTAssertEqual(p.flows.entries.count, 1)
        XCTAssertEqual(p.resumeAttempts, ["paused", "paused"])
    }
    func testDuplicateDropsOnlyThatFlow() {
        let p = OfflineProvider(); p.active(UUID()); p.active(UUID()); let f = OfflineFlow()
        _ = p.call(f)
        XCTAssertEqual(p.call(f), .dropped)
        XCTAssertEqual(p.lastBlockCause, ""); XCTAssertEqual(p.dropped.count, 0)
        XCTAssertEqual(p.flows.entries.count, 2); XCTAssertFalse(p.policy.blocking(at: LeaseClock.now))
    }
    func testUnclassifiedDuplicateCannotRevokeOtherClients() {
        let p = OfflineProvider(); let f = OfflineFlow()
        _ = p.call(f); _ = p.call(f); _ = p.call(f)
        XCTAssertEqual(p.identityWorkers.work.count, 1)
        XCTAssertEqual(p.lastBlockCause, ""); XCTAssertEqual(p.pendingIdentities.count, 1)
    }
    func testCancelledDuplicateWorkerNeverResumes() {
        let p = OfflineProvider(); let f = OfflineFlow()
        _ = p.call(f); _ = p.call(f); p.identityWorkers.drain()
        XCTAssertTrue(p.resumeAttempts.isEmpty); XCTAssertEqual(p.pendingIdentities.count, 0)
        XCTAssertEqual(p.state[f.identifier], "dropped")
    }
    func testClosedPendingFlowNeverResumes() {
        let p = OfflineProvider(); let f = OfflineFlow()
        _ = p.call(f); p.close(f); p.identityWorkers.drain()
        XCTAssertTrue(p.resumeAttempts.isEmpty); XCTAssertEqual(p.pendingIdentities.count, 0)
    }
    func testRevokedLeaseDoesNotAllowLateWorker() {
        let p = OfflineProvider(); let f = OfflineFlow()
        _ = p.call(f); p.revoke("fixture-block"); p.identityWorkers.drain()
        XCTAssertEqual(p.state[f.identifier], "dropped")
    }
    func testResetInvalidatesLateCompletion() {
        let p = OfflineProvider(); let f = OfflineFlow()
        _ = p.call(f); p.lifecycleGeneration += 1; p.pendingIdentities.reset(); p.identityWorkers.drain()
        XCTAssertTrue(p.resumeAttempts.isEmpty)
    }
    func testOldWorkerCannotConsumeNewTicket() {
        var p = PendingFlowChecks(); let id = UUID()
        guard case .accepted(let old) = p.begin(id) else { return XCTFail() }
        p.reset()
        guard case .accepted(let new) = p.begin(id) else { return XCTFail() }
        XCTAssertFalse(p.finish(old)); XCTAssertTrue(p.contains(id)); XCTAssertTrue(p.finish(new))
    }
    func testCapacityStillFailsClosed() {
        let p = OfflineProvider(); p.pendingIdentities = PendingFlowChecks(limit: 1)
        _ = p.call(OfflineFlow())
        XCTAssertEqual(p.call(OfflineFlow()), .dropped)
        XCTAssertEqual(p.lastBlockCause, "identity-check-capacity")
        XCTAssertTrue(p.policy.blocking(at: LeaseClock.now))
    }
}
