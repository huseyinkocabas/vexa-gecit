import Foundation
import GecitCore

public struct EngineHealth: Codable, Equatable, Sendable {
    public var pid: Int
    public var strategy: String
    public var robloxStrategy: String?
    public var nativeEnabled: Bool?
    public var nativeRequests: Int?
    public var nativeStages: [String: Int]?
    public var uptime: Int
    public var active: Int
    public var total: Int
    public var failed: Int
    public var desynced: Int
    public var bytesUp: UInt64
    public var bytesDown: UInt64
    public var dnsOK: Int
    public var dnsFail: Int
    public var lastError: String?
}

/// Launches and supervises the user-level engine process.
public final class EngineController: @unchecked Sendable {
    public enum Failure: Error, CustomStringConvertible {
        case binaryMissing(String)
        case noFreePort
        case startTimeout(String)
        case exited(Int32, String)

        public var description: String {
            switch self {
            case .binaryMissing(let p): "Motor dosyası bulunamadı: \(p)"
            case .noFreePort: "47321–47330 arasında boş port yok."
            case .startTimeout(let log): "Motor zamanında hazır olmadı. \(log)"
            case .exited(let code, let log): "Motor kapandı (kod \(code)). \(log)"
            }
        }
    }

    public let binaryURL: URL
    public private(set) var port: UInt16 = Gecit.defaultPort
    private let token = UUID().uuidString
    private var process: Process?
    private let lock = NSLock()
    private var stderrTail = ""
    private var expectingExit = false
    /// Called on an unexpected exit (crash, kill). Not called after `stop()`.
    public var onUnexpectedExit: (@Sendable (Int32) -> Void)?

    private lazy var session: URLSession = {
        let cfg = URLSessionConfiguration.ephemeral
        cfg.connectionProxyDictionary = [kCFNetworkProxiesHTTPEnable as String: 0, kCFNetworkProxiesProxyAutoConfigEnable as String: 0]
        cfg.timeoutIntervalForRequest = 3
        return URLSession(configuration: cfg)
    }()

    public init(binaryURL: URL) {
        self.binaryURL = binaryURL
    }

    public var isRunning: Bool {
        lock.lock(); defer { lock.unlock() }
        return process?.isRunning == true
    }

    public static func isPortFree(_ port: UInt16) -> Bool {
        let fd = socket(AF_INET, SOCK_STREAM, 0)
        guard fd >= 0 else { return false }
        defer { close(fd) }
        // Same reuse semantics as the engine's listener, so TIME_WAIT leftovers don't count as busy.
        var one: Int32 = 1
        setsockopt(fd, SOL_SOCKET, SO_REUSEADDR, &one, socklen_t(MemoryLayout<Int32>.size))
        var addr = sockaddr_in()
        addr.sin_family = sa_family_t(AF_INET)
        addr.sin_port = port.bigEndian
        addr.sin_addr.s_addr = inet_addr(Gecit.loopbackHost)
        return withUnsafePointer(to: &addr) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { bind(fd, $0, socklen_t(MemoryLayout<sockaddr_in>.size)) == 0 }
        }
    }

    /// Starts the engine and waits for its READY line.
    public func start(strategy: Strategy, provider: DoHProvider, includeIPv6: Bool, discordEnabled: Bool = true, robloxEnabled: Bool = false, nativeBridge: Bool = false, verboseLog: URL? = nil) async throws {
        try Task.checkCancellation()
        stop()
        guard FileManager.default.isExecutableFile(atPath: binaryURL.path) else { throw Failure.binaryMissing(binaryURL.path) }
        guard let free = Gecit.allowedPorts.first(where: Self.isPortFree) else { throw Failure.noFreePort }
        port = free

        let p = Process()
        p.executableURL = binaryURL
        var args = ["--port", String(free), "--strategy", strategy.rawValue, "--doh", provider.rawValue, "--parent-pid", String(getpid())]
        if includeIPv6 { args.append("--ipv6") }
        if !discordEnabled { args.append("--no-discord") }
        if robloxEnabled { args.append("--roblox") }
        if nativeBridge { args.append("--native-bridge") }
        if let verboseLog {
            // Tanılama: bağlantı başına ayrıntılı kayıt (hedef ad, süre, bayt, kapanış nedeni).
            try? FileManager.default.createDirectory(at: verboseLog.deletingLastPathComponent(), withIntermediateDirectories: true)
            args += ["--verbose", "--log-file", verboseLog.path]
        }
        p.arguments = args
        p.environment = ["GECIT_TOKEN": token, "PATH": "/usr/bin:/bin"]
        let out = Pipe(), err = Pipe()
        p.standardOutput = out
        p.standardError = err
        p.standardInput = FileHandle.nullDevice

        let ready = AsyncStream<Bool> { cont in
            out.fileHandleForReading.readabilityHandler = { h in
                let d = h.availableData
                if d.isEmpty { h.readabilityHandler = nil; cont.finish(); return }
                if String(decoding: d, as: UTF8.self).contains("READY") { cont.yield(true) }
            }
        }
        err.fileHandleForReading.readabilityHandler = { [weak self] h in
            let d = h.availableData
            if d.isEmpty { h.readabilityHandler = nil; return }
            guard let self else { return }
            self.lock.lock()
            self.stderrTail = String((self.stderrTail + String(decoding: d, as: UTF8.self)).suffix(600))
            self.lock.unlock()
        }
        p.terminationHandler = { [weak self] proc in
            guard let self else { return }
            self.lock.lock()
            let expected = self.expectingExit || self.process !== proc
            self.lock.unlock()
            if !expected { self.onUnexpectedExit?(proc.terminationStatus) }
        }

        lock.withLock { expectingExit = false; process = p }
        try p.run()

        let gotReady = await withTaskGroup(of: Bool.self) { group in
            group.addTask { for await r in ready { return r }; return false }
            group.addTask { try? await Task.sleep(nanoseconds: 5_000_000_000); return false }
            let first = await group.next() ?? false
            group.cancelAll()
            return first
        }
        guard gotReady else {
            let tail = lastLog
            stop()
            if !p.isRunning, p.terminationStatus != 0 { throw Failure.exited(p.terminationStatus, tail) }
            throw Failure.startTimeout(tail)
        }
        try Task.checkCancellation()
    }

    /// Çalışan motorun PID'i; yoksa nil.
    public var processIdentifier: Int32? {
        lock.lock(); defer { lock.unlock() }
        guard let p = process, p.isRunning else { return nil }
        return p.processIdentifier
    }

    public var lastLog: String {
        lock.lock(); defer { lock.unlock() }
        return stderrTail.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    public func stop() {
        lock.lock()
        let p = process
        expectingExit = true
        process = nil
        lock.unlock()
        guard let p, p.isRunning else { return }
        p.terminate()
        let deadline = Date().addingTimeInterval(1.5)
        while p.isRunning && Date() < deadline { usleep(20_000) }
        if p.isRunning { kill(p.processIdentifier, SIGKILL) }
    }

    private func control(_ path: String) async throws -> Data {
        var req = URLRequest(url: URL(string: "http://\(Gecit.loopbackHost):\(port)\(path)")!)
        req.setValue(token, forHTTPHeaderField: "X-Gecit-Token")
        let (data, resp) = try await session.data(for: req)
        guard (resp as? HTTPURLResponse)?.statusCode == 200 else { throw URLError(.badServerResponse) }
        return data
    }

    public func health() async -> EngineHealth? {
        guard let data = try? await control("/health") else { return nil }
        return try? JSONDecoder().decode(EngineHealth.self, from: data)
    }

    public func setStrategy(_ s: Strategy) async throws {
        _ = try await control("/strategy?name=\(s.rawValue)")
    }

    public func setRobloxStrategy(_ s: Strategy) async throws {
        _ = try await control("/roblox-strategy?name=\(s.rawValue)")
    }

    public func setNativeActive(_ active: Bool) async throws {
        _ = try await control("/native/active?enabled=\(active ? 1 : 0)")
    }

    public func attachNativeClient(pid: Int32) async throws {
        _ = try await control("/native/client?pid=\(pid)")
    }

    public func flushDNS() async {
        _ = try? await control("/flush")
    }
}
