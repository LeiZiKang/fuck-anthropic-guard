import Foundation
import CryptoKit

/// Produced by the host's read-only local runtime auditor, and transported only
/// through the signature-constrained host XPC session. Not imported from JSON/UI.
struct LocalPolicyEvidence: Codable {
    let challenge: String
    let scopeDigest: String
    let activeProfileDigest: String
    let checkedAt: TimeInterval
    let checkedClock: TimeInterval
    let expiresClock: TimeInterval
    let dedicatedPortVerified: Bool
    let listenerVerified: Bool
    let runtimeStable: Bool
    var surgeOwner: ProcessIdentity? = nil
    var systemProxyEndpoint: ProxyEndpoint? = nil
}

enum PolicyEvidenceVerifier {
    static func valid(_ value: LocalPolicyEvidence?, challenge: String, scope: String, profileDigest: String,
                      now: Date, uptime: TimeInterval) -> Bool {
        guard let value, !challenge.isEmpty, value.challenge == challenge, value.scopeDigest == scope,
              profileDigest.count == 64, value.activeProfileDigest == profileDigest,
              value.checkedAt.isFinite, value.checkedClock.isFinite, value.expiresClock.isFinite,
              now.timeIntervalSince1970 >= value.checkedAt, now.timeIntervalSince1970 - value.checkedAt < 6,
              uptime >= value.checkedClock, value.expiresClock > uptime,
              value.expiresClock - value.checkedClock <= 6, value.dedicatedPortVerified, value.listenerVerified, value.runtimeStable, value.surgeOwner != nil else { return false }
        return true
    }
    static func scope(proxy: ProxyEndpoint, bundles: [String], exits: [String]) -> String {
        let value = ["ccw-proxy-scope-v2", proxy.kind, proxy.address, String(proxy.port),
            Set(bundles).sorted().joined(separator: ","), Set(exits).sorted().joined(separator: ","),
            FilterDecisionState.domains.sorted().joined(separator: ","), "Q6L2SF6YDW:com.anthropic.*", "verified-and-sticky-descendants+unknown-provenance-gap"].joined(separator: "\n")
        return digest(Data(value.utf8))
    }
    static func digest(_ data: Data) -> String { SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined() }
}

/// Deliberately narrow contract. Unknown syntax cannot prove a route.
enum SurgeContract {
    /// Only rules after the mandatory dedicated-port rule are excluded. They
    /// cannot match a protected client before that first IN-PORT decision.
    static func reviewDigest(_ profile: String) -> String {
        var rules = false; var first = false; var lines = ["guard-dedicated-route-v1"]
        for raw in profile.components(separatedBy: "\n") {
            let line = raw.trimmingCharacters(in: .whitespacesAndNewlines)
            if line.isEmpty || line.hasPrefix("#") || line.hasPrefix("//") { continue }
            if line.hasPrefix("[") && line.hasSuffix("]") {
                rules = line.lowercased() == "[rule]"; first = false; lines.append(line); continue
            }
            if !rules || !first { lines.append(line) }
            if rules { first = true }
        }
        return PolicyEvidenceVerifier.digest(Data(lines.joined(separator: "\n").utf8))
    }

    static func validate(profile: String, requirements: RouteRequirements) -> Bool {
        diagnose(profile: profile, requirements: requirements) == .valid
    }

    static func sectionSummary(_ profile: String) -> [String: Int] {
        var counts: [String: Int] = [:]; var section = ""
        for raw in profile.components(separatedBy: .newlines) {
            let line = raw.trimmingCharacters(in: .whitespaces)
            if line.isEmpty || line.hasPrefix("#") || line.hasPrefix("//") { continue }
            if line.hasPrefix("["), line.hasSuffix("]") {
                section = String(line.dropFirst().dropLast()).lowercased()
                counts[section] = counts[section] ?? 0; continue
            }
            if !section.isEmpty { counts[section, default: 0] += 1 }
        }
        return counts
    }

    static func secondaryLoopbackHTTPListener(profile: String, dedicated: ProxyEndpoint) -> ProxyEndpoint? {
        guard dedicated.kind == "http", dedicated.address == "127.0.0.1" else { return nil }
        var inGeneral = false
        for raw in profile.components(separatedBy: .newlines) {
            let line = raw.trimmingCharacters(in: .whitespaces)
            if line.isEmpty || line.hasPrefix("#") || line.hasPrefix("//") { continue }
            if line.hasPrefix("["), line.hasSuffix("]") {
                inGeneral = line.lowercased() == "[general]"; continue
            }
            guard inGeneral, let sep = line.firstIndex(of: "=") else { continue }
            let key = line[..<sep].trimmingCharacters(in: .whitespaces).lowercased()
            guard key == "http-listen" else { continue }
            let entries = line[line.index(after: sep)...].components(separatedBy: ",").map { $0.trimmingCharacters(in: .whitespaces) }
            for entry in entries where entry != dedicated.label {
                let parts = entry.split(separator: ":", maxSplits: 1).map(String.init)
                guard parts.count == 2,
                      let candidate = ProxyEndpoint.parse(address: parts[0], port: parts[1], kind: "http"),
                      candidate.address == "127.0.0.1", candidate != dedicated else { continue }
                return candidate
            }
        }
        return nil
    }

    static func diagnose(profile: String, requirements: RouteRequirements) -> SurgeContractDiagnosis {
        guard requirements.isConfigured, profile.utf8.count <= 2_000_000,
              let endpoint = requirements.proxy, ["http", "socks"].contains(endpoint.kind),
              ![6152, 6153, 6162, 6163].contains(endpoint.port),
              !requirements.surgePolicy.isEmpty,
              !requirements.surgePolicy.contains(where: { ",\n\r".contains($0) }),
              !["DIRECT", "REJECT", "PROXY"].contains(requirements.surgePolicy.uppercased()) else {
            return .contractInvalid(reason: "requirements-incomplete")
        }
        var sections: [String: [String]] = [:]; var section = ""
        for raw in profile.components(separatedBy: .newlines) {
            let line = raw.trimmingCharacters(in: .whitespaces)
            if line.isEmpty || line.hasPrefix("#") || line.hasPrefix("//") { continue }
            if line.hasPrefix("["), line.hasSuffix("]") {
                section = String(line.dropFirst().dropLast()).lowercased()
                guard sections[section] == nil else { return .contractInvalid(reason: "effective-contract-unverified") }
                sections[section] = []; continue
            }
            guard !section.isEmpty, !["!", "$", "%"].contains(String(line.prefix(1))) else {
                return .contractInvalid(reason: "effective-contract-unverified")
            }
            sections[section, default: []].append(line)
        }
        guard Set(sections.keys).isSubset(of: ["general", "proxy", "proxy group", "rule", "host"]) else {
            return .contractInvalid(reason: "unsupported-section")
        }
        for unsupported in ["script", "url rewrite", "header rewrite", "body rewrite", "module", "mitm", "subnet"] {
            if sections[unsupported]?.isEmpty == false { return .contractInvalid(reason: "unsupported-section") }
        }
        func pairs(_ key: String) -> [String: String]? {
            var result: [String: String] = [:]
            for line in sections[key] ?? [] {
                guard let separator = line.firstIndex(of: "=") else { return nil }
                let name = line[..<separator].trimmingCharacters(in: .whitespaces).lowercased()
                guard result[name] == nil else { return nil }
                result[name] = line[line.index(after: separator)...].trimmingCharacters(in: .whitespaces)
            }
            return result
        }
        func csv(_ value: String) -> [String] { value.components(separatedBy: ",").map { $0.trimmingCharacters(in: .whitespaces) } }
        guard let general = pairs("general"), let proxies = pairs("proxy"), let groups = pairs("proxy group"),
              let listeners = general[endpoint.kind == "http" ? "http-listen" : "socks5-listen"].map(csv),
              listeners.count >= 2, listeners.contains(endpoint.label) else {
            return .contractInvalid(reason: "dedicated-listener-unverified")
        }
        guard let firstRule = sections["rule"]?.first,
              csv(firstRule) == ["IN-PORT", String(endpoint.port), requirements.surgePolicy] else {
            return .contractInvalid(reason: "first-rule-mismatch")
        }
        var node = requirements.surgePolicy.lowercased()
        var backup: String?
        if let group = groups[node] {
            let fields = csv(group)
            if fields.first?.lowercased() == "fallback" {
                guard fields.count == 5, fields[1].lowercased() != fields[2].lowercased(),
                      Set(fields.suffix(2).map { $0.lowercased() }) == Set(["interval=30", "evaluate-before-use=true"]),
                      groups[fields[1].lowercased()] == nil, groups[fields[2].lowercased()] == nil,
                      !["direct", "reject", "proxy"].contains(fields[1].lowercased()),
                      !["direct", "reject", "proxy"].contains(fields[2].lowercased()) else {
                    return .contractInvalid(reason: "policy-unsupported")
                }
                backup = fields[2].lowercased()
            } else {
                guard fields.count == 2, fields[0].lowercased() == "select", groups[fields[1].lowercased()] == nil else {
                    return .contractInvalid(reason: "policy-unsupported")
                }
            }
            node = fields[1].lowercased()
        }
        if let backup {
            guard let definition = proxies[backup] else { return .contractInvalid(reason: "policy-unsupported") }
            let fields = csv(definition)
            guard fields.count >= 3, fields[0].lowercased() == "https",
                  (IPAddress.normalize(fields[1]) != nil || fields[1] == "masked"),
                  let port = UInt16(fields[2]), port > 0 else { return .contractInvalid(reason: "policy-unsupported") }
            var settings: [String: String] = [:]
            for field in fields.dropFirst(3) {
                guard let separator = field.firstIndex(of: "=") else { return .contractInvalid(reason: "policy-unsupported") }
                let key = field[..<separator].trimmingCharacters(in: .whitespaces).lowercased()
                guard ["username", "password", "sni", "skip-cert-verify", "always-use-connect", "test-url", "test-timeout"].contains(key), settings[key] == nil else {
                    return .contractInvalid(reason: "policy-unsupported")
                }
                settings[key] = field[field.index(after: separator)...].trimmingCharacters(in: .whitespaces)
            }
            guard (settings["skip-cert-verify"] ?? "false") == "false", settings["always-use-connect"] == "true",
                  settings["username"]?.isEmpty == false, settings["password"]?.isEmpty == false,
                  let sni = settings["sni"], sni.range(of: #"\A[A-Za-z0-9](?:[A-Za-z0-9.-]*[A-Za-z0-9])?\z"#, options: .regularExpression) != nil,
                  settings["test-url"] == "http://www.gstatic.com/generate_204", settings["test-timeout"] == "10" else {
                return .contractInvalid(reason: "policy-unsupported")
            }
        }
        guard let definition = proxies[node] else { return .contractInvalid(reason: "policy-unsupported") }
        let parts = csv(definition)
        guard parts.count >= 3, parts[0].lowercased() == "hysteria2", !parts[1].isEmpty, !parts[2].isEmpty else {
            return .contractInvalid(reason: "policy-unsupported")
        }
        var options: [String: String] = [:]
        for option in parts.dropFirst(3) {
            guard let separator = option.firstIndex(of: "=") else { return .contractInvalid(reason: "policy-unsupported") }
            let name = option[..<separator].trimmingCharacters(in: .whitespaces).lowercased()
            guard ["password", "sni", "skip-cert-verify", "server-cert-fingerprint-sha256"].contains(name), options[name] == nil else {
                return .contractInvalid(reason: "policy-unsupported")
            }
            options[name] = option[option.index(after: separator)...].trimmingCharacters(in: .whitespaces)
        }
        guard (options["skip-cert-verify"]?.lowercased() ?? "false") == "false" else {
            return .contractInvalid(reason: "policy-unsupported")
        }
        let actualDigest = reviewDigest(profile)
        guard requirements.localAuditConfigured,
              [actualDigest, PolicyEvidenceVerifier.digest(Data(profile.utf8))].contains(requirements.expectedProfileDigest) else {
            return .profileDigestChanged(actualDigest: actualDigest)
        }
        return .valid
    }
}

/// A validated runtime checkpoint contains no proxy credentials/profile body.
struct PolicyCheckpoint {
    let binding: String
    let checkedAt: TimeInterval
    let checkedClock: TimeInterval
    let runtime: Data
    let owner: ProcessIdentity
    var systemProxyEndpoint: ProxyEndpoint? = nil
}

enum RollingPolicyEvidence {
    static func binding(challenge: String, scope: String, profile: String) -> String { challenge + "|" + scope + "|" + profile }
    static func combine(_ first: PolicyCheckpoint, _ second: PolicyCheckpoint, challenge: String, scope: String, profile: String, now: Date, clock: TimeInterval) -> LocalPolicyEvidence? {
        let key = binding(challenge: challenge, scope: scope, profile: profile)
        guard first.binding == key, second.binding == key, first.runtime == second.runtime, first.owner == second.owner,
              first.systemProxyEndpoint == second.systemProxyEndpoint,
              first.checkedClock.isFinite, second.checkedClock.isFinite, clock.isFinite,
              first.checkedClock < second.checkedClock, second.checkedClock <= clock,
              clock - first.checkedClock < 5,
              first.checkedAt.isFinite, second.checkedAt.isFinite, first.checkedAt <= second.checkedAt,
              second.checkedAt <= now.timeIntervalSince1970, now.timeIntervalSince1970 - first.checkedAt < 5 else { return nil }
        return LocalPolicyEvidence(challenge: challenge, scopeDigest: scope, activeProfileDigest: profile,
            checkedAt: first.checkedAt, checkedClock: first.checkedClock, expiresClock: first.checkedClock + 6,
            dedicatedPortVerified: true, listenerVerified: true, runtimeStable: true, surgeOwner: first.owner,
            systemProxyEndpoint: first.systemProxyEndpoint)
    }
}
