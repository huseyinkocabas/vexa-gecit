import Foundation
import GecitCore

/// Talks to the root helper over its Unix socket. One persistent connection doubles as
/// the lease: if this process dies, the helper sees the socket close and reverts the PAC.
public final class HelperClient: @unchecked Sendable {
    public enum Failure: Error, CustomStringConvertible {
        case notRunning
        case io(String)
        case refused(String)

        public var description: String {
            switch self {
            case .notRunning: "Yardımcı servis çalışmıyor."
            case .io(let m): "Yardımcı ile iletişim hatası: \(m)"
            case .refused(let m): "Yardımcı isteği reddetti: \(m)"
            }
        }
    }

    private let path: String
    private var fd: Int32 = -1
    private let lock = NSLock()

    public init(path: String = Gecit.Helper.socketPath) {
        self.path = path
    }

    deinit { disconnect() }

    public var isConnected: Bool {
        lock.lock(); defer { lock.unlock() }
        return fd >= 0
    }

    public func disconnect() {
        lock.lock(); defer { lock.unlock() }
        if fd >= 0 { close(fd); fd = -1 }
    }

    private func connectLocked() throws {
        if fd >= 0 { return }
        let s = socket(AF_UNIX, SOCK_STREAM, 0)
        guard s >= 0 else { throw Failure.io("socket \(errno)") }
        var one: Int32 = 1
        setsockopt(s, SOL_SOCKET, SO_NOSIGPIPE, &one, socklen_t(MemoryLayout<Int32>.size))
        var tv = timeval(tv_sec: 10, tv_usec: 0)
        setsockopt(s, SOL_SOCKET, SO_RCVTIMEO, &tv, socklen_t(MemoryLayout<timeval>.size))
        var addr = sockaddr_un()
        addr.sun_family = sa_family_t(AF_UNIX)
        withUnsafeMutableBytes(of: &addr.sun_path) { raw in
            raw.copyBytes(from: Array(path.utf8).prefix(raw.count - 1))
        }
        let rc = withUnsafePointer(to: &addr) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { Darwin.connect(s, $0, socklen_t(MemoryLayout<sockaddr_un>.size)) }
        }
        guard rc == 0 else { close(s); throw Failure.notRunning }
        fd = s
    }

    /// Sends one request; on a broken connection reconnects once and retries.
    public func send(_ request: HelperRequest) throws -> HelperResponse {
        lock.lock(); defer { lock.unlock() }
        do {
            return try roundTripLocked(request)
        } catch Failure.io {
            if fd >= 0 { close(fd); fd = -1 }
            return try roundTripLocked(request)
        }
    }

    private func roundTripLocked(_ request: HelperRequest) throws -> HelperResponse {
        try connectLocked()
        var data = try JSONEncoder().encode(request)
        data.append(0x0A)
        let written = data.withUnsafeBytes { write(fd, $0.baseAddress, data.count) }
        guard written == data.count else { throw Failure.io("write \(errno)") }
        var line = Data()
        var byte: UInt8 = 0
        while true {
            let n = read(fd, &byte, 1)
            guard n == 1 else { throw Failure.io(n == 0 ? "bağlantı kapandı" : "read \(errno)") }
            if byte == 0x0A { break }
            line.append(byte)
            if line.count > 64 * 1024 { throw Failure.io("yanıt çok büyük") }
        }
        let resp = try JSONDecoder().decode(HelperResponse.self, from: line)
        if !resp.ok { throw Failure.refused(resp.error ?? "bilinmeyen") }
        return resp
    }

    /// Quick, connection-less probe used to decide whether installation is needed.
    public static func installedVersion(path: String = Gecit.Helper.socketPath) -> String? {
        let probe = HelperClient(path: path)
        defer { probe.disconnect() }
        return (try? probe.send(HelperRequest(op: .hello)))?.version
    }
}
