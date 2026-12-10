import XCTest
import AppKit

final class ControlledHotReloadTests: XCTestCase {
    private func sampleProfile(extraProxy: String = "", extraSection: String = "") -> String {
        var text = """
        [General]
        http-listen = 127.0.0.1:6152, 127.0.0.1:6154

        [Proxy]
        HY2 = hysteria2, 203.0.113.10, 443, password=secret, sni=example.com
        """
        if !extraProxy.isEmpty { text += "\n" + extraProxy }
        text += """

        [Proxy Group]
        CLAUDE-LOCKED = select, HY2

        [Rule]
        IN-PORT,6154,CLAUDE-LOCKED
        FINAL,DIRECT
        """
        if !extraSection.isEmpty { text += "\n\n" + extraSection }
        return text
    }

    private func sampleRequirements(for profile: String) -> RouteRequirements {
        var req = RouteRequirements.parse(proxyAddress: "127.0.0.1", proxyPort: "6154", exits: "203.0.113.10")!
        req.surgePolicy = "CLAUDE-LOCKED"
        req.expectedProfileDigest = SurgeContract.reviewDigest(profile)
        return req
    }

    func testSurgeContractDiagnosisDistinguishesDigestDriftFromUnsafeViolations() {
        let baseProfile = sampleProfile()
        let req = sampleRequirements(for: baseProfile)
        XCTAssertEqual(SurgeContract.diagnose(profile: baseProfile, requirements: req), .valid)

        let updatedProfile = sampleProfile(extraProxy: "OtherNode = https, 198.51.100.5, 443, username=u, password=p")
        let updatedDigest = SurgeContract.reviewDigest(updatedProfile)
        XCTAssertNotEqual(updatedDigest, req.expectedProfileDigest)
        let driftDiagnosis = SurgeContract.diagnose(profile: updatedProfile, requirements: req)
        XCTAssertEqual(driftDiagnosis, .profileDigestChanged(actualDigest: updatedDigest))
        XCTAssertTrue(driftDiagnosis.isStructurallyValid)
        XCTAssertFalse(SurgeContract.validate(profile: updatedProfile, requirements: req))

        let moduleProfile = sampleProfile(extraSection: "[Module]\nMyMod = true")
        let moduleDiagnosis = SurgeContract.diagnose(profile: moduleProfile, requirements: req)
        XCTAssertEqual(moduleDiagnosis, .contractInvalid(reason: "unsupported-section"))
        XCTAssertFalse(moduleDiagnosis.isStructurallyValid)

        let secondary = SurgeContract.secondaryLoopbackHTTPListener(profile: baseProfile, dedicated: req.proxy!)
        XCTAssertEqual(secondary, ProxyEndpoint.parse(address: "127.0.0.1", port: "6152", kind: "http"))
    }

    func testBindingReloadEvaluatorEnforcesCASAndSessionBinding() {
        let proxy = ProxyEndpoint.parse(address: "127.0.0.1", port: "6154", kind: "http")!
        let oldDigest = String(repeating: "a", count: 64)
        let newDigest = String(repeating: "b", count: 64)
        let session = UUID()
        let bootID = "boot-1"
        let exits = ["203.0.113.10"]
        let scope = PolicyEvidenceVerifier.scope(proxy: proxy, bundles: [], exits: exits)

        let validUpdate = FilterBindingUpdate(
            protocolVersion: 2, sequence: 7, providerGeneration: 3, bootID: bootID,
            controlSessionID: session.uuidString, previousProfileDigest: oldDigest,
            expectedProfileDigest: newDigest, expectedExits: exits, scopeDigest: scope
        )
        XCTAssertEqual(
            BindingReloadEvaluator.validateReload(validUpdate, currentDigest: oldDigest, proxy: proxy,
                approvedBundles: [], expectedSession: session, expectedBootID: bootID, expectedGeneration: 3),
            scope
        )

        // Compare-and-swap mismatch must reject
        XCTAssertNil(
            BindingReloadEvaluator.validateReload(validUpdate, currentDigest: String(repeating: "c", count: 64), proxy: proxy,
                approvedBundles: [], expectedSession: session, expectedBootID: bootID, expectedGeneration: 3)
        )
        // Session, bootID, or generation mismatch must reject
        XCTAssertNil(
            BindingReloadEvaluator.validateReload(validUpdate, currentDigest: oldDigest, proxy: proxy,
                approvedBundles: [], expectedSession: UUID(), expectedBootID: bootID, expectedGeneration: 3)
        )
        XCTAssertNil(
            BindingReloadEvaluator.validateReload(validUpdate, currentDigest: oldDigest, proxy: proxy,
                approvedBundles: [], expectedSession: session, expectedBootID: "other-boot", expectedGeneration: 3)
        )
        XCTAssertNil(
            BindingReloadEvaluator.validateReload(validUpdate, currentDigest: oldDigest, proxy: proxy,
                approvedBundles: [], expectedSession: session, expectedBootID: bootID, expectedGeneration: 4)
        )
        // Malformed digest or tampered scope must reject
        let badDigest = FilterBindingUpdate(
            protocolVersion: 2, sequence: 8, providerGeneration: 3, bootID: bootID,
            controlSessionID: session.uuidString, previousProfileDigest: oldDigest,
            expectedProfileDigest: "not-hex", expectedExits: exits, scopeDigest: scope
        )
        XCTAssertNil(
            BindingReloadEvaluator.validateReload(badDigest, currentDigest: oldDigest, proxy: proxy,
                approvedBundles: [], expectedSession: session, expectedBootID: bootID, expectedGeneration: 3)
        )
        let badScope = FilterBindingUpdate(
            protocolVersion: 2, sequence: 9, providerGeneration: 3, bootID: bootID,
            controlSessionID: session.uuidString, previousProfileDigest: oldDigest,
            expectedProfileDigest: newDigest, expectedExits: exits, scopeDigest: String(repeating: "f", count: 64)
        )
        XCTAssertNil(
            BindingReloadEvaluator.validateReload(badScope, currentDigest: oldDigest, proxy: proxy,
                approvedBundles: [], expectedSession: session, expectedBootID: bootID, expectedGeneration: 3)
        )
    }

    func testHotReloadCoordinatorHandlesCommitConcurrentDriftDisconnectRollbackAndMismatch() {
        let profileA = sampleProfile()
        let profileB = sampleProfile(extraProxy: "Extra = https, 198.51.100.8, 443, username=u, password=p")
        let reqA = sampleRequirements(for: profileA)
        let digestB = SurgeContract.reviewDigest(profileB)
        let proposal = HotReloadProposal(
            previousDigest: reqA.expectedProfileDigest,
            candidateDigest: digestB,
            endpoint: reqA.proxy!,
            surgePolicy: reqA.surgePolicy,
            expectedExitAddresses: reqA.expectedExitAddresses,
            sectionLineCounts: SurgeContract.sectionSummary(profileB),
            providerGeneration: 2,
            bootID: "boot-1",
            controlSessionID: "sess-1",
            capturedAt: Date()
        )

        // 1. Happy path: review -> commit -> preferencesSaved -> providerAccepted
        var coordinator = HotReloadCoordinator()
        XCTAssertTrue(coordinator.beginReview(proposal))
        XCTAssertTrue(coordinator.beginCommit(previous: reqA, proposal: proposal, freshDigest: digestB,
            active: true, currentBootID: "boot-1", currentSessionID: "sess-1", currentGeneration: 2))
        XCTAssertTrue(coordinator.isBusy)
        XCTAssertEqual(coordinator.preferencesSaved(), proposal)
        let committed = coordinator.providerAccepted()
        XCTAssertEqual(committed?.expectedProfileDigest, digestB)
        XCTAssertEqual(coordinator.state, .idle)

        // 2. Concurrent Surge edit during review cancels commit cleanly
        XCTAssertTrue(coordinator.beginReview(proposal))
        XCTAssertFalse(coordinator.beginCommit(previous: reqA, proposal: proposal, freshDigest: String(repeating: "9", count: 64),
            active: true, currentBootID: "boot-1", currentSessionID: "sess-1", currentGeneration: 2))
        XCTAssertEqual(coordinator.state, .idle)

        // 3. Control channel loss or unknown state cancels commit
        XCTAssertTrue(coordinator.beginReview(proposal))
        XCTAssertFalse(coordinator.beginCommit(previous: reqA, proposal: proposal, freshDigest: digestB,
            active: false, currentBootID: "boot-1", currentSessionID: "sess-1", currentGeneration: 2))
        XCTAssertEqual(coordinator.state, .idle)

        // 4. Provider rejection or XPC disconnect triggers rollback to previous binding
        XCTAssertTrue(coordinator.beginReview(proposal))
        XCTAssertTrue(coordinator.beginCommit(previous: reqA, proposal: proposal, freshDigest: digestB,
            active: true, currentBootID: "boot-1", currentSessionID: "sess-1", currentGeneration: 2))
        XCTAssertNotNil(coordinator.preferencesSaved())
        let rolledBack = coordinator.providerFailed(reason: "control-lost")
        XCTAssertEqual(rolledBack, reqA)
        XCTAssertTrue(coordinator.isBusy)
        coordinator.finishRollback()
        XCTAssertEqual(coordinator.state, .idle)

        // 5. Split-brain after crash/restart detected as binding mismatch (fail-closed)
        XCTAssertTrue(HotReloadCoordinator.hasBindingMismatch(configured: true, active: true, hostDigest: reqA.expectedProfileDigest, providerDigest: digestB))
        XCTAssertFalse(HotReloadCoordinator.hasBindingMismatch(configured: true, active: true, hostDigest: digestB, providerDigest: digestB))
        XCTAssertFalse(HotReloadCoordinator.hasBindingMismatch(configured: true, active: false, hostDigest: reqA.expectedProfileDigest, providerDigest: digestB))
    }

    func testDesktopSelfUpdatePolicyStrictlyScopesClientsDestinationsAndExpiry() {
        let desktop = FilterSourceIdentity(uid: 501, bundleID: "com.anthropic.claudefordesktop", official: true, infrastructure: false, verifiedAnthropicDesktop: true)
        let spoofedDescendant = FilterSourceIdentity(uid: 501, bundleID: "com.anthropic.claudefordesktop", official: true, infrastructure: false, verifiedAnthropicDesktop: false)
        let cli = FilterSourceIdentity(uid: 501, bundleID: "com.anthropic.claude-code", official: true, infrastructure: false)
        let unknown = FilterSourceIdentity(uid: 501, bundleID: "", official: true, infrastructure: false)
        let systemProxy = ProxyEndpoint.parse(address: "127.0.0.1", port: "6152", kind: "http")!
        let now: TimeInterval = 1000
        let validUntil = now + 600

        // Allowed: official Claude Desktop to verified Surge secondary loopback HTTP proxy while main lease healthy
        XCTAssertTrue(DesktopSelfUpdatePolicy.allowFlow(
            mainBlocking: false, windowUntil: validUntil, now: now, source: desktop,
            tcp: true, remoteAddress: "127.0.0.1", remotePort: "6152", remoteHostname: nil, verifiedSystemProxy: systemProxy
        ))
        // Allowed: official Claude Desktop TCP:443 to official update download host
        XCTAssertTrue(DesktopSelfUpdatePolicy.allowFlow(
            mainBlocking: false, windowUntil: validUntil, now: now, source: desktop,
            tcp: true, remoteAddress: "104.18.1.2", remotePort: "443", remoteHostname: "downloads.claude.ai", verifiedSystemProxy: nil
        ))
        XCTAssertTrue(DesktopSelfUpdatePolicy.allowFlow(
            mainBlocking: false, windowUntil: validUntil, now: now, source: desktop,
            tcp: true, remoteAddress: "104.18.1.2", remotePort: "443", remoteHostname: "releases.claude.com.", verifiedSystemProxy: nil
        ))

        // Denied: main Guard blocking ALWAYS wins (fail-closed)
        XCTAssertFalse(DesktopSelfUpdatePolicy.allowFlow(
            mainBlocking: true, windowUntil: validUntil, now: now, source: desktop,
            tcp: true, remoteAddress: "127.0.0.1", remotePort: "6152", remoteHostname: nil, verifiedSystemProxy: systemProxy
        ))
        // Denied: expired or over-max (>15 min) window
        XCTAssertFalse(DesktopSelfUpdatePolicy.allowFlow(
            mainBlocking: false, windowUntil: now - 1, now: now, source: desktop,
            tcp: true, remoteAddress: "127.0.0.1", remotePort: "6152", remoteHostname: nil, verifiedSystemProxy: systemProxy
        ))
        XCTAssertNil(DesktopSelfUpdatePolicy.clampedDeadline(requested: now + 3600, now: now))
        // Denied: non-Anthropic descendant spoofing com.anthropic.claudefordesktop must NEVER pass
        XCTAssertFalse(DesktopSelfUpdatePolicy.allowFlow(
            mainBlocking: false, windowUntil: validUntil, now: now, source: spoofedDescendant,
            tcp: true, remoteAddress: "127.0.0.1", remotePort: "6152", remoteHostname: nil, verifiedSystemProxy: systemProxy
        ))
        // Denied: Claude Code CLI or unknown identity must NEVER use desktop update window
        XCTAssertFalse(DesktopSelfUpdatePolicy.allowFlow(
            mainBlocking: false, windowUntil: validUntil, now: now, source: cli,
            tcp: true, remoteAddress: "127.0.0.1", remotePort: "6152", remoteHostname: nil, verifiedSystemProxy: systemProxy
        ))
        XCTAssertFalse(DesktopSelfUpdatePolicy.allowFlow(
            mainBlocking: false, windowUntil: validUntil, now: now, source: unknown,
            tcp: true, remoteAddress: "104.18.1.2", remotePort: "443", remoteHostname: "downloads.claude.ai", verifiedSystemProxy: nil
        ))
        // Denied: UDP/QUIC, non-443, and non-update domains (claude.ai / api.anthropic.com)
        XCTAssertFalse(DesktopSelfUpdatePolicy.allowFlow(
            mainBlocking: false, windowUntil: validUntil, now: now, source: desktop,
            tcp: false, remoteAddress: "104.18.1.2", remotePort: "443", remoteHostname: "downloads.claude.ai", verifiedSystemProxy: systemProxy
        ))
        XCTAssertFalse(DesktopSelfUpdatePolicy.allowFlow(
            mainBlocking: false, windowUntil: validUntil, now: now, source: desktop,
            tcp: true, remoteAddress: "104.18.1.2", remotePort: "80", remoteHostname: "downloads.claude.ai", verifiedSystemProxy: nil
        ))
        XCTAssertFalse(DesktopSelfUpdatePolicy.allowFlow(
            mainBlocking: false, windowUntil: validUntil, now: now, source: desktop,
            tcp: true, remoteAddress: "104.18.1.2", remotePort: "443", remoteHostname: "claude.ai", verifiedSystemProxy: nil
        ))
        XCTAssertFalse(DesktopSelfUpdatePolicy.allowFlow(
            mainBlocking: false, windowUntil: validUntil, now: now, source: desktop,
            tcp: true, remoteAddress: "104.18.1.2", remotePort: "443", remoteHostname: "api.anthropic.com", verifiedSystemProxy: nil
        ))

        // ShipIt identity & process protection checks
        XCTAssertTrue(DesktopSelfUpdatePolicy.isVerifiedShipIt(signingID: "ShipIt", team: "Q6L2SF6YDW", signatureValid: true))
        XCTAssertFalse(DesktopSelfUpdatePolicy.isVerifiedShipIt(signingID: "ShipIt", team: "OTHER", signatureValid: true))
        let shipItProc = ProcessIdentity(pid: 888, effectiveUID: 501, startSeconds: 10, startMicroseconds: 0,
            executablePath: "/Applications/Claude.app/Contents/Frameworks/Squirrel.framework/Versions/A/Resources/ShipIt")
        XCTAssertTrue(ProcessInventory.isProtected(shipItProc))

        // Version tracker detects upgrade cleanly without NSBundle caching
        var tracker = DesktopUpdateTracker()
        tracker.begin(currentVersion: "1.2.0 100")
        XCTAssertFalse(tracker.observe(currentVersion: "1.2.0 100"))
        XCTAssertTrue(tracker.observe(currentVersion: "1.3.0 105"))
        XCTAssertEqual(tracker.detectedNewVersion, "1.3.0 105")

        let tempRoot = FileManager.default.temporaryDirectory.appendingPathComponent("guard-desktop-version-test-\(UUID().uuidString)")
        let contentsDir = tempRoot.appendingPathComponent("Contents")
        try? FileManager.default.createDirectory(at: contentsDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tempRoot) }
        let plistURL = contentsDir.appendingPathComponent("Info.plist")
        let v1 = try! PropertyListSerialization.data(fromPropertyList: ["CFBundleShortVersionString": "1.2.0", "CFBundleVersion": "100"], format: .xml, options: 0)
        try! v1.write(to: plistURL)
        XCTAssertEqual(DesktopUpdateTracker.installedDesktopVersion(at: tempRoot), "1.2.0 100")
        let v2 = try! PropertyListSerialization.data(fromPropertyList: ["CFBundleShortVersionString": "1.3.0", "CFBundleVersion": "105"], format: .xml, options: 0)
        try! v2.write(to: plistURL)
        XCTAssertEqual(DesktopUpdateTracker.installedDesktopVersion(at: tempRoot), "1.3.0 105")
    }

    func testUIHotReloadAndUpdateWindowStatesStayHonest() {
        let model = PreviewModel()
        let delegate = AppDelegate(model: model, uptime: { 100 })
        _ = delegate.buildCanvasRootView()

        // Hot-reload ready state is STILL blocked (red indicator, never green) and surfaces hotReloadButton
        model.showHotReloadReady()
        XCTAssertEqual(delegate.currentStatusIndicator, .attention)
        XCTAssertFalse(delegate.currentStatusIndicator?.isVerifiedGreen == true)
        XCTAssertFalse(delegate.hotReloadButton.isHidden)
        XCTAssertTrue(delegate.hotReloadButton.isEnabled)
        XCTAssertFalse(delegate.launchButton.isEnabled)

        // Active desktop update window displays amber banner and countdown, and clears on stop
        model.showDesktopUpdateWindow(remaining: 842)
        XCTAssertEqual(delegate.currentStatusIndicator, .protected)
        XCTAssertFalse(delegate.updateBannerCard.isHidden)
        XCTAssertTrue(delegate.updateBannerLabel.stringValue.contains("14:02"))
        model.stopDesktopUpdateWindow()
        XCTAssertTrue(delegate.updateBannerCard.isHidden)
    }
}
