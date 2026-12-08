import Foundation

enum GuardianTimer {
    static func repeating(_ interval: TimeInterval, _ body: @escaping () -> Void) -> Timer {
        let timer = Timer(timeInterval: interval, repeats: true) { _ in body() }
        RunLoop.main.add(timer, forMode: .common)
        return timer
    }
}

// Notification throttling is presentation-only: enforcement never waits for it.
struct SafetyAlertGate {
    private var unsafeSince: TimeInterval?
    private var lastAlert: TimeInterval?
    private var recoveredSince: TimeInterval?
    private var episodeAlerted = false
    private var lastUrgent = false

    mutating func update(monitoring: Bool, safe: Bool, now: TimeInterval = ProcessInfo.processInfo.systemUptime, urgent: Bool = false) -> Bool {
        guard now.isFinite else { return false }
        guard monitoring else { unsafeSince = nil; recoveredSince = nil; episodeAlerted = false; return false }
        if safe {
            unsafeSince = nil
            if recoveredSince == nil { recoveredSince = now }
            if now - (recoveredSince ?? now) >= 30 { episodeAlerted = false; lastUrgent = false }
            return false
        }
        recoveredSince = nil
        if unsafeSince == nil || now < unsafeSince! { unsafeSince = now }
        // Transient route checks remain visible in the UI; only their banner waits.
        // A missing filter response bypasses this presentation delay.
        guard urgent || now - unsafeSince! >= 3 else { return false }
        // A lost filter is more serious than a confirmed block; notify this escalation once.
        let escalation = urgent && !lastUrgent
        guard (!episodeAlerted && (lastAlert == nil || now - lastAlert! >= 120)) || escalation else { return false }
        episodeAlerted = true; lastUrgent = urgent; lastAlert = now
        return true
    }
}

enum GuardPresentation {
    static func isSafe(monitoring: Bool, routeMatched: Bool, probeFresh: Bool, active: Bool, blocking: Bool) -> Bool {
        monitoring && routeMatched && probeFresh && active && !blocking
    }
}

/// Protection state is confined here. No lease callback waits for the AppKit run loop.
enum GuardControlQueue {
    private static let key = DispatchSpecificKey<Bool>()
    static let queue: DispatchQueue = {
        let q = DispatchQueue(label: "Guard.Control", qos: .userInitiated)
        q.setSpecific(key: key, value: true)
        return q
    }()
    static var isCurrent: Bool { _ = queue; return DispatchQueue.getSpecific(key: key) == true }
    static func sync<T>(_ body: () -> T) -> T { isCurrent ? body() : queue.sync(execute: body) }
    static func repeating(_ interval: TimeInterval, _ body: @escaping () -> Void) -> DispatchSourceTimer {
        let timer = DispatchSource.makeTimerSource(queue: queue)
        timer.schedule(deadline: .now() + interval, repeating: interval, leeway: .milliseconds(30))
        timer.setEventHandler(handler: body)
        timer.resume()
        return timer
    }
}

/// A stalled UI retains one latest repaint, never a backlog of obsolete green/red states.
final class LatestUIUpdate {
    private let lock = NSLock()
    private let delivery: DispatchQueue
    private let delay: TimeInterval
    private var next: (() -> Void)?
    private var scheduled = false

    init(delivery: DispatchQueue = .main, delay: TimeInterval = 0.2) {
        self.delivery = delivery
        self.delay = delay
    }

    func submit(_ body: @escaping () -> Void) {
        lock.lock()
        next = body
        if scheduled { lock.unlock(); return }
        scheduled = true
        lock.unlock()
        delivery.asyncAfter(deadline: .now() + delay) { [weak self] in
            guard let self else { return }
            self.lock.lock()
            let action = self.next
            self.next = nil
            self.scheduled = false
            self.lock.unlock()
            action?()
        }
    }
}

struct ProtectionInterruptionHistory {
    struct Entry { let clock: TimeInterval; let date: Date; let reason: String }
    private(set) var entries: [Entry] = []
    private var wasSafe = false
    private var recoveredClock: TimeInterval?

    mutating func update(monitoring: Bool, safe: Bool, reason: String, clock: TimeInterval, now: Date) {
        guard clock.isFinite else { return }
        entries.removeAll { clock < $0.clock || clock - $0.clock >= 600 }
        if monitoring && wasSafe && !safe {
            entries.append(Entry(clock: clock, date: now, reason: reason))
            if entries.count > 50 { entries.removeFirst(entries.count - 50) }
        }
        if monitoring && safe && !wasSafe && !entries.isEmpty { recoveredClock = clock }
        if !monitoring || !safe { recoveredClock = nil }
        wasSafe = monitoring && safe
    }

    func recentlyRecovered(safe: Bool, clock: TimeInterval) -> Bool {
        safe && recoveredClock.map { clock >= $0 && clock - $0 < 60 } == true
    }
}
