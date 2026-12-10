import Foundation
import Security
import OSLog

/// Only fixed read-only commands of the signature-verified local Surge CLI.
/// Effective profiles may contain credentials: parse in memory, never log them.
final class LocalSurgeAuditor {
    private let queue = DispatchQueue(label: "CCW.LocalPolicyAudit", qos: .userInitiated)
    private var generation = 0
    private var diagnosticBudget = 120
    private var failureDiagnosticBudget = 32
    private let timingLog = Logger(subsystem: "com.leizikang.claude-connection-watcher", category: "RenewalTiming")
    private var baseline: PolicyCheckpoint?
    private var deferred: DispatchWorkItem?
    private var busy = false
    private var lastAttempt: TimeInterval = -.infinity
    private(set) var evidence: LocalPolicyEvidence?
    private(set) var reason = "waiting"
    private(set) var diagnosis: SurgeContractDiagnosis = .contractInvalid(reason: "waiting")
    var hasDigestDrift: Bool {
        if case .profileDigestChanged = diagnosis { return true }
        return false
    }
    var onUpdate: (() -> Void)?

    func invalidate() {
        generation += 1; evidence = nil; baseline = nil
        diagnosis = .contractInvalid(reason: "waiting")
        deferred?.cancel(); deferred = nil; lastAttempt = -.infinity
    }

    func refresh(requirements: RouteRequirements, challenge: String, scope: String) {
        guard !busy, !challenge.isEmpty, requirements.localAuditConfigured else { return }
        let delay = 1 - (LeaseClock.now - lastAttempt)
        if delay > 0 {
            if deferred == nil {
                let epoch = generation
                let item = DispatchWorkItem { [weak self] in
                    guard let self, self.generation == epoch else { return }
                    self.deferred = nil
                    self.refresh(requirements: requirements, challenge: challenge, scope: scope)
                }
                deferred = item
                GuardControlQueue.queue.asyncAfter(deadline: .now() + delay, execute: item)
            }
            return
        }
        deferred?.cancel(); deferred = nil
        let previous = baseline
        busy = true; lastAttempt = LeaseClock.now; let epoch = generation
        queue.async {
            let began = LeaseClock.now
            var detail = "none"
            let result = Self.inspectRolling(previous: previous, requirements: requirements, challenge: challenge, scope: scope) { detail = $0 }
            let failureDetail = detail
            GuardControlQueue.queue.async {
                self.busy = false
                if self.diagnosticBudget > 0 {
                    self.diagnosticBudget -= 1
                    let elapsed = LeaseClock.now - began
                    let remaining = (result.evidence?.expiresClock ?? LeaseClock.now) - LeaseClock.now
                    self.timingLog.notice("audit duration=\(elapsed, privacy: .public) remaining=\(remaining, privacy: .public) reason=\(result.reason, privacy: .public)")
                }
                if result.evidence == nil && self.failureDiagnosticBudget > 0 {
                    self.failureDiagnosticBudget -= 1
                    self.timingLog.notice("audit failure-step=\(failureDetail, privacy: .public) reason=\(result.reason, privacy: .public)")
                }
                guard self.generation == epoch else { return }
                self.baseline = result.baseline; self.evidence = result.evidence
                self.reason = result.reason; self.diagnosis = result.diagnosis
                self.onUpdate?()
            }
        }
    }

    private static let cli = "/Applications/Surge.app/Contents/Applications/surge-cli"
    private static let teamRequirement = "anchor apple generic and certificate leaf[subject.OU] = \"YCKFLA6N72\""

    static func verifiedCLI() -> Bool {
        var code: SecStaticCode?; var requirement: SecRequirement?
        return SecStaticCodeCreateWithPath(URL(fileURLWithPath: cli) as CFURL, [], &code) == errSecSuccess
            && SecRequirementCreateWithString((teamRequirement + " and identifier \"surge-cli\"") as CFString, [], &requirement) == errSecSuccess
            && code.map { SecStaticCodeCheckValidity($0, [], requirement) == errSecSuccess } == true
    }

    static func readTimeout(deadline: TimeInterval?, now: TimeInterval) -> TimeInterval? {
        guard now.isFinite else { return nil }
        guard let deadline else { return 3 }
        guard deadline.isFinite, deadline > now else { return nil }
        return min(3, deadline - now)
    }

    static func json(_ arguments: [String], deadline: TimeInterval? = nil) -> [String: Any]? {
        readJSON {
            guard let remaining = readTimeout(deadline: deadline, now: LeaseClock.now) else {
                return CommandResult(status: -1, output: Data(), diagnosticMessage: nil)
            }
            return CommandRunner.run(cli, ["--raw"] + arguments, timeout: remaining,
                environment: ["PATH": "/usr/bin:/bin:/usr/sbin:/sbin", "LANG": "C"])
        }
    }

    /// Retry only an unavailable transport/JSON read, never a decoded contract mismatch.
    static func readJSON(_ read: () -> CommandResult) -> [String: Any]? {
        for _ in 0..<2 {
            let result = read()
            if result.status == 0, result.output.count <= 4_000_000,
               let value = (try? JSONSerialization.jsonObject(with: result.output)) as? [String: Any] { return value }
        }
        return nil
    }

    private static func stableStatus(_ json: [String: Any]?) -> Data? {
        guard let json, (json["mode"] as? String)?.lowercased() == "rule",
              let features = json["features"] as? [String: Any],
              ["mitm", "scripting", "rewrite"].allSatisfy({ (features[$0] as? Bool) == false }),
              let profile = json["profile"] as? String, let started = json["start-time"] as? Double else { return nil }
        return try? JSONSerialization.data(withJSONObject: ["profile": profile, "started": started, "mode": "rule", "features": features], options: .sortedKeys)
    }

    static func listener(_ endpoint: ProxyEndpoint, diagnose: ((String) -> Void)? = nil) -> ProcessIdentity? {
        guard endpoint.address == "127.0.0.1" else { return nil }
        let count = proc_listallpids(nil, 0)
        guard count > 0, count < 16384 else { diagnose?("pid-list-unavailable"); return nil }
        var pids = [Int32](repeating: 0, count: min(Int(count) + 256, 16384))
        let capacity = Int32(pids.count * MemoryLayout<Int32>.stride)
        let actual = pids.withUnsafeMutableBytes { proc_listallpids($0.baseAddress, capacity) }
        guard actual > 0, actual < pids.count else { diagnose?("pid-list-truncated"); return nil }
        let candidates = pids.prefix(Int(actual)).compactMap { captureProcessIdentity(pid: $0) }.filter {
            $0.executablePath == "/Applications/Surge.app/Contents/MacOS/Surge"
        }
        if candidates.isEmpty { diagnose?("kernel-discovery-empty") }
        let matches = candidates.compactMap { identity -> ProcessIdentity? in
            guard KernelIdentity.verifiedSurge(identity) else { diagnose?("signature-unavailable"); return nil }
            guard ccw_owns_loopback_socket(identity.pid, endpoint.port, 0, 1) == 1 else { diagnose?("socket-unavailable"); return nil }
            guard captureProcessIdentity(pid: identity.pid) == identity else { diagnose?("identity-changed"); return nil }
            return identity
        }
        return matches.count == 1 ? matches[0] : nil
    }

    private final class Snapshot: @unchecked Sendable {
        private let lock = NSLock()
        private var values: [String: [String: Any]] = [:]
        func put(_ key: String, _ value: [String: Any]?) { lock.lock(); defer { lock.unlock() }; values[key] = value }
        func get(_ key: String) -> [String: Any]? { lock.lock(); defer { lock.unlock() }; return values[key] }
    }

    private static func snapshot(deadline: TimeInterval) -> Snapshot {
        let value = Snapshot()
        let commands = [("status", ["status"]), ("temp", ["dump", "temp-rule"]),
                        ("profile", ["dump", "profile", "effective"]), ("rules", ["dump", "rule"])]
        for command in commands { value.put(command.0, json(command.1, deadline: deadline)) }
        return value
    }

    private static func diagnoseSnapshot(_ value: Snapshot, _ requirements: RouteRequirements) -> (diagnosis: SurgeContractDiagnosis, profile: String?) {
        guard (value.get("temp")?["rules"] as? [Any])?.isEmpty == true else {
            return (.contractInvalid(reason: "temporary-rules-present-or-unknown"), nil)
        }
        guard let profile = value.get("profile")?["profile"] as? String else {
            return (.contractInvalid(reason: "effective-contract-unverified"), nil)
        }
        guard let first = (value.get("rules")?["rules"] as? [String])?.first(where: {
            !$0.trimmingCharacters(in: .whitespaces).isEmpty && !$0.trimmingCharacters(in: .whitespaces).hasPrefix("#")
        }), let endpoint = requirements.proxy else {
            return (.contractInvalid(reason: "first-rule-mismatch"), profile)
        }
        guard first.components(separatedBy: ",").map({ $0.trimmingCharacters(in: .whitespaces) })
                == ["IN-PORT", String(endpoint.port), requirements.surgePolicy] else {
            return (.contractInvalid(reason: "first-rule-mismatch"), profile)
        }
        return (SurgeContract.diagnose(profile: profile, requirements: requirements), profile)
    }

    private static func verifiedSecondaryProxy(profile: String, dedicated: ProxyEndpoint, owner: ProcessIdentity) -> ProxyEndpoint? {
        guard let secondary = SurgeContract.secondaryLoopbackHTTPListener(profile: profile, dedicated: dedicated),
              ccw_owns_loopback_socket(owner.pid, secondary.port, 0, 1) == 1 else { return nil }
        return secondary
    }

    private static func checkpoint(requirements: RouteRequirements, binding: String, deadline: TimeInterval, diagnose: ((String) -> Void)?) -> (checkpoint: PolicyCheckpoint?, diagnosis: SurgeContractDiagnosis, reason: String) {
        let began = LeaseClock.now, wall = Date().timeIntervalSince1970
        guard let endpoint = requirements.proxy, verifiedCLI() else {
            diagnose?("checkpoint-signature"); return (nil, .contractInvalid(reason: "cli-signature-unverified"), "cli-signature-unverified")
        }
        guard let owner = listener(endpoint, diagnose: diagnose) else {
            return (nil, .contractInvalid(reason: "dedicated-listener-unverified"), "dedicated-listener-unverified")
        }
        let sample = snapshot(deadline: deadline)
        for key in ["status", "temp", "profile", "rules"] where sample.get(key) == nil {
            diagnose?("checkpoint-" + key + "-read"); return (nil, .contractInvalid(reason: "runtime-drift-or-read-failure"), "runtime-drift-or-read-failure")
        }
        guard let runtime = stableStatus(sample.get("status")) else {
            diagnose?("checkpoint-mode-or-interception"); return (nil, .contractInvalid(reason: "mode-or-interception-unverified"), "mode-or-interception-unverified")
        }
        let evaluated = diagnoseSnapshot(sample, requirements)
        guard evaluated.diagnosis == .valid, let profile = evaluated.profile else {
            diagnose?("checkpoint-contract:" + evaluated.diagnosis.reasonCode)
            return (nil, evaluated.diagnosis, evaluated.diagnosis.reasonCode)
        }
        let secondaryProxy = verifiedSecondaryProxy(profile: profile, dedicated: endpoint, owner: owner)
        guard listener(endpoint, diagnose: diagnose) == owner, verifiedCLI() else {
            diagnose?("checkpoint-owner-changed"); return (nil, .contractInvalid(reason: "runtime-drift-or-read-failure"), "runtime-drift-or-read-failure")
        }
        guard LeaseClock.now < deadline else {
            diagnose?("checkpoint-deadline"); return (nil, .contractInvalid(reason: "audit-deadline-exceeded"), "audit-deadline-exceeded")
        }
        let point = PolicyCheckpoint(binding: binding, checkedAt: wall, checkedClock: began, runtime: runtime, owner: owner, systemProxyEndpoint: secondaryProxy)
        return (point, .valid, "local-policy-verified")
    }

    private static func inspectRolling(previous: PolicyCheckpoint?, requirements: RouteRequirements, challenge: String, scope: String, diagnose: ((String) -> Void)?) -> (evidence: LocalPolicyEvidence?, baseline: PolicyCheckpoint?, reason: String, diagnosis: SurgeContractDiagnosis) {
        let key = RollingPolicyEvidence.binding(challenge: challenge, scope: scope, profile: requirements.expectedProfileDigest)
        var first = previous
        let now = LeaseClock.now
        if first?.binding != key || first.map({ now < $0.checkedClock || now - $0.checkedClock >= 3 }) == true { first = nil }
        let deadline = (first?.checkedClock ?? now) + 4.8
        if first == nil {
            let step1 = checkpoint(requirements: requirements, binding: key, deadline: deadline, diagnose: diagnose)
            guard let point = step1.checkpoint else { return (nil, nil, step1.reason, step1.diagnosis) }
            first = point
        }
        guard let first else { return (nil, nil, "runtime-drift-or-read-failure", .contractInvalid(reason: "runtime-drift-or-read-failure")) }
        let step2 = checkpoint(requirements: requirements, binding: key, deadline: deadline, diagnose: diagnose)
        guard let second = step2.checkpoint else { return (nil, nil, step2.reason, step2.diagnosis) }
        guard let value = RollingPolicyEvidence.combine(first, second, challenge: challenge, scope: scope, profile: requirements.expectedProfileDigest, now: Date(), clock: LeaseClock.now) else {
            diagnose?("checkpoint-pair-mismatch-or-expired")
            return (nil, second, "runtime-drift-or-read-failure", .contractInvalid(reason: "runtime-drift-or-read-failure"))
        }
        return (value, second, "local-policy-verified", .valid)
    }

    /// Reads and validates a live Surge snapshot for controlled hot-reload review or pre-commit re-verification.
    static func inspectHotReloadCandidate(requirements: RouteRequirements) -> Result<(digest: String, sectionCounts: [String: Int]), LocalizedMessage> {
        let deadline = LeaseClock.now + 4.8
        guard let endpoint = requirements.proxy, verifiedCLI() else { return .failure(GuardString.surgeReadFailed.message) }
        guard listener(endpoint) != nil else {
            return .failure(LocalizedMessage("未验证到正在监听专用端口的 Surge 进程，无法热更新。", "Could not verify Surge listening on the dedicated port; hot reload refused."))
        }
        let sample = snapshot(deadline: deadline)
        for key in ["status", "temp", "profile", "rules"] where sample.get(key) == nil {
            return .failure(GuardString.surgeReadFailed.message)
        }
        guard stableStatus(sample.get("status")) != nil else {
            return .failure(LocalizedMessage("Surge 当前未处于 Rule 模式，或开启了 MITM / 脚本 / 重写，拒绝热更新。", "Surge is not in Rule mode or has MITM, scripting, or rewrite enabled; hot reload refused."))
        }
        let evaluated = diagnoseSnapshot(sample, requirements)
        guard evaluated.diagnosis.isStructurallyValid, let profile = evaluated.profile else {
            let reasonTitle = ProtectionReason.title(evaluated.diagnosis.reasonCode)
            return .failure(LocalizedMessage("Surge 配置不满足 Guard 安全契约（\(reasonTitle)），拒绝热更新。", "Surge does not satisfy the Guard security contract (\(reasonTitle)); hot reload refused."))
        }
        return .success((SurgeContract.reviewDigest(profile), SurgeContract.sectionSummary(profile)))
    }
}
