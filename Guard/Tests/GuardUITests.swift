import Foundation
import AppKit

func runGuardUITests(_ check: (Bool, String) -> Void) -> Int {
    let startChecks = 0
    var localCount = startChecks
    func verify(_ value: Bool, _ name: String) {
        check(value, name)
        localCount += 1
    }

    var loginState = GuardLoginItem.State.off
    var loginWrites = 0
    var loginFail = false
    let login = GuardLoginItem(read: { loginState }, write: { enabled in
        loginWrites += 1
        if loginFail { throw NSError(domain: "LoginItemTest", code: 1) }
        loginState = enabled ? .approval : .off
    })
    verify(loginWrites == 0, "reading login state never registers automatically")
    login.setEnabled(true)
    verify(login.state == .approval, "registration pending approval never claims enabled")
    loginState = .enabled; login.refresh()
    verify(login.state == .enabled, "system approval is reflected on refresh")
    login.setEnabled(false)
    verify(login.state == .off, "disabling unregisters the login item")
    loginFail = true; login.setEnabled(true)
    verify(login.state == .off && login.errorMessage != nil, "registration failure preserves actual system state")
    loginState = .preview; let writesBeforePreview = loginWrites; login.setEnabled(true)
    verify(loginWrites == writesBeforePreview, "preview cannot write login registration")
    loginState = .unavailable; login.setEnabled(true)
    verify(loginWrites == writesBeforePreview, "unknown login state cannot mutate registration")
    #if CCW_PREVIEW
    verify(GuardLoginItem.system().state == .preview, "preview build uses isolated login backend")
    #endif

    var sample = GuardConnectionJournal()
    sample.append(pid: 7, client: "com.apple.python3", destination: "127.0.0.1:6154", transport: "TCP", allowed: true, reason: "verified-route", at: 100)
    sample.append(pid: 8, client: "com.anthropic.claude-code", destination: "127.0.0.1:8770", transport: "TCP", allowed: false, reason: "permission-withdrawn", cause: "manual-block", at: 101)
    verify(GuardEventQuery.apply(sample.events, filter: 1, query: "", key: "time", ascending: false).map(\.pid) == [7], "allow filter excludes denied")
    verify(GuardEventQuery.apply(sample.events, filter: 0, query: "PYTHON", key: "time", ascending: false).map(\.pid) == [7], "case-insensitive identity search")
    verify(GuardEventQuery.apply(sample.events, filter: 0, query: "8770", key: "time", ascending: false).map(\.pid) == [8], "endpoint search")
    verify(GuardEventQuery.apply(sample.events, filter: 0, query: "", key: "time", ascending: true).map(\.pid) == [7, 8], "time sort ascending")
    verify(GuardEventQuery.apply(sample.events, filter: 0, query: "", key: "time", ascending: false).map(\.pid) == [8, 7], "time sort descending")
    verify(GuardEventQuery.apply(sample.events, filter: 2, query: "python", key: "time", ascending: false).isEmpty, "search and decision filter compose")

    let disabledUI = GuardUISnapshot(state: .disabled, configured: false)
    let readyUI = GuardUISnapshot(state: .verified, configured: true, monitoring: true)
    let unknownUI = GuardUISnapshot(state: .checking, configured: nil)
    verify(disabledUI.canEdit && disabledUI.canEnable, "disabled known configuration offers setup")
    verify(!readyUI.canEdit && !readyUI.canEnable, "ready configuration is read-only without redundant enable")
    verify(!unknownUI.canEdit && !unknownUI.canEnable, "unknown configuration cannot be edited or activated blindly")
    verify(!GuardUISnapshot(state: .disabled, configured: false, pending: true).canEdit, "pending operation disables edits")

    for badPort in ["abc", "", "0", "65536", "-1", "+6154", "61.54"] {
        if case .failure(.port) = EndpointFormInput.validate(port: badPort, exits: "203.0.113.10", policy: "LOCKED") { verify(true, "invalid port classified") }
        else { verify(false, "invalid port rejected") }
    }
    for reserved in ["6152", "6153", "6162", "6163"] {
        if case .failure(.reservedPort) = EndpointFormInput.validate(port: reserved, exits: "203.0.113.10", policy: "LOCKED") { verify(true, "reserved ingress explained") }
        else { verify(false, "reserved ingress rejected") }
    }
    for badIP in ["", "example.com", "999.2.3.4", "203.0.113.10, bad"] {
        if case .failure(.exits) = EndpointFormInput.validate(port: "6154", exits: badIP, policy: "LOCKED") { verify(true, "invalid egress classified") }
        else { verify(false, "invalid egress rejected") }
    }
    for badPolicy in ["", "DIRECT", "proxy", "REJECT", "A,B", "A\nB"] {
        if case .failure(.policy) = EndpointFormInput.validate(port: "6154", exits: "203.0.113.10", policy: badPolicy) { verify(true, "invalid policy classified") }
        else { verify(false, "invalid policy rejected") }
    }
    let validInput = try! EndpointFormInput.validate(port: " 6154 ", exits: "203.0.113.10, 2001:db8::1", policy: " LOCKED ").get()
    verify(validInput.proxy?.port == 6154 && validInput.surgePolicy == "LOCKED" && validInput.expectedExitAddresses.count == 2 && validInput.localAuditConfigured, "valid form preserves multiple exits and trims input")

    verify(!GuardPresentation.isSafe(monitoring: true, routeMatched: false, probeFresh: true, active: true, blocking: false), "local revoke clears old green before provider ack")
    verify(!GuardPresentation.isSafe(monitoring: true, routeMatched: true, probeFresh: false, active: true, blocking: false), "stale probe cannot remain green")
    verify(GuardPresentation.isSafe(monitoring: true, routeMatched: true, probeFresh: true, active: true, blocking: false), "fresh confirmed path can be green")

    let readyMenu = GuardUISnapshot(state: .verified, journalFresh: true)
    verify(GuardMenuIndicator.resolve(readyMenu, processCount: 0, startupGrace: false) == .idle, "idle is blue only with confirmed protection")
    verify(GuardMenuIndicator.resolve(readyMenu, processCount: 2, startupGrace: false) == .protected, "running clients with confirmed protection are green")
    verify(GuardMenuIndicator.resolve(GuardUISnapshot(), processCount: 2, startupGrace: true) == .checking, "bounded initial check is yellow")
    verify(GuardMenuIndicator.resolve(GuardUISnapshot(), processCount: 0, startupGrace: false) == .attention, "initial timeout is red even without clients")
    verify(GuardMenuIndicator.resolve(GuardUISnapshot(state: .blocked), processCount: 0, startupGrace: true) == .attention, "blocked overrides idle and startup grace")
    verify(GuardMenuIndicator.resolve(GuardUISnapshot(state: .disabled), processCount: 0, startupGrace: false) == .attention, "disabled is not blue idle")
    verify(GuardMenuIndicator.resolve(GuardUISnapshot(state: .verified, journalFresh: false), processCount: 1, startupGrace: false) == .attention, "stale evidence cannot show green")
    verify(GuardMenuIndicator.resolve(GuardUISnapshot(lastStatusAt: Date()), processCount: 2, startupGrace: true) == .attention, "lost confirmation cannot return to startup yellow")

    for indicator in GuardMenuIndicator.allCases {
        verify(indicator.image()?.isTemplate == false, "menu icon preserves state color")
        verify(indicator.isVerifiedGreen == (indicator == .protected), "only confirmed protected state is marked green")
        let rep = GuardDockIcon.bitmap(indicator: indicator, pixels: 256)
        let dockImage = GuardDockIcon.image(indicator: indicator, size: 256)
        verify(dockImage.size == NSSize(width: 256, height: 256) && !dockImage.isTemplate, "dock icon renders non-template badged image")
        let badgeDiameter = 256.0 * 0.31
        let margin = 256.0 * 0.045
        let sampleX = Int(256.0 - margin - badgeDiameter * 0.16)
        let sampleYFromTop = 255 - Int(margin + badgeDiameter * 0.50)
        if let color = rep.colorAt(x: sampleX, y: sampleYFromTop)?.usingColorSpace(.sRGB) {
            let greenDominant = color.greenComponent > color.redComponent + 0.15 && color.greenComponent > color.blueComponent + 0.15
            verify(greenDominant == (indicator == .protected), "dock badge renders green pixels only when protection is verified ready")
        } else {
            verify(false, "dock badge pixel sample readable")
        }
    }

    var simulatedClock: TimeInterval = 100
    let dockSyncModel = PreviewModel()
    let dockSyncDelegate = AppDelegate(model: dockSyncModel, uptime: { simulatedClock })
    _ = dockSyncDelegate.buildCanvasRootView()
    dockSyncModel.enable(); verify(dockSyncDelegate.currentStatusIndicator == .protected, "dock and menu sync to protected ready")
    dockSyncModel.showChecking(); verify(dockSyncDelegate.currentStatusIndicator == .checking, "dock and menu sync to checking within startup grace")
    simulatedClock = 112; dockSyncDelegate.render()
    verify(dockSyncDelegate.currentStatusIndicator == .attention, "dock and menu escalate unconfirmed checking after startup grace")
    dockSyncModel.lock(); verify(dockSyncDelegate.currentStatusIndicator == .attention, "dock and menu sync to blocked attention")
    dockSyncModel.showPaused(); verify(dockSyncDelegate.currentStatusIndicator == .paused, "dock and menu sync to paused")
    dockSyncModel.showRecovering(); verify(dockSyncDelegate.currentStatusIndicator == .recovering, "dock and menu sync to recovering")
    dockSyncModel.enable(); verify(dockSyncDelegate.currentStatusIndicator == .protected, "dock and menu recover to protected green")
    dockSyncModel.showIdle(); verify(dockSyncDelegate.currentStatusIndicator == .idle, "dock and menu sync to blue idle when zero processes")

    let launchNow = Date(timeIntervalSince1970: 1000)
    var launchReady = GuardUISnapshot(state: .verified, journalFresh: true, configured: true, monitoring: true, lastStatusAt: launchNow)
    verify(ProtectedDesktopLaunch.ready(launchReady, now: launchNow), "launch accepts fresh enforced protection")
    verify(!ProtectedDesktopLaunch.ready(launchReady, now: launchNow.addingTimeInterval(5)), "launch rejects stale status")
    verify(!ProtectedDesktopLaunch.ready(launchReady, now: launchNow.addingTimeInterval(-1)), "launch rejects future status")
    launchReady.pending = true; verify(!ProtectedDesktopLaunch.ready(launchReady, now: launchNow), "launch rejects pending configuration"); launchReady.pending = false
    launchReady.state = .blocked; verify(!ProtectedDesktopLaunch.ready(launchReady, now: launchNow), "launch cannot bypass manual block"); launchReady.state = .verified
    launchReady.monitoring = false; verify(!ProtectedDesktopLaunch.ready(launchReady, now: launchNow), "launch requires monitoring"); launchReady.monitoring = true
    launchReady.journalFresh = false; verify(!ProtectedDesktopLaunch.ready(launchReady, now: launchNow), "launch requires filter acknowledgement"); launchReady.journalFresh = true
    launchReady.configured = false; verify(!ProtectedDesktopLaunch.ready(launchReady, now: launchNow), "launch requires enabled filter")

    let launchEndpoint = ProxyEndpoint(address: "127.0.0.1", port: 6154)
    let launchEnvironment = ProtectedDesktopLaunch.environment(launchEndpoint)
    verify(["HTTP_PROXY", "HTTPS_PROXY", "ALL_PROXY", "http_proxy", "https_proxy", "all_proxy"].allSatisfy { launchEnvironment[$0] == "http://127.0.0.1:6154" }, "launch sets every supported proxy environment")
    verify(launchEnvironment["NO_PROXY"] == "" && launchEnvironment["no_proxy"] == "", "launch clears proxy bypass environment")
    verify(ProtectedDesktopLaunch.arguments(launchEndpoint) == ["--proxy-server=http://127.0.0.1:6154", "--proxy-bypass-list=<-loopback>", "--disable-quic"], "launch passes Chromium endpoint and disables bypass and QUIC")

    let menu = GuardMenuPanel(open: {}, recheck: {})
    menu.update(readyMenu, processCount: 0, port: 6154, preview: true)
    verify(!menu.quitButton.isEnabled, "idle menu disables quit action")
    menu.update(readyMenu, processCount: 2, port: 6154, preview: true)
    verify(menu.quitButton.isEnabled, "recognized clients enable menu quit action")

    verify(RunningIdentityAttribution.isVerifiedControlUtility(signatureValid: true, runningID: "surge-cli", runningTeam: "YCKFLA6N72", verifiedID: "surge-cli", verifiedTeam: "YCKFLA6N72"), "verified control utility retains own identity")
    verify(!FilterScope.trustedInfrastructure(team: "YCKFLA6N72", identifier: "surge-cli", signatureValid: true), "control utility has no infrastructure exemption")
    verify(FilterScope.classify(owner: 501, source: FilterSourceIdentity(uid: 501, bundleID: "surge-cli", official: true, infrastructure: false), hostname: nil, approved: []) == .protectedFlow, "control utility descended from Claude remains protected")

    let attribution = FlowAttributionContext(owner: 501, approved: ["approved.app"], lifecycle: 7)
    verify(attribution.matches(owner: 501, approved: ["approved.app"], lifecycle: 7, enforcing: true), "same live attribution context accepted")
    verify(!attribution.matches(owner: 502, approved: ["approved.app"], lifecycle: 7, enforcing: true), "owner change during identification rejected")
    verify(!attribution.matches(owner: 501, approved: [], lifecycle: 7, enforcing: true), "scope change during identification rejected")
    verify(!attribution.matches(owner: 501, approved: ["approved.app"], lifecycle: 8, enforcing: true), "filter restart during identification rejected")
    verify(!attribution.matches(owner: 501, approved: ["approved.app"], lifecycle: 7, enforcing: false), "stopped filter rejects unfinished identification")

    let runtimeSignal = DispatchSemaphore(value: 0)
    let runtimeTimer = GuardControlQueue.repeating(0.02) { runtimeSignal.signal() }
    verify(runtimeSignal.wait(timeout: .now() + 2) == .success, "protection timer fires while caller main thread is blocked")
    runtimeTimer.cancel()
    verify(GuardControlQueue.sync { GuardControlQueue.isCurrent }, "runtime work is confined to independent control queue")

    let delivery = DispatchQueue(label: "guard.test.suspended-ui"); delivery.suspend()
    let uiMailbox = LatestUIUpdate(delivery: delivery); let uiReady = DispatchSemaphore(value: 0); var painted = 0
    uiMailbox.submit { painted = 1 }; uiMailbox.submit { painted = 2 }; uiMailbox.submit { painted = 3; uiReady.signal() }
    delivery.resume()
    verify(uiReady.wait(timeout: .now() + 2) == .success && painted == 3, "stalled UI paints latest update without stale-state backlog")

    var interruptions = ProtectionInterruptionHistory()
    interruptions.update(monitoring: true, safe: false, reason: "startup", clock: 0, now: Date(timeIntervalSince1970: 100))
    verify(interruptions.entries.isEmpty, "initial checking is not falsely counted as an interruption")
    interruptions.update(monitoring: true, safe: true, reason: "", clock: 1, now: Date(timeIntervalSince1970: 101))
    interruptions.update(monitoring: true, safe: false, reason: "timeout", clock: 2, now: Date(timeIntervalSince1970: 102))
    interruptions.update(monitoring: true, safe: false, reason: "timeout", clock: 3, now: Date(timeIntervalSince1970: 103))
    verify(interruptions.entries.count == 1, "persistent failure is one interruption")
    interruptions.update(monitoring: true, safe: true, reason: "", clock: 100, now: Date(timeIntervalSince1970: 200))
    verify(interruptions.recentlyRecovered(safe: true, clock: 159), "long interruption still receives a full recovery observation minute")
    verify(!interruptions.recentlyRecovered(safe: true, clock: 160), "stable minute ends recovery indication")

    var recoveredSnapshot = GuardUISnapshot(state: .verified, journalFresh: true)
    recoveredSnapshot.recentlyRecovered = true
    verify(GuardMenuIndicator.resolve(recoveredSnapshot, processCount: 1, startupGrace: false) == .recovering, "verified recently interrupted route displays yellow recovery")

    var alerts = SafetyAlertGate()
    verify(!alerts.update(monitoring: false, safe: false, now: 0), "manual hold emits no failure alert")
    verify(!alerts.update(monitoring: true, safe: false, now: 1), "transient route fault waits for presentation only")
    verify(!alerts.update(monitoring: true, safe: false, now: 3.9), "route banner waits full three seconds")
    verify(alerts.update(monitoring: true, safe: false, now: 4), "persistent route fault alerts at three seconds")
    for i in 5...119 {
        verify(!alerts.update(monitoring: true, safe: i % 2 == 0, now: Double(i)), "state flapping cannot flood notifications")
    }
    verify(!alerts.update(monitoring: true, safe: true, now: 120), "recovery starts confirmation period")
    verify(!alerts.update(monitoring: true, safe: true, now: 151), "stable recovery rearms")
    verify(!alerts.update(monitoring: true, safe: false, now: 152), "new episode still receives presentation delay")
    verify(alerts.update(monitoring: true, safe: false, now: 153, urgent: true), "lost filter escalates confirmed block once")
    verify(!alerts.update(monitoring: true, safe: false, now: 154, urgent: true), "persistent unknown enforcement does not flood")
    var urgentAlerts = SafetyAlertGate()
    verify(urgentAlerts.update(monitoring: true, safe: false, now: 0, urgent: true), "lost filter alerts without presentation delay")

    verify(GuardUIState.resolved(configured: false, active: true, blocking: false, safe: true) == .disabled, "disabled config cannot display verified")
    verify(GuardUIState.resolved(configured: true, active: false, blocking: false, safe: true) == .checking, "unconfirmed enforcement cannot display verified")
    verify(GuardUIState.resolved(configured: true, active: true, blocking: true, safe: true) == .blocked, "blocking state wins over stale safe flag")
    verify(GuardUIState.resolved(configured: true, active: true, blocking: false, safe: false) == .checking, "unverified route cannot display ready")
    verify(GuardUIState.resolved(configured: true, active: true, blocking: false, safe: true) == .verified, "confirmed fresh route displays ready")

    let originalLanguage = L10n.language
    verify(AppLanguage.resolve(saved: nil, preferred: ["zh-Hant"]) == .chinese, "Chinese system preference")
    verify(AppLanguage.resolve(saved: nil, preferred: ["fr"]) == .english, "unsupported language falls back to English")
    verify(AppLanguage.resolve(saved: "en", preferred: ["zh-Hans"]) == .english, "saved choice wins")
    for item in GuardString.allCases {
        verify(!item.message.chinese.isEmpty && !item.message.english.isEmpty, "both variants exist")
        verify(!item.message.english.unicodeScalars.contains { (0x3400...0x9FFF).contains($0.value) }, "English copy contains no untranslated Chinese")
    }
    L10n.language = .chinese
    let preview = PreviewModel(); preview.lock(); let terminate = preview.prepareTermination()
    L10n.language = .english; preview.languageDidChange()
    verify(preview.state == GuardString.sampleBlocked.message.english, "language switch retains blocked preview state")
    verify(preview.rows.allSatisfy { $0.name.contains("sample") }, "sample process labels switch")
    terminate(); L10n.language = .chinese; preview.languageDidChange()
    verify(preview.rows.isEmpty, "language switch does not restore exited sample processes")
    L10n.language = originalLanguage

    let validSparkleKey = Data(repeating: 0x2A, count: 32).base64EncodedString()
    let validSparkleInfo: [String: Any] = [
        "SUFeedURL": GuardUpdatePolicy.feedURLString,
        "SUPublicEDKey": validSparkleKey,
        "SUEnableAutomaticChecks": true,
        "SUAutomaticallyUpdate": false,
        "SUAllowsAutomaticUpdates": false
    ]
    verify(GuardUpdatePolicy.validateBundleConfiguration(validSparkleInfo), "valid Sparkle manual-install config passes")
    var badAuto = validSparkleInfo; badAuto["SUAutomaticallyUpdate"] = true
    verify(!GuardUpdatePolicy.validateBundleConfiguration(badAuto), "silent auto-update rejected")
    var badAllows = validSparkleInfo; badAllows["SUAllowsAutomaticUpdates"] = true
    verify(!GuardUpdatePolicy.validateBundleConfiguration(badAllows), "Sparkle auto-update opt-in checkbox rejected")
    var badFeed = validSparkleInfo; badFeed["SUFeedURL"] = "http://example.com/appcast.xml"
    verify(!GuardUpdatePolicy.validateBundleConfiguration(badFeed), "non-HTTPS feed rejected")
    verify(GuardUpdatePolicy.terminationReply(isPreview: false, installingSparkleUpdate: false) == nil, "normal quit prompts user")
    verify(GuardUpdatePolicy.terminationReply(isPreview: false, installingSparkleUpdate: true) == .terminateNow, "Sparkle relaunch avoids modal quit deadlock")
    dockSyncDelegate.updater.onWillRelaunchForUpdate?()
    verify(dockSyncDelegate.installingSparkleUpdate, "Sparkle relaunch marks update-in-progress")
    dockSyncDelegate.updater.onUpdateCycleFinished?()
    verify(!dockSyncDelegate.installingSparkleUpdate, "aborted or finished Sparkle cycle clears relaunch flag")

    return localCount
}
