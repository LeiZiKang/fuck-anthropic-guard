import Foundation
import Security
import Darwin

/// Immutable compiled rules only; no process identity or trust verdict is cached.
/// Flow identity checks can run outside the policy queue; compilation is locked.
final class SigningRequirementCache {
    private var values: [String: SecRequirement] = [:]
    private let lock = NSLock()
    func requirement(_ expression: String) -> SecRequirement? {
        lock.lock(); defer { lock.unlock() }
        if let cached = values[expression] { return cached }
        var value: SecRequirement?
        guard SecRequirementCreateWithString(expression as CFString, [], &value) == errSecSuccess,
              let value else { return nil }
        if values.count < 8 { values[expression] = value }
        return value
    }
}

enum KernelIdentity {
    static func capture(_ pid: Int32) -> ProcessIdentity? {
        guard pid > 1 else { return nil }
        var info = proc_bsdinfo()
        let size = Int32(MemoryLayout<proc_bsdinfo>.stride)
        guard proc_pidinfo(pid, PROC_PIDTBSDINFO, 0, &info, size) == size, info.pbi_status != UInt32(SZOMB) else { return nil }
        var path = [CChar](repeating: 0, count: Int(MAXPATHLEN) * 4)
        guard proc_pidpath(pid, &path, UInt32(path.count)) > 0 else { return nil }
        return ProcessIdentity(pid: pid, effectiveUID: info.pbi_uid,
                               startSeconds: info.pbi_start_tvsec, startMicroseconds: info.pbi_start_tvusec,
                               executablePath: String(cString: path))
    }

    static func lineage(_ pid: Int32, owner: uid_t) -> [CapturedProcessLink]? {
        var current = pid
        var visited = Set<Int32>()
        var result: [CapturedProcessLink] = []
        for _ in 0..<64 {
            if current <= 1 { return result }
            guard visited.insert(current).inserted, let identity = capture(current) else { return nil }
            if identity.effectiveUID != owner { return result }
            var info = proc_bsdinfo()
            let size = Int32(MemoryLayout<proc_bsdinfo>.stride)
            guard proc_pidinfo(current, PROC_PIDTBSDINFO, 0, &info, size) == size,
                  capture(current) == identity else { return nil }
            result.append(CapturedProcessLink(identity: identity, parent: Int32(info.pbi_ppid)))
            current = Int32(info.pbi_ppid)
        }
        return nil
    }

    static func verified(_ identity: ProcessIdentity, requirement text: String) -> Bool {
        guard capture(identity.pid) == identity else { return false }
        var code: SecCode?
        var requirement: SecRequirement?
        return SecCodeCopyGuestWithAttributes(nil, [kSecGuestAttributePid as String: NSNumber(value: identity.pid)] as CFDictionary, [], &code) == errSecSuccess
            && SecRequirementCreateWithString(text as CFString, [], &requirement) == errSecSuccess
            && code.map { SecCodeCheckValidity($0, [], requirement) == errSecSuccess } == true
            && capture(identity.pid) == identity
    }

    static func verifiedSurge(_ identity: ProcessIdentity) -> Bool {
        verified(identity, requirement: "anchor apple generic and identifier \"com.nssurge.surge-mac\" and certificate leaf[subject.OU] = \"YCKFLA6N72\"")
    }
}

func captureProcessIdentity(pid: Int32) -> ProcessIdentity? {
    guard geteuid() != 0, let identity = KernelIdentity.capture(pid), identity.effectiveUID == geteuid() else { return nil }
    return identity
}
