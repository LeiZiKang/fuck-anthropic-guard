import Foundation
import Security
import Darwin

/// Unverified metadata only chooses whether to run the existing full check.
/// It never grants an enclosing identity or a trust exemption.
enum EnclosingIdentityValidation {
    static func requiresFullCheck(runningID: String, runningTeam: String,
                                  enclosingID: String?, enclosingTeam: String?, approved: Set<String>) -> Bool {
        guard !runningID.isEmpty, !runningTeam.isEmpty,
              let enclosingID, !enclosingID.isEmpty, let enclosingTeam, !enclosingTeam.isEmpty else { return true }
        if approved.contains(runningID) || approved.contains(enclosingID) { return true }
        if runningTeam == "Q6L2SF6YDW" && runningID.hasPrefix("com.anthropic.") { return true }
        if enclosingID == "com.anthropic.claudefordesktop" { return true }
        if FilterScope.trustedInfrastructure(team: runningTeam, identifier: runningID, signatureValid: true)
            || FilterScope.trustedInfrastructure(team: enclosingTeam, identifier: enclosingID, signatureValid: true) { return true }
        return false
    }

    static func metadataChanged(initialID: String?, initialTeam: String?, finalID: String, finalTeam: String) -> Bool {
        guard let initialID, let initialTeam else { return false }
        return initialID != finalID || initialTeam != finalTeam
    }
}

enum EnclosingIdentityValidationError: Error { case metadataChanged }

struct VerifiedFilterVendorConfig {
    let uid: uid_t
    let endpoint: ProxyEndpoint
    let approved: [String]
    let profileDigest: String
    let scopeDigest: String

    static func parse(_ vendor: [String: Any]?) throws -> VerifiedFilterVendorConfig {
        guard let uid = FilterScope.ownerUID(vendor?["ownerUID"] as? NSNumber) else {
            throw NSError(domain: "CCWFilter", code: 1, userInfo: [NSLocalizedDescriptionKey: "Missing owner UID"])
        }
        guard let address = vendor?["proxyAddress"] as? String,
              let port = vendor?["proxyPort"] as? String,
              let kind = vendor?["proxyKind"] as? String,
              let endpoint = ProxyEndpoint.parse(address: address, port: port, kind: kind) else {
            throw NSError(domain: "CCWFilter", code: 3, userInfo: [NSLocalizedDescriptionKey: "Expected local proxy endpoint required"])
        }
        let approved = vendor?["protectedBundleIDs"] as? [String] ?? []
        guard approved.count <= 128, approved.allSatisfy(FilterDecisionState.validBundleID) else {
            throw NSError(domain: "CCWFilter", code: 2, userInfo: [NSLocalizedDescriptionKey: "Invalid protected-app scope"])
        }
        guard vendor?["fixedRelayPolicy"] == nil else {
            throw NSError(domain: "CCWFilter", code: 5)
        }
        guard let profileDigest = vendor?["expectedProfileDigest"] as? String,
              profileDigest.count == 64, profileDigest.utf8.allSatisfy({ (48...57).contains($0) || (97...102).contains($0) }),
              let exits = vendor?["expectedExits"] as? [String], !exits.isEmpty,
              exits.count <= 16, exits.allSatisfy({ IPAddress.normalize($0) == $0 }) else {
            throw NSError(domain: "CCWFilter", code: 4, userInfo: [NSLocalizedDescriptionKey: "Trusted policy evidence configuration required"])
        }
        return VerifiedFilterVendorConfig(
            uid: uid, endpoint: endpoint, approved: approved,
            profileDigest: profileDigest,
            scopeDigest: PolicyEvidenceVerifier.scope(proxy: endpoint, bundles: approved, exits: exits)
        )
    }
}

/// Kernel audit-token signature and ancestry verifier for outbound socket flows.
struct FilterSourceIdentifier {
    private let signingRequirements = SigningRequirementCache()

    private func descendantOfOfficial(pid: Int32, uid: UInt32) -> Bool {
        VerifiedAncestry.containsOfficialParent(of: pid, uid: uid) { candidate in
            func info() -> proc_bsdinfo? {
                var value = proc_bsdinfo()
                let size = Int32(MemoryLayout<proc_bsdinfo>.stride)
                guard proc_pidinfo(candidate, PROC_PIDTBSDINFO, 0, &value, size) == size else { return nil }
                return value
            }
            guard let before = info(), before.pbi_uid == uid else { return nil }
            var code: SecCode?
            let expression = "anchor apple generic and certificate leaf[subject.OU] = \"Q6L2SF6YDW\" and (identifier \"com.anthropic.claude-code\" or identifier \"com.anthropic.claudefordesktop\")"
            var signed = false
            if candidate != pid,
               SecCodeCopyGuestWithAttributes(nil, [kSecGuestAttributePid as String: NSNumber(value: candidate)] as CFDictionary, [], &code) == errSecSuccess,
               let code, let requirement = signingRequirements.requirement(expression) {
                signed = SecCodeCheckValidity(code, [], requirement) == errSecSuccess
            }
            guard let after = info(), before.pbi_ppid == after.pbi_ppid, before.pbi_uid == after.pbi_uid else { return nil }
            return AncestryNode(pid: candidate, parent: Int32(before.pbi_ppid), uid: before.pbi_uid,
                startedBefore: before.pbi_start_tvsec * 1_000_000 + before.pbi_start_tvusec,
                startedAfter: after.pbi_start_tvsec * 1_000_000 + after.pbi_start_tvusec, officialSignature: signed)
        }
    }

    func identify(_ token: Data?, ownerUID: uid_t?, approved: Set<String>, cached: FilterSourceIdentity?) throws -> FilterSourceIdentity? {
        guard let token, token.count == MemoryLayout<audit_token_t>.size else { return nil }
        let uid = token.withUnsafeBytes { ccw_audit_euid($0.baseAddress, $0.count) }
        if let owner = ownerUID, uid != owner {
            return FilterSourceIdentity(uid: uid, bundleID: "", official: false, infrastructure: false)
        }
        if let cached, cached.requiresProtectedRoute { return cached }
        let pid = token.withUnsafeBytes { ccw_audit_pid($0.baseAddress, $0.count) }
        let descendant = uid == ownerUID && descendantOfOfficial(pid: pid, uid: uid)
        let unknown = FilterSourceIdentity(uid: uid, bundleID: "", official: descendant, infrastructure: false)
        var code: SecCode?
        guard SecCodeCopyGuestWithAttributes(nil, [kSecGuestAttributeAudit as String: token] as CFDictionary, [], &code) == errSecSuccess,
              let code else { return unknown }
        var staticCode: SecStaticCode?
        var information: CFDictionary?
        let signingInformationFlags = SecCSFlags(rawValue: kSecCSSigningInformation)
        guard SecCodeCopyStaticCode(code, [], &staticCode) == errSecSuccess, let staticCode,
              SecCodeCopySigningInformation(staticCode, signingInformationFlags, &information) == errSecSuccess,
              let info = information as? [String: Any] else { return unknown }
        let signingID = info[kSecCodeInfoIdentifier as String] as? String ?? ""
        let team = info[kSecCodeInfoTeamIdentifier as String] as? String ?? ""
        var url: CFURL?
        _ = SecCodeCopyPath(staticCode, [], &url)
        let path = (url as URL?)?.path ?? ""
        let parts = (path as NSString).pathComponents
        let appPath = parts.firstIndex(where: { $0.hasSuffix(".app") }).map { NSString.path(withComponents: Array(parts[...$0])) }
        let generalAnchor = signingRequirements.requirement("anchor apple generic")
        let signedIdentity = generalAnchor.map { SecCodeCheckValidity(code, [], $0) == errSecSuccess } == true
        var bundleID = signedIdentity ? signingID : ""
        var postValidationInfo: CFDictionary?
        let postValidation = signedIdentity && SecCodeCopySigningInformation(staticCode, signingInformationFlags, &postValidationInfo) == errSecSuccess
            ? postValidationInfo as? [String: Any] : nil
        let controlUtility = RunningIdentityAttribution.isVerifiedControlUtility(signatureValid: signedIdentity,
            runningID: signingID, runningTeam: team,
            verifiedID: postValidation?[kSecCodeInfoIdentifier as String] as? String,
            verifiedTeam: postValidation?[kSecCodeInfoTeamIdentifier as String] as? String)
        let anthropicAnchor = signingRequirements.requirement("anchor apple generic and certificate leaf[subject.OU] = \"Q6L2SF6YDW\"")
        let verifiedShipIt = DesktopSelfUpdatePolicy.isVerifiedShipIt(signingID: signingID, team: team, signatureValid: signedIdentity)
            && postValidation?[kSecCodeInfoIdentifier as String] as? String == signingID
            && postValidation?[kSecCodeInfoTeamIdentifier as String] as? String == team
            && anthropicAnchor.map { SecCodeCheckValidity(code, [], $0) == errSecSuccess } == true
        if verifiedShipIt {
            return FilterSourceIdentity(uid: uid, bundleID: signingID, official: false, infrastructure: false, trustedHost: false)
        }
        if signedIdentity, !controlUtility, let generalAnchor, let appPath {
            var enclosing: SecStaticCode?
            if SecStaticCodeCreateWithPath(URL(fileURLWithPath: appPath) as CFURL, [], &enclosing) == errSecSuccess,
               let enclosing {
                var candidateInfo: CFDictionary?
                let candidateRead = SecCodeCopySigningInformation(enclosing, signingInformationFlags, &candidateInfo)
                let candidate = candidateRead == errSecSuccess ? candidateInfo as? [String: Any] : nil
                let candidateID = candidate?[kSecCodeInfoIdentifier as String] as? String
                let candidateTeam = candidate?[kSecCodeInfoTeamIdentifier as String] as? String
                var verifiedInformation: CFDictionary?
                let metadata = candidateID == signingID && candidateTeam == team
                    && SecCodeCopySigningInformation(staticCode, signingInformationFlags, &verifiedInformation) == errSecSuccess
                    ? verifiedInformation as? [String: Any] : nil
                let keepRunningIdentity = RunningIdentityAttribution.canRetain(signatureValid: signedIdentity,
                    runningID: signingID, runningTeam: team,
                    verifiedID: metadata?[kSecCodeInfoIdentifier as String] as? String,
                    verifiedTeam: metadata?[kSecCodeInfoTeamIdentifier as String] as? String,
                    enclosingID: candidateID, enclosingTeam: candidateTeam)
                if !keepRunningIdentity && (ownerUID == nil || EnclosingIdentityValidation.requiresFullCheck(runningID: signingID, runningTeam: team,
                    enclosingID: candidateID, enclosingTeam: candidateTeam, approved: approved)) {
                    var enclosingInfo: CFDictionary?
                    if SecStaticCodeCheckValidity(enclosing, [], generalAnchor) == errSecSuccess,
                       SecCodeCopySigningInformation(enclosing, signingInformationFlags, &enclosingInfo) == errSecSuccess,
                       let metadata = enclosingInfo as? [String: Any], let finalTeam = metadata[kSecCodeInfoTeamIdentifier as String] as? String,
                       let identifier = metadata[kSecCodeInfoIdentifier as String] as? String {
                        if EnclosingIdentityValidation.metadataChanged(initialID: candidateID, initialTeam: candidateTeam,
                            finalID: identifier, finalTeam: finalTeam) { throw EnclosingIdentityValidationError.metadataChanged }
                        if finalTeam == team { bundleID = identifier }
                    }
                }
            }
        }
        let expression = "anchor apple generic and certificate leaf[subject.OU] = \"Q6L2SF6YDW\""
        let official = team == "Q6L2SF6YDW" && (signingID.hasPrefix("com.anthropic.") || bundleID == "com.anthropic.claudefordesktop")
            && signingRequirements.requirement(expression).map { SecCodeCheckValidity(code, [], $0) == errSecSuccess } == true
        let infrastructure = FilterScope.trustedInfrastructure(team: team, identifier: bundleID, signatureValid: signedIdentity)
        let trustedHost = signingID == "com.leizikang.claude-connection-watcher"
            && signingRequirements.requirement(FilterConstants.hostRequirement).map { SecCodeCheckValidity(code, [], $0) == errSecSuccess } == true
        let verifiedDesktop = official && bundleID == DesktopSelfUpdatePolicy.desktopBundleID
        return FilterSourceIdentity(uid: uid, bundleID: bundleID,
                                    official: official || descendant,
                                    infrastructure: infrastructure, trustedHost: trustedHost,
                                    verifiedAnthropicDesktop: verifiedDesktop)
    }
}
