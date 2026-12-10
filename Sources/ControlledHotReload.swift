import Foundation

/// Detailed result of validating Surge's effective profile against Guard's route contract.
enum SurgeContractDiagnosis: Equatable {
    case valid
    case profileDigestChanged(actualDigest: String)
    case contractInvalid(reason: String)

    var isStructurallyValid: Bool {
        switch self {
        case .valid, .profileDigestChanged: return true
        case .contractInvalid: return false
        }
    }

    var reasonCode: String {
        switch self {
        case .valid: return "local-policy-verified"
        case .profileDigestChanged: return "profile-digest-changed"
        case .contractInvalid(let reason): return reason
        }
    }
}

/// Non-secret review snapshot shown before the user approves a controlled hot reload.
struct HotReloadProposal: Codable, Equatable {
    let previousDigest: String
    let candidateDigest: String
    let endpoint: ProxyEndpoint
    let surgePolicy: String
    let expectedExitAddresses: [String]
    let sectionLineCounts: [String: Int]
    let providerGeneration: Int
    let bootID: String
    let controlSessionID: String
    let capturedAt: Date

    static func shortDigest(_ digest: String) -> String {
        digest.count >= 12 ? String(digest.prefix(12)) : (digest.isEmpty ? "—" : digest)
    }

    func updatedRequirements(from base: RouteRequirements) -> RouteRequirements {
        var next = base
        next.expectedProfileDigest = candidateDigest
        next.expectedExitAddresses = expectedExitAddresses
        next.surgePolicy = surgePolicy
        return next
    }

    var sectionSummaryText: String {
        let order = ["general", "proxy", "proxy group", "rule", "host"]
        let parts = order.compactMap { key -> String? in
            guard let count = sectionLineCounts[key] else { return nil }
            let title = key.split(separator: " ").map { $0.capitalized }.joined(separator: " ")
            return "[\(title)]: \(count)"
        }
        return parts.isEmpty ? "—" : parts.joined(separator: "  ·  ")
    }
}

/// Code-signed XPC payload sent from Host to NetworkFilter for atomic binding reload.
struct FilterBindingUpdate: Codable, Equatable {
    var protocolVersion: Int = 2
    var sequence: UInt64? = nil
    let providerGeneration: Int
    let bootID: String
    let controlSessionID: String
    let previousProfileDigest: String
    let expectedProfileDigest: String
    let expectedExits: [String]
    let scopeDigest: String
}

/// Pure provider-side validation for controlled hot-reload XPC requests.
enum BindingReloadEvaluator {
    static func isValidDigest(_ value: String) -> Bool {
        value.count == 64 && value.utf8.allSatisfy { (48...57).contains($0) || (97...102).contains($0) }
    }

    /// Validates session binding, compare-and-swap previous digest, canonical exits, and scope digest.
    /// Returns the recomputed scope digest on success, or nil on any mismatch.
    static func validateReload(_ update: FilterBindingUpdate,
                               currentDigest: String,
                               proxy: ProxyEndpoint?,
                               approvedBundles: Set<String>,
                               expectedSession: UUID,
                               expectedBootID: String,
                               expectedGeneration: Int) -> String? {
        guard update.protocolVersion == 2,
              let proxy,
              update.controlSessionID == expectedSession.uuidString,
              update.bootID == expectedBootID,
              update.providerGeneration == expectedGeneration,
              isValidDigest(currentDigest),
              update.previousProfileDigest == currentDigest,
              isValidDigest(update.expectedProfileDigest),
              !update.expectedExits.isEmpty, update.expectedExits.count <= 16,
              update.expectedExits.allSatisfy({ IPAddress.normalize($0) == $0 }) else { return nil }
        let computedScope = PolicyEvidenceVerifier.scope(
            proxy: proxy,
            bundles: Array(approvedBundles).sorted(),
            exits: Array(Set(update.expectedExits)).sorted()
        )
        guard update.scopeDigest == computedScope else { return nil }
        return computedScope
    }
}

/// Pure host-side transaction state machine for controlled hot reload.
enum HotReloadTransactionState: Equatable {
    case idle
    case reviewing(HotReloadProposal)
    case persistingPreferences(previous: RouteRequirements, proposal: HotReloadProposal)
    case syncingProvider(previous: RouteRequirements, proposal: HotReloadProposal)
    case rollingBack(previous: RouteRequirements, reason: String)
}

struct HotReloadCoordinator: Equatable {
    private(set) var state: HotReloadTransactionState = .idle

    var isBusy: Bool {
        switch state {
        case .idle, .reviewing: return false
        case .persistingPreferences, .syncingProvider, .rollingBack: return true
        }
    }

    static func hasBindingMismatch(configured: Bool?, active: Bool, hostDigest: String, providerDigest: String?) -> Bool {
        guard configured == true, active, let providerDigest, !providerDigest.isEmpty else { return false }
        return providerDigest != hostDigest
    }

    mutating func beginReview(_ proposal: HotReloadProposal) -> Bool {
        guard state == .idle else { return false }
        state = .reviewing(proposal)
        return true
    }

    mutating func cancelReview() {
        if case .reviewing = state { state = .idle }
    }

    /// Starts Phase 1 only if the reviewed proposal still matches the fresh Surge digest and live session.
    mutating func beginCommit(previous: RouteRequirements,
                              proposal: HotReloadProposal,
                              freshDigest: String,
                              active: Bool,
                              currentBootID: String?,
                              currentSessionID: String?,
                              currentGeneration: Int?) -> Bool {
        guard case .reviewing(let activeProposal) = state, activeProposal == proposal else { return false }
        guard active,
              freshDigest == proposal.candidateDigest,
              currentBootID == proposal.bootID,
              currentSessionID == proposal.controlSessionID,
              currentGeneration == proposal.providerGeneration else {
            state = .idle
            return false
        }
        state = .persistingPreferences(previous: previous, proposal: proposal)
        return true
    }

    mutating func preferencesSaved() -> HotReloadProposal? {
        guard case .persistingPreferences(let previous, let proposal) = state else { return nil }
        state = .syncingProvider(previous: previous, proposal: proposal)
        return proposal
    }

    mutating func preferencesFailed() -> RouteRequirements? {
        guard case .persistingPreferences(let previous, _) = state else { return nil }
        state = .idle
        return previous
    }

    mutating func providerAccepted() -> RouteRequirements? {
        guard case .syncingProvider(let previous, let proposal) = state else { return nil }
        state = .idle
        return proposal.updatedRequirements(from: previous)
    }

    mutating func providerFailed(reason: String) -> RouteRequirements? {
        guard case .syncingProvider(let previous, _) = state else { return nil }
        state = .rollingBack(previous: previous, reason: reason)
        return previous
    }

    mutating func finishRollback() {
        if case .rollingBack = state { state = .idle }
    }

    mutating func reset() { state = .idle }
}

/// Strictly bounded self-update policy for official Claude Desktop (Squirrel.Mac / NSURLSession).
/// Never weakens daily protection: active only when explicitly opened, time-capped, and tied to a valid main lease.
enum DesktopSelfUpdatePolicy {
    static let maxDuration: TimeInterval = 15 * 60
    static let defaultDuration: TimeInterval = 15 * 60
    static let desktopBundleID = "com.anthropic.claudefordesktop"
    static let shipItSigningID = "ShipIt"
    static let allowedUpdateDomains = ["downloads.claude.ai", "releases.claude.com"]

    static func clampedDeadline(requested: TimeInterval?, now: TimeInterval) -> TimeInterval? {
        guard let requested, requested.isFinite, now.isFinite,
              requested > now, requested - now <= maxDuration else { return nil }
        return requested
    }

    static func isWindowActive(until: TimeInterval?, at now: TimeInterval) -> Bool {
        guard let until, until.isFinite, now.isFinite else { return false }
        return now < until && until - now <= maxDuration
    }

    static func remainingSeconds(until: TimeInterval?, at now: TimeInterval) -> Int {
        guard isWindowActive(until: until, at: now), let until else { return 0 }
        return max(0, Int(ceil(until - now)))
    }

    static func matchesUpdateDomain(_ hostname: String?) -> Bool {
        guard let hostname else { return false }
        var host = hostname.lowercased()
        if host.hasSuffix(".") { host.removeLast() }
        guard !host.isEmpty, host.count <= 253 else { return false }
        return allowedUpdateDomains.contains(host)
    }

    static func isVerifiedShipIt(signingID: String, team: String, signatureValid: Bool) -> Bool {
        signatureValid && team == "Q6L2SF6YDW" && signingID == shipItSigningID
    }

    static func isShipItPath(_ executablePath: String) -> Bool {
        let lower = executablePath.lowercased()
        return lower.hasSuffix("/squirrel.framework/versions/a/resources/shipit")
            || lower.contains("/com.anthropic.claudefordesktop.shipit/")
    }

    /// Evaluates whether an out-of-band flow from official Claude Desktop is permitted
    /// during an active, bounded self-update window while the main Guard lease is healthy.
    static func allowFlow(mainBlocking: Bool,
                          windowUntil: TimeInterval?,
                          now: TimeInterval,
                          source: FilterSourceIdentity?,
                          tcp: Bool,
                          remoteAddress: String?,
                          remotePort: String?,
                          remoteHostname: String?,
                          verifiedSystemProxy: ProxyEndpoint?) -> Bool {
        guard !mainBlocking,
              isWindowActive(until: windowUntil, at: now),
              tcp,
              let source, source.verifiedAnthropicDesktop, source.official, !source.infrastructure,
              source.bundleID == desktopBundleID else { return false }
        if let verifiedSystemProxy,
           verifiedSystemProxy.address == "127.0.0.1",
           verifiedSystemProxy.kind == "http",
           verifiedSystemProxy.matches(address: remoteAddress, port: remotePort, tcp: true) {
            return true
        }
        return remotePort == "443" && matchesUpdateDomain(remoteHostname)
    }
}

/// Tracks /Applications/Claude.app bundle version across a self-update window so Guard can
/// auto-close the window and prompt for a protected relaunch after ShipIt replaces the bundle.
struct DesktopUpdateTracker: Equatable {
    private(set) var baselineVersion: String?
    private(set) var detectedNewVersion: String?

    mutating func begin(currentVersion: String?) {
        baselineVersion = currentVersion
        detectedNewVersion = nil
    }

    mutating func observe(currentVersion: String?) -> Bool {
        guard let baseline = baselineVersion, let current = currentVersion,
              !baseline.isEmpty, !current.isEmpty, current != baseline else { return false }
        detectedNewVersion = current
        return true
    }

    mutating func clear() {
        baselineVersion = nil
        detectedNewVersion = nil
    }

    /// Reads Contents/Info.plist directly from disk to avoid NSBundle's in-process Info.plist cache after ShipIt swaps the app.
    static func installedDesktopVersion(at appURL: URL = URL(fileURLWithPath: "/Applications/Claude.app")) -> String? {
        let plistURL = appURL.appendingPathComponent("Contents/Info.plist")
        guard let data = try? Data(contentsOf: plistURL),
              let raw = try? PropertyListSerialization.propertyList(from: data, options: [], format: nil),
              let dict = raw as? [String: Any] else { return nil }
        let short = dict["CFBundleShortVersionString"] as? String ?? ""
        let build = dict["CFBundleVersion"] as? String ?? ""
        let combined = [short, build].filter { !$0.isEmpty }.joined(separator: " ")
        return combined.isEmpty ? nil : combined
    }
}
