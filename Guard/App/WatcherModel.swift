import AppKit
import Foundation

struct ClientRow: Equatable {
    let pid: Int32
    let name: String
}

protocol WatcherModel: AnyObject {
    var onChange: (() -> Void)? { get set }
    var rows: [ClientRow] { get }
    var ipv6: String { get }
    var state: String { get }
    var detail: String { get }
    var isPreview: Bool { get }
    var presentation: GuardUISnapshot { get }
    var config: RouteRequirements { get }
    func refresh()
    func recheck()
    func languageDidChange()
    func configure(_ value: RouteRequirements, completion: @escaping (String?) -> Void)
    func prepareHotReload(completion: @escaping (Result<HotReloadProposal, LocalizedMessage>) -> Void)
    func cancelHotReloadReview()
    func commitHotReload(_ proposal: HotReloadProposal, completion: @escaping (Result<Void, LocalizedMessage>) -> Void)
    func startDesktopUpdateWindow() -> Bool
    func stopDesktopUpdateWindow()
    func clearDesktopVersionUpdated()
    func enable()
    func disable(_ completion: @escaping (Bool) -> Void)
    func lock()
    func prepareTermination() -> () -> Void
    func stop()
}

enum GuardEventQuery {
    static func apply(_ events: [GuardConnectionEvent], filter: Int, query: String, key: String, ascending: Bool) -> [GuardConnectionEvent] {
        let q = query.trimmingCharacters(in: .whitespacesAndNewlines)
        return events.filter { e in
            (filter == 0 || e.decision == (filter == 1 ? "allow" : "deny")) && (q.isEmpty ||
                [e.client, e.destination, e.transport, String(e.pid), e.reason, e.cause ?? ""].joined(separator: " ").localizedCaseInsensitiveContains(q))
        }.sorted { a, b in
            if key == "time" { return ascending ? a.id < b.id : a.id > b.id }
            func value(_ e: GuardConnectionEvent) -> String {
                switch key {
                case "client": return e.client
                case "destination": return e.destination
                case "transport": return e.transport
                case "decision": return e.decision
                default: return e.reason + (e.cause ?? "")
                }
            }
            let x = value(a), y = value(b)
            if x == y { return a.id > b.id }
            return ascending ? x < y : x > y
        }
    }
}

enum GuardEventFormatter {
    static func clientDisplayName(_ client: String) -> String {
        if client.contains("claude-code") { return "Claude Code" }
        if client.contains("claudefordesktop") { return "Claude Desktop" }
        if client.isEmpty { return L10n.text("身份未命名", "Unnamed identity") }
        return client.split(separator: ".").last.map(String.init) ?? client
    }

    static func reasonTitle(_ reason: String) -> String {
        switch reason {
        case "verified-route": return L10n.text("专用入口和许可有效", "Verified endpoint and lease")
        case "desktop-update-window": return L10n.text("Claude 自更新窗口放行", "Claude self-update window")
        case "wrong-endpoint": return L10n.text("未使用专用 TCP 入口", "Outside dedicated TCP endpoint")
        case "permission-unavailable": return L10n.text("连接许可无效或已过期", "Connection lease unavailable")
        case "flow-capacity": return L10n.text("已达可跟踪连接上限", "Flow tracking capacity reached")
        default: return L10n.text("许可撤销，关闭已有连接", "Lease withdrawn; flow closed")
        }
    }

    static func causeTitle(_ cause: String?) -> String {
        guard let cause else { return L10n.text("该记录未提供额外触发原因", "No additional trigger recorded") }
        switch cause {
        case "manual-block": return L10n.text("用户主动阻断连接", "Connections blocked by user")
        case "lease-expired": return L10n.text("许可有效期结束，未及时取得新许可", "Lease expired before renewal")
        case "probe-unavailable": return L10n.text("出口探测未取得有效结果", "No valid egress probe result")
        case "exit-mismatch": return L10n.text("出口IP与预期不符", "Egress IP differs from expected")
        case "exit-unknown": return L10n.text("出口IP无法确认", "Egress IP could not be established")
        case "policy-unverified": return L10n.text("本地策略证据未通过或已过期", "Local policy evidence invalid or expired")
        case "policy-rejected": return L10n.text("过滤扩展拒绝了策略证明", "Filter rejected policy evidence")
        case "surge-process-lost": return L10n.text("Surge进程身份已变化或退出", "Surge process changed or exited")
        case "host-blocked": return L10n.text("主程序未发放许可，细项不可用", "Host withheld permission; no finer detail")
        default: return ProtectionReason.title(cause)
        }
    }

    static func formattedDetail(_ event: GuardConnectionEvent) -> String {
        let formatter = DateFormatter()
        formatter.dateFormat = "yyyy-MM-dd HH:mm:ss Z"
        return [
            formatter.string(from: Date(timeIntervalSince1970: event.timestamp)),
            "PID: \(event.pid) · \(event.client)",
            "\(event.transport) → \(event.destination)",
            (event.decision == "allow" ? L10n.text("允许", "Allowed") : L10n.text("拒绝 / 撤销", "Denied / revoked")) + " · " + reasonTitle(event.reason),
            L10n.text("触发依据：", "Trigger: ") + causeTitle(event.cause)
        ].joined(separator: "\n")
    }
}

final class PreviewModel: WatcherModel {
    var onChange: (() -> Void)?
    var rows = [
        ClientRow(pid: 10001, name: GuardString.sampleDesktop.text),
        ClientRow(pid: 10002, name: GuardString.sampleCLI.text)
    ]
    var ipv6: String { GuardString.sampleIPv6.text }
    private var stateMessage = GuardString.previewState.message
    var state: String { stateMessage.value }
    var detail: String { GuardString.previewDetail.text }
    let isPreview = true
    private var uiState: GuardUIState = .verified
    private var recentlyRecovered = false
    private var hotReloadReady = false
    private var updateWindowActive = false
    private var updateWindowSeconds = 0
    private var versionUpdated = false
    private let sampleTimestamp = Date(timeIntervalSince1970: 1796644800)

    var presentation: GuardUISnapshot {
        var snap = GuardUISnapshot(
            state: uiState,
            allowed: uiState == .disabled ? nil : 18,
            denied: uiState == .disabled ? nil : 4,
            unknown: uiState == .disabled ? nil : 3,
            reason: hotReloadReady ? ProtectionReason.title("profile-digest-changed") : GuardString.previewDetail.text,
            notifications: L10n.text("通知 · 示例状态", "Notifications · Sample state"),
            events: sampleEvents,
            journalAvailable: true,
            journalFresh: uiState == .verified || uiState == .blocked || uiState == .paused,
            configured: uiState != .disabled,
            monitoring: uiState == .verified || uiState == .checking || (uiState == .blocked && hotReloadReady),
            lastStatusAt: uiState == .disabled || uiState == .checking ? nil : Date()
        )
        snap.recentlyRecovered = recentlyRecovered
        snap.recentInterruptions = recentlyRecovered ? 1 : 0
        snap.hotReloadAvailable = hotReloadReady
        snap.desktopUpdateActive = updateWindowActive && uiState == .verified
        snap.desktopUpdateRemainingSeconds = snap.desktopUpdateActive ? updateWindowSeconds : 0
        snap.desktopVersionUpdated = versionUpdated
        return snap
    }

    private var sampleEvents: [GuardConnectionEvent] {
        let base = sampleTimestamp.timeIntervalSince1970
        var journal = GuardConnectionJournal()
        journal.append(pid: 10001, client: "com.anthropic.claudefordesktop", destination: "127.0.0.1:6154", transport: "TCP", allowed: true, reason: "verified-route", at: base + 2)
        journal.append(pid: 10002, client: "com.anthropic.claude-code", destination: "127.0.0.1:6152", transport: "TCP", allowed: false, reason: "wrong-endpoint", at: base + 14)
        journal.append(pid: 10002, client: "com.anthropic.claude-code", destination: "203.0.113.10:443", transport: "UDP", allowed: false, reason: "wrong-endpoint", at: base + 29)
        journal.append(pid: 10001, client: "com.anthropic.claudefordesktop", destination: "127.0.0.1:6154", transport: "TCP", allowed: false, reason: "permission-withdrawn", cause: "manual-block", at: base + 47)
        return journal.events
    }

    var config = RouteRequirements()

    init() {
        config = RouteRequirements.parse(proxyAddress: "127.0.0.1", proxyPort: "6154", exits: "203.0.113.10")!
        config.surgePolicy = "CLAUDE-LOCKED"
    }

    func recheck() { onChange?() }
    func showChecking() { uiState = .checking; recentlyRecovered = false; hotReloadReady = false; updateWindowActive = false; onChange?() }
    func showPaused() { uiState = .paused; recentlyRecovered = false; hotReloadReady = false; updateWindowActive = false; onChange?() }
    func showIdle() { uiState = .verified; recentlyRecovered = false; hotReloadReady = false; updateWindowActive = false; rows = []; onChange?() }
    func showRecovering() { uiState = .verified; recentlyRecovered = true; hotReloadReady = false; updateWindowActive = false; onChange?() }
    func showHotReloadReady() { uiState = .blocked; recentlyRecovered = false; hotReloadReady = true; updateWindowActive = false; onChange?() }
    func showDesktopUpdateWindow(remaining: Int = 842, upgraded: Bool = false) {
        uiState = .verified; recentlyRecovered = false; hotReloadReady = false
        updateWindowActive = true; updateWindowSeconds = remaining; versionUpdated = upgraded; onChange?()
    }
    func refresh() { onChange?() }
    func languageDidChange() {
        rows = rows.map { ClientRow(pid: $0.pid, name: $0.pid == 10001 ? GuardString.sampleDesktop.text : GuardString.sampleCLI.text) }
        onChange?()
    }
    func configure(_ value: RouteRequirements, completion: @escaping (String?) -> Void) { config = value; completion(nil); onChange?() }
    func prepareHotReload(completion: @escaping (Result<HotReloadProposal, LocalizedMessage>) -> Void) {
        let proposal = HotReloadProposal(
            previousDigest: String(repeating: "a", count: 64),
            candidateDigest: String(repeating: "b", count: 64),
            endpoint: config.proxy ?? ProxyEndpoint.parse(address: "127.0.0.1", port: "6154")!,
            surgePolicy: config.surgePolicy,
            expectedExitAddresses: config.expectedExitAddresses,
            sectionLineCounts: ["general": 12, "proxy": 9, "proxy group": 6, "rule": 48, "host": 3],
            providerGeneration: 1,
            bootID: "preview-boot",
            controlSessionID: "preview-session",
            capturedAt: sampleTimestamp
        )
        completion(.success(proposal))
    }
    func cancelHotReloadReview() {}
    func commitHotReload(_ proposal: HotReloadProposal, completion: @escaping (Result<Void, LocalizedMessage>) -> Void) {
        config = proposal.updatedRequirements(from: config)
        hotReloadReady = false; uiState = .verified; recentlyRecovered = false
        completion(.success(())); onChange?()
    }
    func startDesktopUpdateWindow() -> Bool {
        guard uiState == .verified else { return false }
        updateWindowActive = true; updateWindowSeconds = Int(DesktopSelfUpdatePolicy.defaultDuration); versionUpdated = false
        onChange?(); return true
    }
    func stopDesktopUpdateWindow() { updateWindowActive = false; updateWindowSeconds = 0; onChange?() }
    func clearDesktopVersionUpdated() { versionUpdated = false; onChange?() }
    func enable() { uiState = .verified; recentlyRecovered = false; hotReloadReady = false; stateMessage = GuardString.sampleAllowed.message; onChange?() }
    func disable(_ completion: @escaping (Bool) -> Void) { uiState = .disabled; recentlyRecovered = false; hotReloadReady = false; updateWindowActive = false; stateMessage = GuardString.sampleDisabled.message; completion(true); onChange?() }
    func lock() { uiState = .blocked; recentlyRecovered = false; hotReloadReady = false; updateWindowActive = false; stateMessage = GuardString.sampleBlocked.message; onChange?() }
    func prepareTermination() -> () -> Void {
        let selected = Set(rows.map(\.pid))
        return { self.rows.removeAll { selected.contains($0.pid) }; self.onChange?() }
    }
    func stop() {}
}
