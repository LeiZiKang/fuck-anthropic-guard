import Foundation

/// Confined to the provider state queue. Never evict a living or unknown identity.
struct ProtectedIdentityCache<Value> {
    private var entries: [Data: Value] = [:]
    let limit: Int
    private(set) var reclaimed = 0
    private(set) var overflows = 0
    init(limit: Int = 4096) { self.limit = max(0, limit) }
    var count: Int { entries.count }
    var isFull: Bool { count >= limit }
    var keys: [Data] { Array(entries.keys) }
    subscript(_ key: Data) -> Value? { entries[key] }
    mutating func insert(_ value: Value, for key: Data) -> Bool {
        guard entries[key] != nil || !isFull else { overflows += 1; return false }
        entries[key] = value; return true
    }
    /// Inputs must come from exact-token ESRCH, never age, PID alone or LRU.
    mutating func removeConfirmedRetired(_ keys: [Data]) {
        for key in keys where entries.removeValue(forKey: key) != nil { reclaimed += 1 }
    }
    mutating func removeAll() { entries.removeAll() }
}

struct AncestryNode {
    let pid: Int32
    let parent: Int32
    let uid: UInt32
    let startedBefore: UInt64
    let startedAfter: UInt64
    let officialSignature: Bool
}

enum VerifiedAncestry {
    /// Every link must be stable and same-user. Names are never considered.
    static func containsOfficialParent(of pid: Int32, uid: UInt32, read: (Int32) -> AncestryNode?) -> Bool {
        var current = pid
        var seen = Set<Int32>()
        var chain: [AncestryNode] = []
        for depth in 0..<16 {
            guard current > 1, seen.insert(current).inserted, let node = read(current), node.pid == current,
                  node.uid == uid, node.startedBefore == node.startedAfter else { return false }
            if let child = chain.last, node.startedBefore > child.startedBefore { return false }
            chain.append(node)
            if depth > 0 && node.officialSignature {
                return chain.allSatisfy { old in
                    guard let fresh = read(old.pid) else { return false }
                    return fresh.parent == old.parent && fresh.uid == old.uid
                        && fresh.startedBefore == old.startedBefore && fresh.startedAfter == old.startedAfter
                        && fresh.officialSignature == old.officialSignature
                }
            }
            current = node.parent
        }
        return false
    }
}

/// Kernel lineage captured before delaying attribution. A reparented/exited or
/// replaced ancestor must not turn a previously Claude-linked request unscoped.
struct CapturedProcessLink: Equatable {
    let identity: ProcessIdentity
    let parent: Int32
}

enum FlowLineageConsistency {
    static func valid(_ before: [CapturedProcessLink]?, _ after: [CapturedProcessLink]?) -> Bool {
        guard let before, let after, !before.isEmpty else { return false }
        return before == after
    }
}
