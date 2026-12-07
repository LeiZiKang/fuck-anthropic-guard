import Foundation
import Network
import OSLog

/// One task owns its completion and metrics. Late callbacks from a cancelled
/// task cannot supply evidence for a later request on the reused session.
private final class ProbeAttempt: @unchecked Sendable {
    let completed = DispatchSemaphore(value: 0)
    let metricsReady = DispatchSemaphore(value: 0)
    private let lock = NSLock()
    private var ip: String?
    private var metrics: URLSessionTaskMetrics?
    private var errorCode = 0
    private var statusCode = 0
    func finish(data: Data?, response: URLResponse?, error: Error?) {
        lock.lock()
        errorCode = (error as NSError?)?.code ?? 0
        statusCode = (response as? HTTPURLResponse)?.statusCode ?? 0
        if error == nil, statusCode == 200, let data, data.count <= 128,
           let text = String(data: data, encoding: .utf8) {
            ip = IPAddress.normalize(text.trimmingCharacters(in: .whitespacesAndNewlines))
        }
        lock.unlock(); completed.signal()
    }
    func put(_ value: URLSessionTaskMetrics?) {
        lock.lock(); metrics = value; lock.unlock(); metricsReady.signal()
    }
    func snapshot() -> (String?, URLSessionTaskMetrics?, Int, Int) {
        lock.lock(); defer { lock.unlock() }; return (ip, metrics, errorCode, statusCode)
    }
}

private final class ProbeDelegate: NSObject, URLSessionTaskDelegate {
    private let lock = NSLock()
    private var attempts: [Int: ProbeAttempt] = [:]
    func register(_ attempt: ProbeAttempt, for task: URLSessionTask) {
        lock.lock(); attempts[task.taskIdentifier] = attempt; lock.unlock()
    }
    func remove(_ task: URLSessionTask) {
        lock.lock(); attempts.removeValue(forKey: task.taskIdentifier); lock.unlock()
    }
    func urlSession(_ session: URLSession, task: URLSessionTask, didFinishCollecting metrics: URLSessionTaskMetrics) {
        deliver(metrics, for: task)
    }
    func deliver(_ metrics: URLSessionTaskMetrics?, for task: URLSessionTask) {
        lock.lock(); let attempt = attempts[task.taskIdentifier]; lock.unlock()
        attempt?.put(metrics)
    }
    func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
                    newRequest request: URLRequest, completionHandler: @escaping (URLRequest?) -> Void) { completionHandler(nil) }
}

/// Confined to LiveModel's serial probeQueue. Reuses transport, never an IP
/// response or expired evidence. Every request retains all original checks.
final class GuardProbe {
    private struct Transport {
        let endpoint: ProxyEndpoint
        let owner: ProcessIdentity
        let context: String
        let session: URLSession
        let delegate: ProbeDelegate
    }
    private var transport: Transport?
    private let log = Logger(subsystem: "com.leizikang.claude-connection-watcher", category: "ProbeDiagnostics")
    private var lastFailure: String?
    private var lastFailureAt: TimeInterval = -.infinity
    deinit { transport?.session.invalidateAndCancel() }
    func reset() { transport?.session.invalidateAndCancel(); transport = nil }
    private func failure(_ reason: String, began: TimeInterval, error: Int = 0, status: Int = 0) -> RegionReport? {
        reset()
        let now = LeaseClock.now
        if lastFailure != reason || now - lastFailureAt >= 30 {
            lastFailure = reason; lastFailureAt = now
            let elapsed = now - began
            log.notice("probe failed stage=\(reason, privacy: .public) duration=\(elapsed, privacy: .public) error=\(error, privacy: .public) status=\(status, privacy: .public)")
        }
        return nil
    }
    func collect(endpoint: ProxyEndpoint, owner: ProcessIdentity, context: String) -> RegionReport? {
        let began = LeaseClock.now
        guard KernelIdentity.verifiedSurge(owner) else { return failure("surge-signature", began: began) }
        if transport?.endpoint != endpoint || transport?.owner != owner || transport?.context != context {
            reset()
            guard let config = ProxyTransportConfiguration.make(endpoint: endpoint) else { return failure("configuration", began: began) }
            config.timeoutIntervalForRequest = 8; config.timeoutIntervalForResource = 8
            config.requestCachePolicy = .reloadIgnoringLocalAndRemoteCacheData
            let delegate = ProbeDelegate()
            transport = Transport(endpoint: endpoint, owner: owner, context: context,
                session: URLSession(configuration: config, delegate: delegate, delegateQueue: nil), delegate: delegate)
        }
        guard let transport else { return failure("missing-session", began: began) }
        let attempt = ProbeAttempt()
        var request = URLRequest(url: URL(string: "https://api.ipify.org/")!)
        request.cachePolicy = .reloadIgnoringLocalAndRemoteCacheData
        request.setValue("no-cache, no-store", forHTTPHeaderField: "Cache-Control")
        let task = transport.session.dataTask(with: request) { data, response, error in
            attempt.finish(data: data, response: response, error: error)
        }
        transport.delegate.register(attempt, for: task)
        defer { transport.delegate.remove(task); task.cancel() }
        task.resume()
        guard attempt.completed.wait(timeout: .now() + 9) == .success else { return failure("completion-timeout", began: began) }
        guard attempt.metricsReady.wait(timeout: .now() + 1) == .success else { return failure("metrics-timeout", began: began) }
        let (ip, metrics, error, status) = attempt.snapshot()
        guard let ip else { return failure("http-or-body", began: began, error: error, status: status) }
        guard let metrics, !metrics.transactionMetrics.isEmpty else { return failure("empty-metrics", began: began) }
        guard KernelIdentity.capture(owner.pid) == owner else { return failure("owner-changed", began: began) }
        for metric in metrics.transactionMetrics {
            guard metric.isProxyConnection, metric.resourceFetchType == .networkLoad,
                  IPAddress.normalize(metric.remoteAddress ?? "") == endpoint.address, metric.remotePort == Int(endpoint.port),
                  let number = metric.localPort, let local = UInt16(exactly: number) else { return failure("proxy-path", began: began) }
            guard ccw_owns_loopback_socket(owner.pid, endpoint.port, local, 0) == 1 else { return failure("socket-owner", began: began) }
        }
        if lastFailure != nil { log.notice("probe recovered with fresh network response"); lastFailure = nil }
        return RegionReport(checkedAt: Date(), ipv6Available: nil,
            observations: [RegionObservation(path: .system, country: nil, failure: nil, exitAddress: ip)], proxyOwner: owner)
    }
}

extension GuardProbe {
    /// Offline regression: sessions/tasks are created but never resumed.
    static func checkCallbackIsolation(_ check: (Bool, String) -> Void) {
        let delegate = ProbeDelegate()
        let config = URLSessionConfiguration.ephemeral
        let session = URLSession(configuration: config, delegate: delegate, delegateQueue: nil)
        defer { session.invalidateAndCancel() }
        let old = session.dataTask(with: URL(string: "https://example.invalid/")!)
        let current = session.dataTask(with: URL(string: "https://example.invalid/")!)
        let a = ProbeAttempt(), b = ProbeAttempt()
        delegate.register(a, for: old); delegate.register(b, for: current)
        delegate.deliver(nil, for: old)
        check(a.metricsReady.wait(timeout: .now()) == .success, "metrics delivered to owning probe task")
        check(b.metricsReady.wait(timeout: .now()) == .timedOut, "old task cannot satisfy newer probe metrics")
        delegate.remove(old)
        delegate.deliver(nil, for: old)
        check(a.metricsReady.wait(timeout: .now()) == .timedOut, "removed task ignores late metrics")
        delegate.deliver(nil, for: current)
        check(b.metricsReady.wait(timeout: .now()) == .success, "current probe receives its own metrics")
        check(b.snapshot().1 == nil, "missing metrics remain invalid despite callback arrival")
        let response = HTTPURLResponse(url: URL(string: "https://example.invalid/")!, statusCode: 200, httpVersion: "HTTP/1.1", headerFields: nil)!
        a.finish(data: Data("192.0.2.1".utf8), response: response, error: nil)
        check(a.snapshot().0 == "192.0.2.1" && b.snapshot().0 == nil, "probe IP result is never reused by next task")
        var redirected = true
        delegate.urlSession(session, task: current, willPerformHTTPRedirection: response,
            newRequest: URLRequest(url: URL(string: "https://example.invalid/redirect")!)) { redirected = $0 != nil }
        check(!redirected, "reused probe session still refuses redirects")
        delegate.remove(current)
    }
}
