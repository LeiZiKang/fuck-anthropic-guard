import Foundation
import AppKit
import Security

func runGuardTests(onFailure: ((String) -> Void)? = nil) {
    var count = 0
    func check(_ value: Bool, _ name: String) {
        if !value {
            if let onFailure { onFailure(name); return }
            fatalError("TEST FAILED: " + name)
        }
        count += 1
    }

    #if !CCW_PREVIEW && !CCW_RELAY
    GuardProbe.checkCallbackIsolation(check)
    #endif

    let rollingOwner = ProcessIdentity(pid: 22, effectiveUID: 501, startSeconds: 1, startMicroseconds: 0, executablePath: "/fixture/proxy")
    let rollingKey = RollingPolicyEvidence.binding(challenge: "c", scope: "s", profile: "p")
    func checkpoint(_ time: Double, _ binding: String? = nil, _ runtime: String = "rule", _ owner: ProcessIdentity? = nil) -> PolicyCheckpoint {
        PolicyCheckpoint(binding: binding ?? rollingKey, checkedAt: 1000 + time, checkedClock: time, runtime: Data(runtime.utf8), owner: owner ?? rollingOwner)
    }
    func combine(_ a: PolicyCheckpoint, _ b: PolicyCheckpoint, _ time: Double) -> LocalPolicyEvidence? {
        RollingPolicyEvidence.combine(a, b, challenge: "c", scope: "s", profile: "p", now: Date(timeIntervalSince1970: 1000 + time), clock: time)
    }
    let ab = combine(checkpoint(0), checkpoint(1), 1.3)
    check(ab?.checkedClock == 0 && ab?.expiresClock == 6, "rolling proof uses earlier observation, never completion time")
    let bc = combine(checkpoint(1), checkpoint(2), 2.3)
    check(bc?.checkedClock == 1 && bc?.expiresClock == 7, "next proof reuses an independently validated adjacent checkpoint")
    check(combine(checkpoint(0), checkpoint(0), 0.3) == nil, "one observation cannot serve as both confirmations")
    check(combine(checkpoint(0), checkpoint(1, "other"), 1.3) == nil, "scope or challenge change rejects reused baseline")
    check(combine(checkpoint(0), checkpoint(1, nil, "direct"), 1.3) == nil, "runtime change rejects rolling proof")
    let replacedOwner = ProcessIdentity(pid: 23, effectiveUID: 501, startSeconds: 1, startMicroseconds: 0, executablePath: "/fixture/proxy")
    check(combine(checkpoint(0), checkpoint(1, nil, "rule", replacedOwner), 1.3) == nil, "listener replacement rejects rolling proof")
    check(combine(checkpoint(0), checkpoint(4), 5) == nil, "original five-second audit bound is retained")
    check(combine(checkpoint(0), checkpoint(2), 1) == nil, "future observation cannot produce proof")
    check(combine(checkpoint(.nan), checkpoint(1), 1.3) == nil, "invalid clock cannot mint proof")

    let lineageIdentity = ProcessIdentity(pid: 42, effectiveUID: 501, startSeconds: 100, startMicroseconds: 1, executablePath: "/fixture/child")
    let savedLineage = [CapturedProcessLink(identity: lineageIdentity, parent: 41)]
    check(FlowLineageConsistency.valid(savedLineage, savedLineage), "unchanged kernel lineage can apply delayed attribution")
    check(!FlowLineageConsistency.valid(savedLineage, nil), "exited ancestor cannot erase protected ancestry while paused")
    check(!FlowLineageConsistency.valid(savedLineage, [CapturedProcessLink(identity: lineageIdentity, parent: 1)]), "reparenting cannot bypass delayed attribution")
    let replacement = ProcessIdentity(pid: 42, effectiveUID: 501, startSeconds: 101, startMicroseconds: 1, executablePath: "/fixture/child")
    check(!FlowLineageConsistency.valid(savedLineage, [CapturedProcessLink(identity: replacement, parent: 41)]), "PID reuse invalidates a paused identity result")
    check(!FlowLineageConsistency.valid([], []), "missing lineage never becomes verified by equality")

    var pendingChecks = PendingFlowChecks(limit: 2)
    var identities = ProtectedIdentityCache<String>(limit: 3)
    let liveToken = Data("live-generation".utf8), unknownToken = Data("unknown-generation".utf8), deadToken = Data("dead-generation".utf8)
    check(identities.insert("live-protected", for: liveToken) && identities.insert("unknown-protected", for: unknownToken) && identities.insert("retired-protected", for: deadToken), "cache initially admits verified identities")
    check(!identities.insert("new", for: Data("new".utf8)), "full cache never evicts protected identities to admit another")
    check(identities[liveToken] == "live-protected" && identities[unknownToken] == "unknown-protected", "capacity failure retains live and unknown protection")
    identities.removeConfirmedRetired([deadToken])
    check(identities.count == 2 && identities.reclaimed == 1, "confirmed retired identity releases one slot")
    identities.removeConfirmedRetired([deadToken])
    check(identities.reclaimed == 1, "repeated retirement does not inflate counters")
    check(identities.insert("new", for: Data("new".utf8)), "reclaimed capacity can be reused without a restart")
    check(identities.insert("still-protected", for: liveToken) && identities.count == 3, "known identity remains protected at full capacity")
    check(identities[Data("reused-pid-new-generation".utf8)] == nil, "a new audit-token generation does not inherit cached identity")

    var churn = ProtectedIdentityCache<String>()
    _ = churn.insert("live", for: liveToken); _ = churn.insert("unknown", for: unknownToken)
    var retiredBatch = [Data](); var churnOK = true; var peak = 0
    for i in 0..<20000 {
        let token = Data("retired-\(i)".utf8)
        churnOK = churn.insert("protected", for: token) && churnOK
        retiredBatch.append(token); peak = max(peak, churn.count)
        if retiredBatch.count == 64 { churn.removeConfirmedRetired(retiredBatch); retiredBatch = [] }
    }
    churn.removeConfirmedRetired(retiredBatch)
    check(churnOK && churn.overflows == 0 && peak <= 66, "20000 sequential identities do not exhaust the 4096-slot cache")
    check(churn.count == 2 && churn.reclaimed == 20000 && churn[liveToken] == "live" && churn[unknownToken] == "unknown", "churn reclaims only retired entries and preserves living or uncertain generations")

    let pendingA = UUID(), pendingB = UUID(), pendingC = UUID()
    guard case .accepted(let ticketA) = pendingChecks.begin(pendingA) else { fatalError("first pending flow") }
    check(pendingChecks.begin(pendingA) == .duplicate, "duplicate cancels only its pending ticket")
    guard case .accepted(let ticketB) = pendingChecks.begin(pendingB) else { fatalError("second pending flow") }
    check(pendingChecks.begin(pendingC) == .capacity, "pending work remains bounded including cancelled workers")
    check(!pendingChecks.finish(ticketA), "cancelled duplicate cannot resume")
    guard case .accepted(let ticketC) = pendingChecks.begin(pendingC) else { fatalError("released slot") }
    check(pendingChecks.finish(ticketC) && !pendingChecks.finish(ticketC), "completion is single use")
    pendingChecks.reset()
    guard case .accepted(let replacementB) = pendingChecks.begin(pendingB) else { fatalError("replacement reservation") }
    check(!pendingChecks.finish(ticketB) && pendingChecks.contains(pendingB), "old worker cannot consume new lifecycle ticket")
    check(pendingChecks.finish(replacementB), "new generation still completes")

    #if !CCW_PREVIEW
    check(LocalSurgeAuditor.readTimeout(deadline: 100, now: 90) == 3, "individual read is capped within audit budget")
    check(LocalSurgeAuditor.readTimeout(deadline: 100, now: 98.5) == 1.5, "read can use only the remaining shared budget")
    check(LocalSurgeAuditor.readTimeout(deadline: 100, now: 100) == nil, "expired audit cannot launch another read")
    check(LocalSurgeAuditor.readTimeout(deadline: .infinity, now: 1) == nil, "invalid deadline cannot create unbounded reads")
    var reads = 0
    let success = LocalSurgeAuditor.readJSON { reads += 1; return CommandResult(status: 0, output: Data("{\"mode\":\"rule\"}".utf8), diagnosticMessage: nil) }
    check(reads == 1 && success?["mode"] as? String == "rule", "successful audit read is never repeated")
    reads = 0
    let recovered = LocalSurgeAuditor.readJSON { reads += 1; return CommandResult(status: reads == 1 ? -1 : 0, output: Data("{}".utf8), diagnosticMessage: nil) }
    check(reads == 2 && recovered != nil, "one failed read can recover using fresh data")
    reads = 0
    let failed = LocalSurgeAuditor.readJSON { reads += 1; return CommandResult(status: -1, output: Data("{}".utf8), diagnosticMessage: nil) }
    check(reads == 2 && failed == nil, "persistent read failure stays denied after two attempts")
    reads = 0
    let badJSON = LocalSurgeAuditor.readJSON { reads += 1; return CommandResult(status: 0, output: Data("[]".utf8), diagnosticMessage: nil) }
    check(reads == 2 && badJSON == nil, "non-object JSON cannot become trusted evidence")
    reads = 0
    let changed = LocalSurgeAuditor.readJSON { reads += 1; return CommandResult(status: 0, output: Data("{\"mode\":\"direct\"}".utf8), diagnosticMessage: nil) }
    check(reads == 1 && changed?["mode"] as? String == "direct", "decoded unsafe mode is returned for rejection, not retried or hidden")
    #endif

    check(RunningIdentityAttribution.canRetain(signatureValid: true, runningID: "valid.app", runningTeam: "TEAM", verifiedID: "valid.app", verifiedTeam: "TEAM", enclosingID: "valid.app", enclosingTeam: "TEAM"), "matching validated running identity needs no enclosing reassignment")
    for value in [
        RunningIdentityAttribution.canRetain(signatureValid: false, runningID: "valid.app", runningTeam: "TEAM", verifiedID: "valid.app", verifiedTeam: "TEAM", enclosingID: "valid.app", enclosingTeam: "TEAM"),
        RunningIdentityAttribution.canRetain(signatureValid: true, runningID: "", runningTeam: "", verifiedID: "", verifiedTeam: "", enclosingID: "", enclosingTeam: ""),
        RunningIdentityAttribution.canRetain(signatureValid: true, runningID: "valid.app", runningTeam: "TEAM", verifiedID: nil, verifiedTeam: "TEAM", enclosingID: "valid.app", enclosingTeam: "TEAM"),
        RunningIdentityAttribution.canRetain(signatureValid: true, runningID: "valid.app", runningTeam: "TEAM", verifiedID: "changed.app", verifiedTeam: "TEAM", enclosingID: "valid.app", enclosingTeam: "TEAM"),
        RunningIdentityAttribution.canRetain(signatureValid: true, runningID: "valid.app", runningTeam: "TEAM", verifiedID: "valid.app", verifiedTeam: "CHANGED", enclosingID: "valid.app", enclosingTeam: "TEAM"),
        RunningIdentityAttribution.canRetain(signatureValid: true, runningID: "helper.app", runningTeam: "TEAM", verifiedID: "helper.app", verifiedTeam: "TEAM", enclosingID: "parent.app", enclosingTeam: "TEAM"),
        RunningIdentityAttribution.canRetain(signatureValid: true, runningID: "valid.app", runningTeam: "TEAM", verifiedID: "valid.app", verifiedTeam: "TEAM", enclosingID: "valid.app", enclosingTeam: "OTHER"),
        RunningIdentityAttribution.canRetain(signatureValid: true, runningID: "valid.app", runningTeam: "TEAM", verifiedID: "valid.app", verifiedTeam: "TEAM", enclosingID: nil, enclosingTeam: nil)
    ] { check(!value, "unverified changed missing or enclosing-only identity requires original checks") }

    #if !CCW_PREVIEW && !CCW_RELAY
    let requirementCache = SigningRequirementCache()
    let requirementFirst = requirementCache.requirement("anchor apple generic")
    let requirementSecond = requirementCache.requirement("anchor apple generic")
    if let requirementFirst, let requirementSecond { check(requirementFirst === requirementSecond, "compiled immutable requirement reused") }
    else { check(false, "valid requirement must compile") }
    check(requirementCache.requirement("not a valid requirement ???") == nil, "invalid requirement remains unavailable")
    check(requirementCache.requirement("anchor apple generic") != nil, "failed compile does not poison valid cache")
    #endif

    var journal = GuardConnectionJournal()
    for i in 1...100 { journal.append(pid: 12, client: "Claude", destination: "127.0.0.1:6154", transport: "TCP", allowed: i % 2 == 0, reason: i % 2 == 0 ? "verified-route" : "permission-unavailable", at: 1000) }
    check(journal.events.count == 80 && journal.events.first?.id == 21, "bounded journal evicts oldest")
    check(journal.allowed == 50 && journal.denied == 50, "decision totals survive ring eviction")
    journal.append(pid: 12, client: String(repeating: "x", count: 200) + "\n", destination: "a\nb", transport: "invalid", allowed: false, reason: "wrong-endpoint", at: 1001)
    check(journal.events.last!.client.count == 160 && journal.events.last!.destination == "ab", "metadata bounded and controls stripped")
    check(journal.events.last!.valid && journal.events.last!.transport == "Other", "journal wire format validates")
    let before = journal.events.count; journal.append(pid: 1, client: "x", destination: "x", transport: "TCP", allowed: true, reason: "invalid", at: 1002)
    check(journal.events.count == before && journal.allowed == 50, "invalid reason cannot invent an allowed event")
    let encodedJournal = try! JSONEncoder().encode(journal.events)
    check((try! JSONDecoder().decode([GuardConnectionEvent].self, from: encodedJournal)) == journal.events, "event IPC round trip")
    check(encodedJournal.count < 120000, "bounded journal fits status IPC budget")
    check(GuardConnectionJournal.blockCause(shouldBlock: false, validUntil: 10, now: 11, last: "network-change") == "lease-expired", "expired lease cause is distinct from previous revoke")
    check(GuardConnectionJournal.blockCause(shouldBlock: true, validUntil: nil, now: 11, last: "manual-block") == "manual-block", "manual block cause preserved")
    check(GuardConnectionJournal.blockCause(shouldBlock: true, validUntil: nil, now: 11, last: "untrusted payload") == "host-blocked", "diagnostic cause cannot carry arbitrary payload")

    let endpoint = ProxyEndpoint.parse(address: "127.0.0.1", port: "6154")!
    check(!endpoint.matches(address: "1.1.1.1", port: "443", tcp: true), "direct remote denied")
    check(!endpoint.matches(address: "127.0.0.1", port: "6152", tcp: true), "shared port denied")
    check(!endpoint.matches(address: "127.0.0.1", port: "6154", tcp: false), "UDP denied")
    check(endpoint.matches(address: "127.0.0.1", port: "6154", tcp: true), "dedicated Surge endpoint")
    check(endpoint.matches(address: "::ffff:127.0.0.1", port: "6154", tcp: true), "mapped loopback")
    for port in ["6152", "6153", "6162", "6163"] {
        var r = RouteRequirements.parse(proxyAddress: "127.0.0.1", proxyPort: port, exits: "203.0.113.10")!
        r.expectedProfileDigest = String(repeating: "a", count: 64); r.surgePolicy = "LOCKED"
        check(!r.localAuditConfigured, "shared and legacy endpoint rejected")
    }

    let source = FilterSourceIdentity(uid: 501, bundleID: "com.anthropic.claudefordesktop", official: true, infrastructure: false)
    let surge = FilterSourceIdentity(uid: 501, bundleID: "com.nssurge.surge-mac", official: false, infrastructure: true)
    check(FilterScope.classify(owner: 501, source: source, hostname: nil, approved: []) == .protectedFlow, "official process protected without domain")
    check(FilterScope.classify(owner: 501, source: surge, hostname: "api.anthropic.com", approved: []) == .outsideScope, "Surge itself never targeted")
    check(FilterScope.classify(owner: 502, source: source, hostname: nil, approved: []) == .outsideScope, "other user not touched")
    check(FilterScope.classify(owner: 501, source: nil, hostname: "api.anthropic.com", approved: []) == .unknownOwner, "unknown attribution disclosed")

    var p = FilterDecisionState(); check(p.blocking(at: 100), "startup blocks")
    p.accept(FilterPolicyUpdate(block: false, validUntil: 104), at: 100)
    check(!p.blocking(at: 103), "fresh lease")
    check(p.blocking(at: 104), "expiry blocks")
    check(p.blocking(at: 99), "clock rollback blocks")
    for expiry in [Double.nan, Double.infinity, 99, 300] {
        p.accept(FilterPolicyUpdate(block: false, validUntil: expiry), at: 100)
        check(p.blocking(at: 100), "invalid deadline")
    }

    var epoch = ProviderLeaseEpoch(); let a = UUID(); epoch.connect(a); let challenge = epoch.challenge; epoch.invalidate("network")
    check(challenge != epoch.challenge, "network invalidates proof challenge")
    check(!epoch.accepts(session: UUID(), generation: epoch.generation), "foreign controller refused")

    let certificate = String(repeating: "a", count: 64)
    let profile = """
    [General]
    http-listen = 127.0.0.1:6152, 127.0.0.1:6154
    [Proxy]
    H2 = hysteria2, <private>, <private>, password=<private>, server-cert-fingerprint-sha256=<private>
    [Proxy Group]
    LOCKED = select, H2
    [Rule]
    IN-PORT,6154,LOCKED
    PROCESS-NAME,/Applications/Xcode.app/,DIRECT
    FINAL,DIRECT
    """
    var r = RouteRequirements(proxy: endpoint, expectedExitAddresses: ["203.0.113.10"], expectedProfileDigest: PolicyEvidenceVerifier.digest(Data(profile.utf8)), surgePolicy: "LOCKED")
    check(SurgeContract.validate(profile: profile, requirements: r), "dedicated route through exactly one node")
    var scoped = r; scoped.expectedProfileDigest = SurgeContract.reviewDigest(profile)
    check(SurgeContract.validate(profile: profile, requirements: scoped), "dedicated route pin accepted")
    let ordinaryAppRule = profile.replacingOccurrences(of: "FINAL,DIRECT", with: "PROCESS-NAME,/Applications/WeChat.app/,DIRECT\nFINAL,DIRECT")
    check(SurgeContract.reviewDigest(ordinaryAppRule) == scoped.expectedProfileDigest, "ordinary app routing after dedicated rule does not invalidate Claude")
    check(SurgeContract.validate(profile: ordinaryAppRule, requirements: scoped), "unrelated direct app rule preserves dedicated contract")
    let beforeDedicated = profile.replacingOccurrences(of: "IN-PORT,6154,LOCKED", with: "PROCESS-NAME,/Applications/WeChat.app/,DIRECT\nIN-PORT,6154,LOCKED")
    check(!SurgeContract.validate(profile: beforeDedicated, requirements: scoped), "rule inserted before dedicated lock is rejected")
    let changedProxy = profile.replacingOccurrences(of: "select, H2", with: "select, DIRECT")
    check(!SurgeContract.validate(profile: changedProxy, requirements: scoped), "DIRECT target is still rejected")

    let tlsBackup = "Backup = https, 203.0.113.20, 10001, username=fixture, password=fixture, sni=proxy.example.test, skip-cert-verify=false, always-use-connect=true, test-url=http://www.gstatic.com/generate_204, test-timeout=10"
    let fallbackProfile = profile.replacingOccurrences(of: "[Proxy Group]", with: tlsBackup + "\n[Proxy Group]").replacingOccurrences(of: "select, H2", with: "fallback, H2, Backup, interval=30, evaluate-before-use=true")
    r.expectedProfileDigest = PolicyEvidenceVerifier.digest(Data(fallbackProfile.utf8))
    check(SurgeContract.validate(profile: fallbackProfile, requirements: r), "explicit TLS backup accepted without DIRECT")

    r.expectedProfileDigest = certificate
    let identity = ProcessIdentity(pid: 123, effectiveUID: 501, startSeconds: 90, startMicroseconds: 0, executablePath: "/Applications/Surge.app/Contents/MacOS/Surge")
    func proof(_ challenge: String = "c", _ expiry: Double = 105, _ owner: ProcessIdentity? = identity) -> LocalPolicyEvidence {
        LocalPolicyEvidence(challenge: challenge, scopeDigest: "scope", activeProfileDigest: certificate, checkedAt: 1000, checkedClock: 100, expiresClock: expiry, dedicatedPortVerified: true, listenerVerified: true, runtimeStable: true, surgeOwner: owner)
    }
    func valid(_ value: LocalPolicyEvidence?, _ time: Double = 101) -> Bool {
        PolicyEvidenceVerifier.valid(value, challenge: "c", scope: "scope", profileDigest: certificate, now: Date(timeIntervalSince1970: 1001), uptime: time)
    }
    check(valid(proof()), "bounded identity proof")
    check(!valid(proof("wrong")), "replay nonce")
    check(!valid(proof("c", 105, nil)), "missing listener proof")
    check(!valid(proof(), 106), "stale proof")

    var nodes = [Int32: AncestryNode]()
    nodes[5] = AncestryNode(pid: 5, parent: 4, uid: 501, startedBefore: 10, startedAfter: 10, officialSignature: false)
    nodes[4] = AncestryNode(pid: 4, parent: 1, uid: 501, startedBefore: 9, startedAfter: 9, officialSignature: true)
    check(VerifiedAncestry.containsOfficialParent(of: 5, uid: 501, read: { nodes[$0] }), "verified child")
    nodes[4] = AncestryNode(pid: 4, parent: 1, uid: 501, startedBefore: 9, startedAfter: 11, officialSignature: true)
    check(!VerifiedAncestry.containsOfficialParent(of: 5, uid: 501, read: { nodes[$0] }), "PID reuse refused")

    var sequence = PolicySequenceGate()
    check(sequence.accept(1) && !sequence.accept(1) && !sequence.accept(nil) && sequence.accept(3) && !sequence.accept(2), "policy sequence gate strictly monotonic")

    let extraProxyProfile = profile.replacingOccurrences(of: "[Proxy Group]", with: "Other = https, 198.51.100.2, 443, username=u, password=p\n[Proxy Group]")
    let extraDigest = SurgeContract.reviewDigest(extraProxyProfile)
    check(SurgeContract.diagnose(profile: extraProxyProfile, requirements: scoped) == .profileDigestChanged(actualDigest: extraDigest), "valid Surge edit outside rules reports digest change")
    check(!SurgeContract.diagnose(profile: profile + "\n[Module]\nM = true", requirements: scoped).isStructurallyValid, "unsupported module section rejected for hot reload")
    check(SurgeContract.secondaryLoopbackHTTPListener(profile: profile, dedicated: endpoint) == ProxyEndpoint.parse(address: "127.0.0.1", port: "6152"), "secondary Surge loopback HTTP listener detected")

    let desktopSource = FilterSourceIdentity(uid: 501, bundleID: "com.anthropic.claudefordesktop", official: true, infrastructure: false, verifiedAnthropicDesktop: true)
    let spoofedChild = FilterSourceIdentity(uid: 501, bundleID: "com.anthropic.claudefordesktop", official: true, infrastructure: false, verifiedAnthropicDesktop: false)
    let cliSource = FilterSourceIdentity(uid: 501, bundleID: "com.anthropic.claude-code", official: true, infrastructure: false)
    let sharedProxy = ProxyEndpoint.parse(address: "127.0.0.1", port: "6152")!
    check(DesktopSelfUpdatePolicy.allowFlow(mainBlocking: false, windowUntil: 200, now: 100, source: desktopSource, tcp: true, remoteAddress: "127.0.0.1", remotePort: "6152", remoteHostname: nil, verifiedSystemProxy: sharedProxy), "desktop update window allows verified Surge system proxy")
    check(DesktopSelfUpdatePolicy.allowFlow(mainBlocking: false, windowUntil: 200, now: 100, source: desktopSource, tcp: true, remoteAddress: "104.18.1.1", remotePort: "443", remoteHostname: "downloads.claude.ai", verifiedSystemProxy: nil), "desktop update window allows official download host")
    check(!DesktopSelfUpdatePolicy.allowFlow(mainBlocking: false, windowUntil: 200, now: 100, source: spoofedChild, tcp: true, remoteAddress: "127.0.0.1", remotePort: "6152", remoteHostname: nil, verifiedSystemProxy: sharedProxy), "non-Anthropic descendant cannot spoof desktop update window")
    check(!DesktopSelfUpdatePolicy.allowFlow(mainBlocking: true, windowUntil: 200, now: 100, source: desktopSource, tcp: true, remoteAddress: "127.0.0.1", remotePort: "6152", remoteHostname: nil, verifiedSystemProxy: sharedProxy), "main block always overrides desktop update window")
    check(!DesktopSelfUpdatePolicy.allowFlow(mainBlocking: false, windowUntil: 200, now: 100, source: cliSource, tcp: true, remoteAddress: "127.0.0.1", remotePort: "6152", remoteHostname: nil, verifiedSystemProxy: sharedProxy), "CLI never inherits desktop update window")
    check(!DesktopSelfUpdatePolicy.allowFlow(mainBlocking: false, windowUntil: 200, now: 100, source: desktopSource, tcp: true, remoteAddress: "104.18.1.1", remotePort: "443", remoteHostname: "claude.ai", verifiedSystemProxy: nil), "claude.ai never allowed directly during desktop update window")

    count += runGuardUITests(check)

    #if !CCW_PREVIEW
    for app in ["fuck-anthropic guard.app", "fuck-anthropic guard Preview.app"] {
        let guardIdentity = ProcessIdentity(pid: 999999, effectiveUID: 501, startSeconds: 1, startMicroseconds: 0, executablePath: "/Applications/" + app + "/Contents/MacOS/example")
        check(ProcessInventory.isProtected(guardIdentity), "renamed guard instances never become quit targets")
    }
    #endif
    print("GUARD_TEST_OK: \(count) offline checks; no real processes signalled or network changed")
}
