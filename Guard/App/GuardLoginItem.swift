import AppKit
import Foundation
#if !CCW_PREVIEW
import ServiceManagement
#endif

/// Registration is opt-in and read back from macOS, never inferred from a preference.
final class GuardLoginItem {
    enum State: Equatable { case off, enabled, approval, missing, unavailable, preview }
    private let read: () -> State
    private let write: (Bool) throws -> Void
    private(set) var state: State = .off
    private(set) var errorMessage: String?
    var canChange: Bool { state != .unavailable && state != .preview }

    init(read: @escaping () -> State, write: @escaping (Bool) throws -> Void) {
        self.read = read; self.write = write; refresh()
    }

    static func system() -> GuardLoginItem {
        #if CCW_PREVIEW
        return GuardLoginItem(read: { .preview }, write: { _ in })
        #else
        return GuardLoginItem(read: {
            guard Bundle.main.bundleIdentifier == "com.leizikang.claude-connection-watcher" else { return .unavailable }
            switch SMAppService.mainApp.status {
            case .notRegistered: return .off
            case .enabled: return .enabled
            case .requiresApproval: return .approval
            case .notFound: return .missing
            @unknown default: return .unavailable
            }
        }, write: { enabled in
            if enabled { try SMAppService.mainApp.register() }
            else { try SMAppService.mainApp.unregister() }
        })
        #endif
    }

    func refresh() { state = read() }

    func setEnabled(_ enabled: Bool) {
        refresh()
        guard canChange else { return }
        errorMessage = nil
        do { try write(enabled) }
        catch { errorMessage = L10n.text("无法更改登录项：", "Could not change login item: ") + error.localizedDescription }
        refresh()
    }

    var summary: String {
        if let errorMessage { return errorMessage }
        switch state {
        case .off: return L10n.text("已关闭。登录 Mac 后需手动打开 Guard。", "Off. Open Guard manually after signing in to your Mac.")
        case .enabled: return L10n.text("已开启。下次登录 Mac 时自动打开 Guard。", "On. Guard will open when you next sign in to your Mac.")
        case .approval: return L10n.text("等待系统批准，请在“登录项”中允许 Guard。", "Approval needed. Allow Guard in Login Items.")
        case .missing: return L10n.text("系统未找到登录项，请从“应用程序”打开正式 Guard 后重试。", "Login item not found. Open the installed Guard app and try again.")
        case .unavailable: return L10n.text("当前应用无法管理登录项。", "Login items are unavailable for this app.")
        case .preview: return L10n.text("离线预览不会注册或更改系统登录项。", "Offline Preview cannot register or change system login items.")
        }
    }
}

/// Launch assistance only. The system filter remains the authority for every flow.
enum ProtectedDesktopLaunch {
    static let appURL = URL(fileURLWithPath: "/Applications/Claude.app")
    static let bundleID = "com.anthropic.claudefordesktop"

    static func ready(_ snapshot: GuardUISnapshot, now: Date = Date()) -> Bool {
        guard snapshot.state == .verified, snapshot.configured == true,
              snapshot.monitoring, snapshot.journalFresh, !snapshot.pending,
              let checked = snapshot.lastStatusAt else { return false }
        return (0...4).contains(now.timeIntervalSince(checked))
    }

    static func environment(_ endpoint: ProxyEndpoint) -> [String: String] {
        let proxy = "http://" + endpoint.label
        var values = ["NO_PROXY": "", "no_proxy": "", "NODE_USE_ENV_PROXY": "1"]
        for key in ["HTTP_PROXY", "HTTPS_PROXY", "ALL_PROXY", "http_proxy", "https_proxy", "all_proxy"] { values[key] = proxy }
        return values
    }

    static func arguments(_ endpoint: ProxyEndpoint) -> [String] {
        ["--proxy-server=http://" + endpoint.label, "--proxy-bypass-list=<-loopback>", "--disable-quic"]
    }

    static var title: String { L10n.text("受保护启动 Claude", "Start Claude protected") }
    static var help: String { L10n.text("保护就绪后，通过已配置的专用代理启动；已运行时不会退出或重启任务。", "Start through the configured dedicated proxy when protection is ready. Existing tasks are never restarted.") }
}
