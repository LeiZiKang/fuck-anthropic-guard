import XCTest
import AppKit

/// Hostless tests compile the same production sources without starting LiveModel or installing filters.
final class GuardStateTests: XCTestCase {
    func testPausedRestartDoesNotPretendToCheckOrAllowLaunch() {
        let now = Date()
        let state = GuardUIState.resolved(configured: true, active: false, blocking: true, safe: false, monitoring: false)
        XCTAssertEqual(state, .paused)
        let snapshot = GuardUISnapshot(state: state, configured: true, monitoring: false)
        XCTAssertFalse(ProtectedDesktopLaunch.ready(snapshot, now: now))
        XCTAssertEqual(GuardMenuIndicator.resolve(snapshot, processCount: 0, startupGrace: true), .paused)
        XCTAssertEqual(GuardMenuIndicator.resolve(snapshot, processCount: 0, startupGrace: false), .paused)
        XCTAssertTrue(snapshot.canEnable)
    }

    func testPausedWinsOverStaleSafeState() {
        for active in [false, true] {
            for blocking in [false, true] {
                for safe in [false, true] {
                    XCTAssertEqual(GuardUIState.resolved(configured: true, active: active, blocking: blocking, safe: safe, monitoring: false), .paused)
                }
            }
        }
        let snapshot = GuardUISnapshot(state: .paused, journalFresh: true, configured: true, monitoring: false, lastStatusAt: Date())
        XCTAssertFalse(ProtectedDesktopLaunch.ready(snapshot))
        XCTAssertEqual(GuardMenuIndicator.resolve(snapshot, processCount: 3, startupGrace: false), .paused)
    }

    func testResumeRequiresFreshEnforcementAndRouteProof() {
        XCTAssertEqual(GuardUIState.resolved(configured: true, active: false, blocking: true, safe: false, monitoring: true), .checking)
        XCTAssertEqual(GuardUIState.resolved(configured: true, active: true, blocking: true, safe: false, monitoring: true), .blocked)
        XCTAssertEqual(GuardUIState.resolved(configured: true, active: true, blocking: false, safe: false, monitoring: true), .checking)
        XCTAssertEqual(GuardUIState.resolved(configured: true, active: true, blocking: false, safe: true, monitoring: true), .verified)
        XCTAssertEqual(GuardUIState.resolved(configured: true, active: false, blocking: true, safe: false, monitoring: false, pending: true), .checking)
    }

    func testUnknownOrDisabledConfigurationIsNotClaimedPaused() {
        XCTAssertEqual(GuardUIState.resolved(configured: nil, active: false, blocking: true, safe: false, monitoring: false), .checking)
        XCTAssertEqual(GuardUIState.resolved(configured: false, active: true, blocking: false, safe: true, monitoring: false), .disabled)
    }

    func testPausedExplanationDoesNotPromiseAutomaticRecovery() {
        let original = L10n.language
        defer { L10n.language = original }
        for language in [AppLanguage.chinese, .english] {
            L10n.language = language
            let snapshot = GuardUISnapshot(state: .paused, reason: "stale automatic recovery text", configured: true)
            XCTAssertNotEqual(snapshot.displayedReason, snapshot.reason)
            XCTAssertTrue(snapshot.displayedReason.contains(language == .chinese ? "继续等待或重开App不会自动恢复" : "Waiting or reopening the app will not resume"))
            XCTAssertTrue(snapshot.displayedReason.contains(language == .chinese ? "尚未取得过滤器的实时执行确认" : "Live filter enforcement has not been confirmed"))
            XCTAssertTrue(GuardMenuPanel.title(for: .paused).contains(language == .chinese ? "手动恢复" : "Resume manually"))
        }
    }

    func testDockAndMenuShareSingleStateSourceAcrossTransitionsAndRecovery() {
        var clock: TimeInterval = 100
        let model = PreviewModel()
        let delegate = AppDelegate(model: model, uptime: { clock })
        _ = delegate.buildCanvasRootView()

        // 1. Ready with active clients -> green (.protected)
        model.enable()
        XCTAssertEqual(delegate.currentStatusIndicator, .protected)
        XCTAssertTrue(delegate.currentStatusIndicator?.isVerifiedGreen == true)
        XCTAssertNotNil(delegate.currentDockIconImage)

        // 2. Checking -> yellow (.checking during bounded startup grace), then red (.attention) once grace expires
        model.showChecking()
        XCTAssertEqual(delegate.currentStatusIndicator, .checking)
        XCTAssertFalse(delegate.currentStatusIndicator?.isVerifiedGreen == true)
        clock = 110
        delegate.render()
        XCTAssertEqual(delegate.currentStatusIndicator, .attention)

        // 3. Blocked -> red (.attention), not green
        model.lock()
        XCTAssertEqual(delegate.currentStatusIndicator, .attention)
        XCTAssertFalse(delegate.currentStatusIndicator?.isVerifiedGreen == true)

        // 4. Paused -> red (.paused), not green
        model.showPaused()
        XCTAssertEqual(delegate.currentStatusIndicator, .paused)
        XCTAssertFalse(delegate.currentStatusIndicator?.isVerifiedGreen == true)

        // 5. Unknown/stale enforcement -> red (.attention), even if state claims verified
        let staleVerified = GuardUISnapshot(state: .verified, journalFresh: false, configured: true, monitoring: true)
        delegate.applyStatusIndicator(GuardMenuIndicator.resolve(staleVerified, processCount: 2, startupGrace: false), snapshot: staleVerified)
        XCTAssertEqual(delegate.currentStatusIndicator, .attention)
        XCTAssertFalse(delegate.currentStatusIndicator?.isVerifiedGreen == true)

        // 6. Recovery observation -> yellow (.recovering), then full ready -> green (.protected)
        model.showRecovering()
        XCTAssertEqual(delegate.currentStatusIndicator, .recovering)
        XCTAssertFalse(delegate.currentStatusIndicator?.isVerifiedGreen == true)
        model.enable()
        XCTAssertEqual(delegate.currentStatusIndicator, .protected)
        XCTAssertTrue(delegate.currentStatusIndicator?.isVerifiedGreen == true)

        // 7. Verified with zero clients -> blue (.idle)
        model.showIdle()
        XCTAssertEqual(delegate.currentStatusIndicator, .idle)
    }

    func testDockBadgePixelsShowGreenOnlyWhenProtectionConfirmedReady() {
        func badgeRingRGB(_ indicator: GuardMenuIndicator) -> (CGFloat, CGFloat, CGFloat)? {
            let pixels = 256
            let rep = GuardDockIcon.bitmap(indicator: indicator, pixels: pixels)
            let size = CGFloat(pixels)
            let badgeDiameter = size * 0.31
            let margin = size * 0.045
            let sampleX = Int(size - margin - badgeDiameter * 0.16)
            let sampleYFromTop = (pixels - 1) - Int(margin + badgeDiameter * 0.50)
            guard let color = rep.colorAt(x: sampleX, y: sampleYFromTop)?.usingColorSpace(.sRGB) else { return nil }
            return (color.redComponent, color.greenComponent, color.blueComponent)
        }

        for indicator in GuardMenuIndicator.allCases {
            guard let (r, g, b) = badgeRingRGB(indicator) else {
                XCTFail("Could not sample rendered Dock icon pixel for \(indicator)")
                continue
            }
            let isGreenDominant = g > r + 0.15 && g > b + 0.15
            if indicator == .protected {
                XCTAssertTrue(isGreenDominant, "Protected state must render a green Dock badge, got (\(r), \(g), \(b))")
            } else {
                XCTAssertFalse(isGreenDominant, "Unconfirmed/idle/paused/blocked state \(indicator) must never render green, got (\(r), \(g), \(b))")
            }
        }
    }

    func testExistingOfflineRegressionSuite() {
        runGuardTests { message in
            XCTFail("Offline regression check failed: \(message)")
        }
    }
}
