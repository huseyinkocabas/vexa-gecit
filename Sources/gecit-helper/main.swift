import Foundation
import GecitCore

// gecit-helper: tiny root LaunchDaemon. Its only job is turning the system PAC setting
// on (pointing at the local engine) and off again. It accepts commands only from the
// user who installed it, and undoes its change when that user's app disconnects.

setvbuf(stdout, nil, _IOLBF, 0)
signal(SIGPIPE, SIG_IGN)
// Atomic journal replacements must be private from the moment they are created.
umask(0o077)

func log(_ s: String) {
    let ts = ISO8601DateFormatter().string(from: Date())
    FileHandle.standardError.write(Data("\(ts) \(s)\n".utf8))
}

var allowedUID: uid_t?
var argv = CommandLine.arguments.dropFirst().makeIterator()
while let a = argv.next() {
    if a == "--uid", let v = argv.next().flatMap(UInt32.init) { allowedUID = v }
}
guard getuid() == 0 else { log("root olarak çalışmalı"); exit(1) }
guard let allowedUID else { log("--uid gerekli"); exit(1) }

/// All state changes go through this serial queue.
final class Controller: @unchecked Sendable {
    let queue = DispatchQueue(label: "gecit.helper")
    private var snapshots: [String: ServiceSnapshot] = [:]
    private var leaseHolder: Int32?   // client fd that enabled the PAC

    init() {
        loadState()
        if !snapshots.isEmpty {
            // Left over from a crash, reboot or helper restart: nobody holds a lease now.
            log("önceki çalışmadan kalan ayar bulundu, geri alınıyor")
            disable()
        }
    }

    private func loadState() {
        guard let data = FileManager.default.contents(atPath: Gecit.Helper.statePath),
              let list = try? JSONDecoder().decode([ServiceSnapshot].self, from: data) else { return }
        snapshots = Dictionary(list.map { ($0.serviceID, $0) }, uniquingKeysWith: { a, _ in a })
    }

    private func saveState() throws {
        let fm = FileManager.default
        if snapshots.isEmpty {
            if fm.fileExists(atPath: Gecit.Helper.statePath) { try fm.removeItem(atPath: Gecit.Helper.statePath) }
            return
        }
        try fm.createDirectory(atPath: Gecit.Helper.stateDirectory, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o755])
        let data = try JSONEncoder().encode(Array(snapshots.values))
        try data.write(to: URL(fileURLWithPath: Gecit.Helper.statePath), options: [.atomic])
        try fm.setAttributes([.posixPermissions: 0o600], ofItemAtPath: Gecit.Helper.statePath)
        let handle = try FileHandle(forWritingTo: URL(fileURLWithPath: Gecit.Helper.statePath))
        defer { try? handle.close() }
        try handle.synchronize()
    }

    func status() -> HelperResponse {
        do {
            let services = try ProxySettings.list()
            let ours = services.filter { $0.state.pacEnabled && Gecit.isOwnedPACURL($0.state.pacURL) }
            return HelperResponse(ok: true, pacActive: !ours.isEmpty, services: ours.map(\.name))
        } catch {
            return HelperResponse(ok: false, error: "\(error)")
        }
    }

    func enable(port: UInt16?, fd: Int32) -> HelperResponse {
        guard let port, Gecit.allowedPorts.contains(port) else {
            return HelperResponse(ok: false, error: "izin verilmeyen port")
        }
        do {
            let list = try ProxySettings.apply(url: Gecit.pacURL(port: port), existing: snapshots) { journal in
                snapshots = journal
                try saveState()
            }
            leaseHolder = fd
            log("PAC etkin: \(list.map(\.name).joined(separator: ", "))")
            return HelperResponse(ok: true, pacActive: !list.isEmpty, services: list.map(\.name))
        } catch {
            // Never leave a half-applied state behind.
            _ = disable()
            return HelperResponse(ok: false, error: "\(error)")
        }
    }

    @discardableResult
    func disable() -> HelperResponse {
        do {
            let touched = try ProxySettings.restore(snapshots: snapshots)
            // Delete the journal only after restore was successfully committed/applied.
            let old = snapshots
            snapshots = [:]
            do { try saveState() } catch { snapshots = old; throw error }
            leaseHolder = nil
            if !touched.isEmpty { log("PAC geri alındı: \(touched.joined(separator: ", "))") }
            return HelperResponse(ok: true, pacActive: false, services: touched)
        } catch {
            return HelperResponse(ok: false, error: "\(error)")
        }
    }

    func clientGone(fd: Int32) {
        guard leaseHolder == fd else { return }
        log("uygulama bağlantısı koptu; ayar geri alınıyor")
        disable()
    }

    func handle(_ req: HelperRequest, fd: Int32) -> HelperResponse {
        switch req.op {
        case .hello, .status: status()
        case .enable: enable(port: req.port, fd: fd)
        case .disable, .repair: disable()
        }
    }
}

let controller = Controller()

// MARK: Socket server

unlink(Gecit.Helper.socketPath)
let listenFD = socket(AF_UNIX, SOCK_STREAM, 0)
guard listenFD >= 0 else { log("socket: \(errno)"); exit(1) }
var addr = sockaddr_un()
addr.sun_family = sa_family_t(AF_UNIX)
withUnsafeMutableBytes(of: &addr.sun_path) { raw in
    let bytes = Array(Gecit.Helper.socketPath.utf8)
    raw.copyBytes(from: bytes.prefix(raw.count - 1))
}
let bound = withUnsafePointer(to: &addr) { $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { bind(listenFD, $0, socklen_t(MemoryLayout<sockaddr_un>.size)) } }
guard bound == 0 else { log("bind: \(errno)"); exit(1) }
// World-connectable, but every connection is checked with getpeereid below.
chmod(Gecit.Helper.socketPath, 0o666)
guard listen(listenFD, 8) == 0 else { log("listen: \(errno)"); exit(1) }
log("hazır (sürüm \(Gecit.Helper.version), izinli uid \(allowedUID))")

func serve(_ fd: Int32) {
    var uid: uid_t = 0, gid: gid_t = 0
    guard getpeereid(fd, &uid, &gid) == 0, uid == allowedUID || uid == 0 else {
        log("yetkisiz bağlantı reddedildi (uid \(uid))")
        close(fd)
        return
    }
    var pending = Data()
    var buf = [UInt8](repeating: 0, count: 4096)
    while true {
        let n = read(fd, &buf, buf.count)
        if n <= 0 { break }
        pending.append(contentsOf: buf[..<n])
        if pending.count > 64 * 1024 { break }
        while let nl = pending.firstIndex(of: 0x0A) {
            let line = pending[pending.startIndex..<nl]
            pending.removeSubrange(pending.startIndex...nl)
            let response: HelperResponse
            if let req = try? JSONDecoder().decode(HelperRequest.self, from: line) {
                response = controller.queue.sync { controller.handle(req, fd: fd) }
            } else {
                response = HelperResponse(ok: false, error: "geçersiz istek")
            }
            var out = (try? JSONEncoder().encode(response)) ?? Data("{\"ok\":false}".utf8)
            out.append(0x0A)
            _ = out.withUnsafeBytes { write(fd, $0.baseAddress, out.count) }
        }
    }
    controller.queue.sync { controller.clientGone(fd: fd) }
    close(fd)
}

while true {
    let fd = accept(listenFD, nil, nil)
    if fd < 0 { if errno == EINTR { continue }; log("accept: \(errno)"); continue }
    var one: Int32 = 1
    setsockopt(fd, SOL_SOCKET, SO_NOSIGPIPE, &one, socklen_t(MemoryLayout<Int32>.size))
    Thread.detachNewThread { serve(fd) }
}
