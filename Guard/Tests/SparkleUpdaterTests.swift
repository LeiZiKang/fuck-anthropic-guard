import XCTest
import AppKit

final class SparkleUpdaterTests: XCTestCase {
    func testGuardUpdatePolicyEnforcesHTTPSValid32ByteKeyAndManualInstall() {
        let validKey = Data(repeating: 0x2A, count: 32).base64EncodedString()
        let shortKey = Data(repeating: 0x2A, count: 16).base64EncodedString()

        XCTAssertTrue(GuardUpdatePolicy.isValidFeedURL(GuardUpdatePolicy.feedURLString))
        XCTAssertFalse(GuardUpdatePolicy.isValidFeedURL("http://example.com/appcast.xml"))
        XCTAssertFalse(GuardUpdatePolicy.isValidFeedURL(""))
        XCTAssertTrue(GuardUpdatePolicy.isValidPublicEDKey(validKey))
        XCTAssertFalse(GuardUpdatePolicy.isValidPublicEDKey(shortKey))
        XCTAssertFalse(GuardUpdatePolicy.isValidPublicEDKey("not-base64!!!"))

        let validInfo: [String: Any] = [
            "SUFeedURL": GuardUpdatePolicy.feedURLString,
            "SUPublicEDKey": validKey,
            "SUEnableAutomaticChecks": true,
            "SUAutomaticallyUpdate": false,
            "SUAllowsAutomaticUpdates": false
        ]
        XCTAssertTrue(GuardUpdatePolicy.validateBundleConfiguration(validInfo))

        var silentInstall = validInfo
        silentInstall["SUAutomaticallyUpdate"] = true
        XCTAssertFalse(GuardUpdatePolicy.validateBundleConfiguration(silentInstall),
                       "Silent background auto-install must be rejected for a System Extension firewall")

        var missingAutoKey = validInfo
        missingAutoKey.removeValue(forKey: "SUAutomaticallyUpdate")
        XCTAssertFalse(GuardUpdatePolicy.validateBundleConfiguration(missingAutoKey))

        var stringAutoKey = validInfo
        stringAutoKey["SUAutomaticallyUpdate"] = "NO"
        XCTAssertFalse(GuardUpdatePolicy.validateBundleConfiguration(stringAutoKey))

        var allowsAutoCheckbox = validInfo
        allowsAutoCheckbox["SUAllowsAutomaticUpdates"] = true
        XCTAssertFalse(GuardUpdatePolicy.validateBundleConfiguration(allowsAutoCheckbox),
                       "Sparkle dialog must not offer automatic background install opt-in")

        var missingAllowsAuto = validInfo
        missingAllowsAuto.removeValue(forKey: "SUAllowsAutomaticUpdates")
        XCTAssertFalse(GuardUpdatePolicy.validateBundleConfiguration(missingAllowsAuto))

        var insecureFeed = validInfo
        insecureFeed["SUFeedURL"] = "http://github.com/appcast.xml"
        XCTAssertFalse(GuardUpdatePolicy.validateBundleConfiguration(insecureFeed))
    }

    func testSparkleRelaunchWithdrawsLeasesAndResetsIfCycleAborts() {
        XCTAssertNil(GuardUpdatePolicy.terminationReply(isPreview: false, installingSparkleUpdate: false))
        XCTAssertEqual(GuardUpdatePolicy.terminationReply(isPreview: true, installingSparkleUpdate: false), .terminateNow)
        XCTAssertEqual(GuardUpdatePolicy.terminationReply(isPreview: false, installingSparkleUpdate: true), .terminateNow)

        let model = PreviewModel()
        let delegate = AppDelegate(model: model, uptime: { 100 })
        _ = delegate.buildCanvasRootView()
        XCTAssertFalse(delegate.installingSparkleUpdate)

        delegate.updater.onWillRelaunchForUpdate?()
        XCTAssertTrue(delegate.installingSparkleUpdate)
        XCTAssertEqual(GuardUpdatePolicy.terminationReply(isPreview: false, installingSparkleUpdate: delegate.installingSparkleUpdate), .terminateNow)

        delegate.updater.onUpdateCycleFinished?()
        XCTAssertFalse(delegate.installingSparkleUpdate)
        XCTAssertNil(GuardUpdatePolicy.terminationReply(isPreview: false, installingSparkleUpdate: delegate.installingSparkleUpdate))
    }

    func testSettingsDiagnosticsDisplaysSparkleControlsInPreview() {
        let model = PreviewModel()
        let delegate = AppDelegate(model: model, uptime: { 100 })
        delegate.selectedPanel = 3
        _ = delegate.buildCanvasRootView()

        guard let settings = delegate.settingsView else {
            XCTFail("Settings diagnostics view should be built"); return
        }
        XCTAssertEqual(settings.autoUpdateToggle.state, .on)
        XCTAssertTrue(settings.autoUpdateToggle.isEnabled)
        XCTAssertTrue(settings.updateCheckButton.isEnabled)
        XCTAssertFalse(settings.updateStatusLabel.stringValue.isEmpty)

        delegate.updater.setAutomaticallyChecks(false)
        XCTAssertEqual(settings.autoUpdateToggle.state, .off)
    }
}
