import AppKit
import Foundation
#if CCW_SPARKLE && !CCW_PREVIEW
import Sparkle
#endif

/// Pure Sparkle 2 configuration validation for a System Extension firewall app.
/// Enforces HTTPS feed URL, valid 32-byte Ed25519 public key, and manual-confirmation installs.
enum GuardUpdatePolicy {
    static let feedURLString = "https://github.com/LeiZiKang/fuck-anthropic-guard/releases/latest/download/appcast.xml"
    static let releasesURL = URL(string: "https://github.com/LeiZiKang/fuck-anthropic-guard/releases/latest")!
    static let checkIntervalSeconds: TimeInterval = 21_600

    static func isValidFeedURL(_ raw: String?) -> Bool {
        guard let raw, let url = URL(string: raw),
              url.scheme?.lowercased() == "https",
              let host = url.host, !host.isEmpty else { return false }
        return true
    }

    static func isValidPublicEDKey(_ raw: String?) -> Bool {
        guard let raw, !raw.isEmpty,
              let decoded = Data(base64Encoded: raw),
              decoded.count == 32 else { return false }
        return true
    }

    /// Requires both SUAutomaticallyUpdate and SUAllowsAutomaticUpdates to be explicit boolean false
    /// so Sparkle never silently downloads/restarts the Network System Extension or offers an opt-in checkbox.
    static func validateBundleConfiguration(_ info: [String: Any]) -> Bool {
        guard isValidFeedURL(info["SUFeedURL"] as? String),
              isValidPublicEDKey(info["SUPublicEDKey"] as? String) else { return false }
        guard let autoUpdate = info["SUAutomaticallyUpdate"] as? Bool, !autoUpdate else { return false }
        guard let allowsAuto = info["SUAllowsAutomaticUpdates"] as? Bool, !allowsAuto else { return false }
        return true
    }

    static func terminationReply(isPreview: Bool, installingSparkleUpdate: Bool) -> NSApplication.TerminateReply? {
        if isPreview || installingSparkleUpdate { return .terminateNow }
        return nil
    }
}

struct GuardUpdateSnapshot: Equatable {
    let engineActive: Bool
    let canCheckForUpdates: Bool
    let automaticallyChecksForUpdates: Bool
    let lastCheckDate: Date?

    var statusText: String {
        if !engineActive {
            return L10n.text(
                "当前构建未嵌入 Sparkle（预览或开发构建）；正式公证版支持每 6 小时检查更新并由你手动确认安装。",
                "Sparkle is inactive in preview/dev builds. Signed releases check every 6 hours and wait for manual install approval."
            )
        }
        let cadence = automaticallyChecksForUpdates
            ? L10n.text("每 6 小时自动检查 · 仅提示，绝不静默重启过滤扩展", "Checks every 6h · Prompts only, never silently restarts the filter")
            : L10n.text("自动检查已关闭 · 仅手动检查更新", "Automatic checks off · Manual checks only")
        guard let lastCheckDate else { return cadence }
        let formatter = DateFormatter()
        formatter.dateFormat = "MM-dd HH:mm"
        return cadence + "  ·  " + L10n.text("上次检查 ", "Last check ") + formatter.string(from: lastCheckDate)
    }
}

/// Preview-safe Sparkle 2 controller that keeps the System Extension fail-closed during relaunch.
final class GuardUpdater {
    var onChange: (() -> Void)?
    var onWillRelaunchForUpdate: (() -> Void)?
    var onUpdateCycleFinished: (() -> Void)?

    private let isPreview: Bool
    private var previewAutoCheck = true
    private var previewLastCheck: Date? = Date(timeIntervalSince1970: 1_796_643_000)

    #if CCW_SPARKLE && !CCW_PREVIEW
    private var sparkleController: SPUStandardUpdaterController?
    private var delegateBridge: SparkleDelegateBridge?
    private var observations: [NSKeyValueObservation] = []
    #endif

    static var isRunningInPreview: Bool {
        ProcessInfo.processInfo.environment["XCODE_RUNNING_FOR_PREVIEWS"] == "1"
            || CommandLine.arguments.contains("--self-test")
    }

    init(isPreview: Bool = GuardUpdater.isRunningInPreview) {
        self.isPreview = isPreview
        #if CCW_SPARKLE && !CCW_PREVIEW
        guard !isPreview,
              GuardUpdatePolicy.validateBundleConfiguration(Bundle.main.infoDictionary ?? [:]) else { return }
        let bridge = SparkleDelegateBridge(
            willRelaunch: { [weak self] in self?.onWillRelaunchForUpdate?() },
            cycleFinished: { [weak self] in self?.onUpdateCycleFinished?() }
        )
        let controller = SPUStandardUpdaterController(
            startingUpdater: false,
            updaterDelegate: bridge,
            userDriverDelegate: nil
        )
        // Enforce manual confirmation and canonical Info.plist feed before starting the updater.
        controller.updater.automaticallyDownloadsUpdates = false
        controller.updater.clearFeedURLFromUserDefaults()
        controller.startUpdater()
        self.delegateBridge = bridge
        self.sparkleController = controller
        observations = [
            controller.updater.observe(\.canCheckForUpdates, options: [.new]) { [weak self] _, _ in
                DispatchQueue.main.async { self?.onChange?() }
            },
            controller.updater.observe(\.automaticallyChecksForUpdates, options: [.new]) { [weak self] _, _ in
                DispatchQueue.main.async { self?.onChange?() }
            },
            controller.updater.observe(\.lastUpdateCheckDate, options: [.new]) { [weak self] _, _ in
                DispatchQueue.main.async { self?.onChange?() }
            }
        ]
        #endif
    }

    var snapshot: GuardUpdateSnapshot {
        #if CCW_SPARKLE && !CCW_PREVIEW
        if let updater = sparkleController?.updater {
            return GuardUpdateSnapshot(
                engineActive: true,
                canCheckForUpdates: updater.canCheckForUpdates,
                automaticallyChecksForUpdates: updater.automaticallyChecksForUpdates,
                lastCheckDate: updater.lastUpdateCheckDate
            )
        }
        #endif
        return GuardUpdateSnapshot(
            engineActive: false,
            canCheckForUpdates: true,
            automaticallyChecksForUpdates: previewAutoCheck,
            lastCheckDate: isPreview ? previewLastCheck : nil
        )
    }

    func setAutomaticallyChecks(_ enabled: Bool) {
        #if CCW_SPARKLE && !CCW_PREVIEW
        if let updater = sparkleController?.updater {
            updater.automaticallyChecksForUpdates = enabled
            updater.automaticallyDownloadsUpdates = false
            onChange?()
            return
        }
        #endif
        previewAutoCheck = enabled
        onChange?()
    }

    func checkForUpdates() -> Bool {
        #if CCW_SPARKLE && !CCW_PREVIEW
        if let controller = sparkleController {
            if controller.updater.canCheckForUpdates {
                NSApp.activate(ignoringOtherApps: true)
                controller.checkForUpdates(nil)
            }
            return true
        }
        #endif
        return false
    }
}

#if CCW_SPARKLE && !CCW_PREVIEW
private final class SparkleDelegateBridge: NSObject, SPUUpdaterDelegate {
    private let willRelaunch: () -> Void
    private let cycleFinished: () -> Void

    init(willRelaunch: @escaping () -> Void, cycleFinished: @escaping () -> Void) {
        self.willRelaunch = willRelaunch
        self.cycleFinished = cycleFinished
    }

    func updaterWillRelaunchApplication(_ updater: SPUUpdater) {
        // Synchronously withdraw leases on main before Sparkle terminates Guard.
        if Thread.isMainThread {
            willRelaunch()
        } else {
            DispatchQueue.main.sync { willRelaunch() }
        }
    }

    func updater(_ updater: SPUUpdater, didAbortWithError error: any Error) {
        DispatchQueue.main.async { self.cycleFinished() }
    }

    func updater(_ updater: SPUUpdater, didFinishUpdateCycleFor updateCheck: SPUUpdateCheck, error: (any Error)?) {
        DispatchQueue.main.async { self.cycleFinished() }
    }
}
#endif

extension AppDelegate {
    @objc func checkForUpdates() {
        popover.close()
        if updater.checkForUpdates() { return }
        if model.isPreview {
            let anchor: NSView = (selectedPanel == 3 ? settingsView?.updateCheckButton : nil) ?? heroCard
            infoPopover.showNote(
                title: L10n.text("Sparkle 2 更新检查（离线预览）", "Sparkle 2 update check (offline preview)"),
                body: L10n.text(
                    "正式公证版内置 Sparkle 2（Ed25519 验签，每 6 小时检查一次更新，始终由你手动确认安装）。安装更新前 Guard 会先撤销连接许可并保持过滤扩展阻断。",
                    "Signed releases embed Sparkle 2 with Ed25519 signature verification (checks every 6h, manual install confirmation). Guard withdraws leases and keeps the filter blocking before relaunching."
                ),
                relativeTo: anchor
            )
            return
        }
        NSWorkspace.shared.open(GuardUpdatePolicy.releasesURL)
    }

    @objc func toggleAutomaticUpdateChecks(_ sender: NSButton) {
        updater.setAutomaticallyChecks(sender.state == .on)
        updateUpdaterUI()
    }

    func updateUpdaterUI() {
        let snap = updater.snapshot
        checkUpdatesMenuItem?.isEnabled = snap.canCheckForUpdates
        guard let settings = settingsView else { return }
        settings.autoUpdateToggle.state = snap.automaticallyChecksForUpdates ? .on : .off
        settings.autoUpdateToggle.isEnabled = snap.engineActive || model.isPreview
        settings.updateCheckButton.isEnabled = snap.canCheckForUpdates
        settings.updateStatusLabel.stringValue = snap.statusText
    }
}
