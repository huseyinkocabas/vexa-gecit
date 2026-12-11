import Foundation
import GecitCore

/// Counters only. No host names of non-Discord traffic, no payloads.
final class EngineStats: @unchecked Sendable {
    private let lock = NSLock()
    private let started = Date()
    private var active = 0
    private var total = 0
    private var failed = 0
    private var desynced = 0
    private var bytesUp: UInt64 = 0
    private var bytesDown: UInt64 = 0
    private var dnsOK = 0
    private var dnsFail = 0
    private var lastError: String?
    private var nativeRequests = 0
    private var nativeStages: [String: Int] = [:]
    func nativeRequest(stage: RobloxStage) {
        locked { nativeRequests += 1; nativeStages[stage.rawValue, default: 0] += 1 }
    }

    private func locked(_ body: () -> Void) { lock.lock(); body(); lock.unlock() }

    func opened() { locked { active += 1; total += 1 } }
    func closed() { locked { active -= 1 } }
    func failure(_ message: String) { locked { failed += 1; lastError = message } }
    func didDesync() { locked { desynced += 1 } }
    func up(_ n: Int) { locked { bytesUp += UInt64(n) } }
    func down(_ n: Int) { locked { bytesDown += UInt64(n) } }
    func dnsResolved() { locked { dnsOK += 1 } }
    func dnsFailed() { locked { dnsFail += 1 } }

    func json(strategy: Strategy, provider: DoHProvider, robloxStrategy: Strategy? = nil, nativeEnabled: Bool? = nil) -> Data {
        lock.lock(); defer { lock.unlock() }
        let dict: [String: Any] = [
            "version": Gecit.appVersion,
            "pid": Int(getpid()),
            "strategy": strategy.rawValue,
            "robloxStrategy": robloxStrategy.map { $0.rawValue as Any } ?? NSNull(),
            "nativeEnabled": nativeEnabled.map { $0 as Any } ?? NSNull(),
            "nativeRequests": nativeRequests,
            "nativeStages": nativeStages,
            "doh": provider.rawValue,
            "uptime": Int(Date().timeIntervalSince(started)),
            "active": active,
            "total": total,
            "failed": failed,
            "desynced": desynced,
            "bytesUp": bytesUp,
            "bytesDown": bytesDown,
            "dnsOK": dnsOK,
            "dnsFail": dnsFail,
            "lastError": lastError ?? NSNull(),
        ]
        return (try? JSONSerialization.data(withJSONObject: dict, options: [.sortedKeys])) ?? Data("{}".utf8)
    }
}

enum Log {
    nonisolated(unsafe) static var verbose = false
    /// --log-file ile verilen dosya; yoksa ayrıntılı satırlar stderr'e gider.
    nonisolated(unsafe) private static var file: FileHandle?
    private static let lock = NSLock()
    /// Dosya bu boyutu geçerse baştan başlanır (tanılama kaydı, arşiv değil).
    private static let maxFileBytes: UInt64 = 4 * 1024 * 1024

    /// Ayrıntılı kaydı yalnızca kullanıcıya ait (0600) bir dosyaya yönlendirir.
    static func openFile(_ path: String) -> Bool {
        let fd = open(path, O_WRONLY | O_CREAT | O_APPEND | O_NOFOLLOW | O_CLOEXEC, 0o600)
        guard fd >= 0 else { return false }
        file = FileHandle(fileDescriptor: fd, closeOnDealloc: true)
        return true
    }

    static func info(_ s: @autoclosure () -> String) {
        guard verbose else { return }
        let line = Data("\(stamp()) [gecit-engine] \(s())\n".utf8)
        lock.lock(); defer { lock.unlock() }
        if let file {
            if let size = try? file.seekToEnd(), size > maxFileBytes { try? file.truncate(atOffset: 0) }
            try? file.write(contentsOf: line)
        } else {
            FileHandle.standardError.write(line)
        }
    }

    private static func stamp() -> String {
        var tv = timeval(); gettimeofday(&tv, nil)
        var t = tm(); var secs = tv.tv_sec; localtime_r(&secs, &t)
        return String(format: "%02d:%02d:%02d.%03d", t.tm_hour, t.tm_min, t.tm_sec, Int(tv.tv_usec / 1000))
    }

    static func warn(_ s: String) {
        FileHandle.standardError.write(Data("[gecit-engine] UYARI: \(s)\n".utf8))
    }
}
