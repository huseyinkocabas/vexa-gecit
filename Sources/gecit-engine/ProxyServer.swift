import Foundation
import Network
import AppKit
import GecitCore

struct EngineConfig {
    var port: UInt16
    var strategy: Strategy
    var provider: DoHProvider
    var includeIPv6: Bool
    var allowAnyHost: Bool
    var token: String
    var scope = ServiceScope()
    var nativeBridge = false
}

/// Mutable runtime settings shared across connections.
final class RuntimeSettings: @unchecked Sendable {
    private let lock = NSLock()
    private var _strategy: Strategy
    private var _robloxStrategy: Strategy
    private var _nativeEnabled = true
    var nativeEnabled: Bool {
        get { lock.lock(); defer { lock.unlock() }; return _nativeEnabled }
        set { lock.lock(); _nativeEnabled = newValue; lock.unlock() }
    }
    init(strategy: Strategy) { _strategy = strategy; _robloxStrategy = strategy }
    var robloxStrategy: Strategy {
        get { lock.lock(); defer { lock.unlock() }; return _robloxStrategy }
        set { lock.lock(); _robloxStrategy = newValue; lock.unlock() }
    }
    var strategy: Strategy {
        get { lock.lock(); defer { lock.unlock() }; return _strategy }
        set { lock.lock(); _strategy = newValue; lock.unlock() }
    }
}

final class ProxyServer {
    private let config: EngineConfig
    private let settings: RuntimeSettings
    private let stats = EngineStats()
    private let resolver: DoHResolver
    private let pac: Data
    private var listener: NWListener?
    private var ownerWatch: DispatchSourceProcess?
    private var clientWatch: DispatchSourceProcess?
    private var nativeClientPID: Int32?
    private let queue = DispatchQueue(label: "gecit.listener")
    /// Eşzamanlı oturum üst sınırı: dosya tanıtıcılarının tükenip yeni bağlantıların
    /// reddedilmesini önler. Her oturum istemci + hedef olmak üzere iki tanıtıcı kullanır.
    let maxSessions: Int = {
        var l = rlimit()
        guard getrlimit(RLIMIT_NOFILE, &l) == 0 else { return 100 }
        // Dinleyici, DoH ve günlük için pay bırak; kalanın yarısı (istemci + hedef).
        return max(16, min(1024, (Int(clamping: l.rlim_cur) - 64) / 2))
    }()
    private let sessionLock = NSLock()
    private var sessionCount = 0

    func reserveSession() -> Bool {
        sessionLock.lock(); defer { sessionLock.unlock() }
        guard sessionCount < maxSessions else { return false }
        sessionCount += 1
        return true
    }

    func releaseSession() {
        sessionLock.lock(); sessionCount -= 1; sessionLock.unlock()
    }

    init(config: EngineConfig) {
        self.config = config
        settings = RuntimeSettings(strategy: config.strategy)
        resolver = DoHResolver(provider: config.provider, includeIPv6: config.includeIPv6, stats: stats)
        pac = Data(PAC.script(port: config.port, suffixes: config.scope.suffixes, exactHosts: config.scope.exactHosts).utf8)
    }

    func start(onReady: @escaping () -> Void, onFailure: @escaping (Error) -> Void) throws {
        let tcp = NWProtocolTCP.Options()
        tcp.noDelay = true
        let params = NWParameters(tls: nil, tcp: tcp)
        params.allowLocalEndpointReuse = true
        // Loopback only: never reachable from the LAN.
        params.requiredLocalEndpoint = NWEndpoint.hostPort(host: .ipv4(.loopback), port: NWEndpoint.Port(rawValue: config.port)!)
        let listener = try NWListener(using: params)
        listener.newConnectionHandler = { [weak self] conn in self?.accept(conn) }
        listener.stateUpdateHandler = { state in
            switch state {
            case .ready: onReady()
            case .failed(let e): onFailure(e)
            default: break
            }
        }
        self.listener = listener
        listener.start(queue: queue)
    }

    private func accept(_ client: NWConnection) {
        guard reserveSession() else {
            stats.failure("eşzamanlı bağlantı sınırı aşıldı")
            client.cancel()
            return
        }
        let session = ClientSession(client: client, server: self)
        session.start()
    }

    // MARK: Accessors for sessions

    var strategy: Strategy { settings.strategy }
    func strategy(for host: String) -> Strategy {
        RobloxDomains.matches(host) ? settings.robloxStrategy : settings.strategy
    }
    var engineStats: EngineStats { stats }
    var dns: DoHResolver { resolver }
    var pacData: Data { pac }
    var engineConfig: EngineConfig { config }
    var nativeEnabled: Bool { settings.nativeEnabled }
    func route(_ host: String) -> ServiceScope.Route {
        config.scope.route(host, nativeBridge: config.nativeBridge, nativeActive: settings.nativeEnabled)
    }

    /// A Roblox process may outlive Geçit. Its private proxy becomes an ordinary
    /// direct relay on owner death, and exits when that exact Roblox process exits.
    func watchNativeOwner(_ pid: Int32) {
        let watch = DispatchSource.makeProcessSource(identifier: pid, eventMask: .exit, queue: .main)
        watch.setEventHandler { [weak self] in
            guard let self else { return }
            self.settings.nativeEnabled = false
            if self.nativeClientPID == nil {
                DispatchQueue.main.asyncAfter(deadline: .now() + 30) { [weak self] in
                    if self?.nativeClientPID == nil { exit(0) }
                }
            }
        }
        watch.resume()
        ownerWatch = watch
        if kill(pid, 0) != 0 { settings.nativeEnabled = false }
    }

    private func attachNativeClient(_ pid: Int32) {
        let isRoblox = NSRunningApplication(processIdentifier: pid)?.bundleIdentifier == "com.roblox.RobloxPlayer"
        let watch = DispatchSource.makeProcessSource(identifier: pid, eventMask: .exit, queue: .main)
        watch.setEventHandler { [weak self] in
            guard let self, self.nativeClientPID == pid else { return }
            // RobloxMenuBar, kapanan Player'ı birkaç saniye içinde aynı proxy ortamıyla yeniden
            // açabiliyor; köprü bu ardılı ~6 sn boyunca bekler, yoksa ölü porta bağlanırdı.
            if isRoblox { self.findRobloxSuccessor(excluding: pid, attempts: 20) }
            else { exit(0) }
        }
        watch.resume()
        clientWatch?.cancel()
        clientWatch = watch
        nativeClientPID = pid
        if kill(pid, 0) != 0 { exit(0) }
    }

    private func findRobloxSuccessor(excluding oldPID: Int32, attempts: Int) {
        // Player can replace itself during its launch/update lifecycle. Preserve
        // the relay for a successor rather than leaving its inherited proxy dead.
        if let successor = NSRunningApplication.runningApplications(withBundleIdentifier: "com.roblox.RobloxPlayer")
            .first(where: { $0.processIdentifier != oldPID && !$0.isTerminated }) {
            attachNativeClient(successor.processIdentifier)
        } else if attempts > 0 {
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) { [weak self] in
                guard let self, self.nativeClientPID == oldPID else { return }
                self.findRobloxSuccessor(excluding: oldPID, attempts: attempts - 1)
            }
        } else { exit(0) }
    }

    /// Uzunluk dışında, içerikten bağımsız sürede karşılaştırır.
    static func constantTimeEqual(_ a: String, _ b: String) -> Bool {
        let x = Array(a.utf8), y = Array(b.utf8)
        guard x.count == y.count else { return false }
        var diff: UInt8 = 0
        for i in 0..<x.count { diff |= x[i] ^ y[i] }
        return diff == 0
    }

    func control(path: String, query: [String: String], token: String?) -> (Int, String, Data) {
        guard let token, Self.constantTimeEqual(token, config.token) else {
            return (403, "text/plain", Data("forbidden\n".utf8))
        }
        switch path {
        case "/health":
            return (200, "application/json", stats.json(strategy: settings.strategy, provider: config.provider,
                                                       robloxStrategy: config.scope.robloxEnabled ? settings.robloxStrategy : nil,
                                                       nativeEnabled: config.nativeBridge ? settings.nativeEnabled : nil))
        case "/native/active":
            guard config.nativeBridge, let enabled = query["enabled"], ["0", "1"].contains(enabled) else {
                return (400, "text/plain", Data())
            }
            settings.nativeEnabled = enabled == "1"
            return (200, "text/plain", Data("ok\n".utf8))
        case "/native/client":
            guard config.nativeBridge, let raw = query["pid"], let pid = Int32(raw), pid > 1, kill(pid, 0) == 0 else {
                return (400, "text/plain", Data())
            }
            DispatchQueue.main.async { [weak self] in self?.attachNativeClient(pid) }
            return (200, "text/plain", Data("ok\n".utf8))
        case "/strategy":
            guard let name = query["name"], let s = Strategy(rawValue: name) else {
                return (400, "text/plain", Data("unknown strategy\n".utf8))
            }
            settings.strategy = s
            Log.info("strateji: \(s.rawValue)")
            return (200, "application/json", stats.json(strategy: s, provider: config.provider))
        case "/flush":
            Task { await resolver.flush() }
            return (200, "text/plain", Data("ok\n".utf8))
        case "/roblox-strategy":
            guard config.scope.robloxEnabled, let name = query["name"], let s = Strategy(rawValue: name) else {
                return (400, "text/plain", Data("unknown strategy or disabled service\n".utf8))
            }
            settings.robloxStrategy = s
            return (200, "text/plain", Data("ok\n".utf8))
        case "/quit":
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.1) { exit(0) }
            return (200, "text/plain", Data("bye\n".utf8))
        default:
            return (404, "text/plain", Data("not found\n".utf8))
        }
    }
}

/// One accepted client connection: parse the request head, then either serve a local
/// resource or tunnel to the origin.
final class ClientSession {
    private let client: NWConnection
    private unowned let server: ProxyServer
    private let queue = DispatchQueue(label: "gecit.session")
    private var buffer = [UInt8]()
    private var upstream: NWConnection?
    /// Kurulmakta olan hedef bağlantısı; istemci bu sırada koparsa finish() onu da iptal eder.
    private var connecting: NWConnection?
    /// Bir yön kapandıktan sonra diğer yönün kapanması için tanınan süre.
    private static let halfCloseTimeout: DispatchTimeInterval = .seconds(60)
    private var closed = false
    private var halfClosed = 0
    private var connectionStrategy: Strategy = .tlsRecordSNI
    private static let maxHead = 16 * 1024
    /// İstek başlığının tamamı bu süre içinde gelmezse bağlantı kapanır (slowloris).
    private static let headTimeout: DispatchTimeInterval = .seconds(10)
    private var headDone = false
    private var flightPending = [UInt8]()
    private var flightDone = false

    // Ayrıntılı kayıt (--verbose): bağlantı başına hedef, süre, bayt ve kapanış nedeni.
    private static let idLock = NSLock()
    nonisolated(unsafe) private static var nextID = 0
    private let id: Int = {
        idLock.lock(); defer { idLock.unlock() }
        nextID += 1
        return nextID
    }()
    private let openedAt = DispatchTime.now()
    private var target = "-"
    private var bytesUp = 0
    private var bytesDown = 0
    private var firstDownMs: Int?
    private var closeNote: String?

    private func elapsedMs(since t: DispatchTime? = nil) -> Int {
        Int((DispatchTime.now().uptimeNanoseconds - (t ?? openedAt).uptimeNanoseconds) / 1_000_000)
    }

    private func note(_ reason: String) {
        if closeNote == nil { closeNote = reason }
    }

    init(client: NWConnection, server: ProxyServer) {
        self.client = client
        self.server = server
    }

    func start() {
        server.engineStats.opened()
        client.stateUpdateHandler = { [self] state in
            if case .failed = state { finish() }
            if case .cancelled = state { finish() }
        }
        client.start(queue: queue)
        queue.asyncAfter(deadline: .now() + Self.headTimeout) { [self] in
            if !headDone && !closed { note("istek başlığı zaman aşımı"); finish() }
        }
        readHead()
    }

    private func finish() {
        guard !closed else { return }
        closed = true
        if headDone {
            let first = firstDownMs.map { "\($0) ms" } ?? "yok"
            Log.info("#\(id) kapandı \(target) süre=\(elapsedMs()) ms ↑\(bytesUp) ↓\(bytesDown) ilk-yanıt=\(first) neden=\(closeNote ?? "iptal/hata")")
        }
        client.cancel()
        upstream?.cancel()
        connecting?.cancel()
        connecting = nil
        server.engineStats.closed()
        server.releaseSession()
    }

    private func readHead() {
        client.receive(minimumIncompleteLength: 1, maximumLength: 8192) { [self] data, _, done, error in
            if closed { return }
            if let data { buffer += data }
            if let end = headEnd() {
                headDone = true
                handle(head: Array(buffer[..<end]), rest: Array(buffer[(end + 4)...]))
            } else if done || error != nil || buffer.count > Self.maxHead {
                finish()
            } else {
                readHead()
            }
        }
    }

    private func headEnd() -> Int? {
        guard buffer.count >= 4 else { return nil }
        for i in 0...(buffer.count - 4) where buffer[i] == 13 && buffer[i + 1] == 10 && buffer[i + 2] == 13 && buffer[i + 3] == 10 {
            return i
        }
        return nil
    }

    private func respond(_ code: Int, _ type: String, _ body: Data) {
        let reason = [200: "OK", 400: "Bad Request", 403: "Forbidden", 404: "Not Found", 502: "Bad Gateway"][code] ?? "Error"
        note("yerel yanıt \(code)")
        var head = "HTTP/1.1 \(code) \(reason)\r\nContent-Type: \(type)\r\nContent-Length: \(body.count)\r\nCache-Control: no-store\r\nConnection: close\r\n\r\n"
        if code == 502 { head = head.replacingOccurrences(of: "Connection: close", with: "Proxy-Connection: close\r\nConnection: close") }
        client.send(content: Data(head.utf8) + body, isComplete: true, completion: .contentProcessed { [self] _ in finish() })
    }

    private func handle(head: [UInt8], rest: [UInt8]) {
        guard let text = String(bytes: head, encoding: .utf8) else { return respond(400, "text/plain", Data()) }
        let lines = text.components(separatedBy: "\r\n")
        let parts = lines[0].split(separator: " ", maxSplits: 2).map(String.init)
        guard parts.count == 3 else { return respond(400, "text/plain", Data()) }
        let method = parts[0], target = parts[1]
        var headers: [String: String] = [:]
        for line in lines.dropFirst() {
            guard let c = line.firstIndex(of: ":") else { continue }
            headers[line[..<c].lowercased()] = line[line.index(after: c)...].trimmingCharacters(in: .whitespaces)
        }

        if method == "CONNECT" {
            guard let (host, port) = splitHostPort(target, defaultPort: 443),
                  AddressPolicy.isValidHostSyntax(host) else { return respond(400, "text/plain", Data()) }
            return tunnel(host: host, port: port, initial: rest, connectReply: true)
        }

        if target.hasPrefix("/") {
            // Local resource: PAC (public) or control endpoints (token required).
            // DNS rebinding: başka bir ad üzerinden gelen tarayıcı isteklerine yanıt verme.
            if let h = headers["host"], !isLoopbackHostHeader(h) {
                return respond(403, "text/plain", Data())
            }
            let comps = URLComponents(string: "http://x" + target)
            let path = comps?.path ?? target
            if method == "GET", path == Gecit.pacPath {
                return respond(200, "application/x-ns-proxy-autoconfig", server.pacData)
            }
            var query: [String: String] = [:]
            comps?.queryItems?.forEach { query[$0.name] = $0.value }
            let (code, type, body) = server.control(path: path, query: query, token: headers["x-gecit-token"])
            return respond(code, type, body)
        }

        // Absolute-form plain HTTP request for a supported service.
        // Yol ve sorgu yüzde kodlu biçimde kalır: %0d%0a gibi diziler çözülüp yanıt ya da
        // hedef başlığına CR/LF olarak eklenemez.
        guard let url = URLComponents(string: target), url.scheme?.lowercased() == "http",
              let rawHost = url.percentEncodedHost, !rawHost.isEmpty,
              let port = UInt16(exactly: url.port ?? 80) else {
            return respond(400, "text/plain", Data())
        }
        let host = rawHost.hasPrefix("[") && rawHost.hasSuffix("]") ? String(rawHost.dropFirst().dropLast()) : rawHost
        guard AddressPolicy.isValidHostSyntax(host) else { return respond(400, "text/plain", Data()) }
        var originForm = url.percentEncodedPath.isEmpty ? "/" : url.percentEncodedPath
        if let q = url.percentEncodedQuery { originForm += "?" + q }
        guard !originForm.utf8.contains(where: { $0 < 0x21 || $0 == 0x7F }) else {
            return respond(400, "text/plain", Data())
        }
        if server.route(host) == .protected {
            // Redirect supported plaintext requests locally so their Host headers do
            // not travel over the filtered path.
            let location = "https://\(host)\(originForm)"
            let head = "HTTP/1.1 301 Moved Permanently\r\nLocation: \(location)\r\nContent-Length: 0\r\nConnection: close\r\n\r\n"
            client.send(content: Data(head.utf8), isComplete: true, completion: .contentProcessed { [self] _ in finish() })
            return
        }
        var rewritten = "\(method) \(originForm) \(parts[2])\r\n"
        for line in lines.dropFirst() where !line.lowercased().hasPrefix("proxy-") && !line.isEmpty {
            rewritten += line + "\r\n"
        }
        rewritten += "\r\n"
        tunnel(host: host, port: port, initial: Array(rewritten.utf8) + rest, connectReply: false)
    }

    private func isLoopbackHostHeader(_ value: String) -> Bool {
        let p = server.engineConfig.port
        return ["127.0.0.1", "127.0.0.1:\(p)", "localhost", "localhost:\(p)"].contains(value.lowercased())
    }

    private func splitHostPort(_ s: String, defaultPort: UInt16) -> (String, UInt16)? {
        if s.hasPrefix("[") {
            guard let close = s.firstIndex(of: "]") else { return nil }
            let host = String(s[s.index(after: s.startIndex)..<close])
            let rest = s[s.index(after: close)...]
            let port: UInt16?
            if rest.isEmpty { port = defaultPort }
            else if rest.hasPrefix(":") { port = UInt16(rest.dropFirst()) }
            else { return nil }
            return port.map { (host, $0) }
        }
        let parts = s.split(separator: ":")
        if parts.count == 2, let p = UInt16(parts[1]) { return (String(parts[0]), p) }
        if parts.count == 1 { return (String(parts[0]), defaultPort) }
        return nil
    }

    // MARK: Tunnel

    private func tunnel(host: String, port: UInt16, initial: [UInt8], connectReply: Bool) {
        let route = server.route(host)
        let isSupported = route == .protected
        connectionStrategy = server.strategy(for: host)
        target = "\(host):\(port)"
        Log.info("#\(id) istek \(connectReply ? "CONNECT" : "HTTP") \(target) yol=\(route) strateji=\(isSupported ? connectionStrategy.rawValue : "yok")")
        guard route != .denied || server.engineConfig.allowAnyHost else {
            server.engineStats.failure("kapsam dışı ad reddedildi")
            return respond(403, "text/plain", Data("Gecit yalnizca etkin hizmetlerin alan adlarini tasir.\n".utf8))
        }
        guard port == 443 || port == 80 || server.engineConfig.allowAnyHost else {
            return respond(403, "text/plain", Data())
        }
        let allowAny = server.engineConfig.allowAnyHost
        guard allowAny || (!AddressPolicy.isNonPublicAddress(host) && !AddressPolicy.isLoopbackName(host)) else {
            server.engineStats.failure("yerel ağ hedefi reddedildi")
            return respond(403, "text/plain", Data())
        }
        if server.engineConfig.nativeBridge { server.engineStats.nativeRequest(stage: .forHost(host)) }
        Task {
            do {
                let addrs: [String]
                if IPv4Address(host) != nil || IPv6Address(host) != nil {
                    addrs = [host]
                } else if isSupported || route == .encryptedDNS || server.engineConfig.allowAnyHost {
                    let resolved = try await server.dns.resolve(host)
                    // Genel bir ad yerel ağa çözülürse (DNS rebinding) aktarım yapılmaz.
                    addrs = allowAny ? resolved : resolved.filter { !AddressPolicy.isNonPublicAddress($0) }
                    Log.info("#\(id) DoH \(host) -> \(addrs.isEmpty ? "boş" : addrs.joined(separator: ","))")
                } else {
                    // Local names, or all native requests after Stop, use ordinary DNS.
                    addrs = [host]
                }
                queue.async { self.connect(addrs, index: 0, port: port, host: host, isSupported: isSupported, initial: initial, connectReply: connectReply) }
            } catch {
                queue.async {
                    Log.info("#\(self.id) DoH hatası \(host): \(error)")
                    self.server.engineStats.failure("\(error)")
                    self.respond(502, "text/plain", Data("\(error)\n".utf8))
                }
            }
        }
    }

    private func connect(_ addrs: [String], index: Int, port: UInt16, host: String, isSupported: Bool, initial: [UInt8], connectReply: Bool) {
        guard !closed else { return }
        guard index < addrs.count else {
            Log.info("#\(id) hedefe ulaşılamadı \(target) (\(addrs.count) adres denendi)")
            server.engineStats.failure("stage=\(RobloxStage.forHost(host).rawValue) transport=tcp cause=upstream_unreachable")
            return respond(502, "text/plain", Data("upstream unreachable\n".utf8))
        }
        let tcp = NWProtocolTCP.Options()
        tcp.noDelay = true
        tcp.connectionTimeout = 5
        let params = NWParameters(tls: nil, tcp: tcp)
        params.preferNoProxies = true
        let conn = NWConnection(host: NWEndpoint.Host(addrs[index]), port: NWEndpoint.Port(rawValue: port)!, using: params)
        var settled = false
        connecting = conn
        let dialStart = DispatchTime.now()
        conn.stateUpdateHandler = { [self] state in
            switch state {
            case .ready where !settled:
                settled = true
                connecting = nil
                guard !closed else { conn.cancel(); return }
                upstream = conn
                Log.info("#\(id) bağlandı \(addrs[index]):\(port) \(elapsedMs(since: dialStart)) ms")
                established(isSupported: isSupported, initial: initial, connectReply: connectReply)
            case .failed, .waiting:
                if !settled {
                    settled = true
                    if connecting === conn { connecting = nil }
                    Log.info("#\(id) bağlanamadı \(addrs[index]):\(port) \(elapsedMs(since: dialStart)) ms durum=\(state)")
                    conn.cancel()
                    connect(addrs, index: index + 1, port: port, host: host, isSupported: isSupported, initial: initial, connectReply: connectReply)
                } else if case .failed(let err) = state {
                    note("sunucu bağlantısı hata: \(err)")
                    finish()
                }
            case .cancelled:
                if settled, upstream === conn { finish() }
            default:
                break
            }
        }
        conn.start(queue: queue)
    }

    private func established(isSupported: Bool, initial: [UInt8], connectReply: Bool) {
        let begin = { [self] in
            pump(from: upstream!, to: client) { [self] n in
                if firstDownMs == nil { firstDownMs = elapsedMs() }
                bytesDown += n
                server.engineStats.down(n)
            }
            if isSupported && connectReply {
                startFirstFlight(initial)
            } else {
                if !initial.isEmpty { send(initial, to: upstream!) }
                pump(from: client, to: upstream!, count: countUp)
            }
        }
        if connectReply {
            client.send(content: Data("HTTP/1.1 200 Connection Established\r\n\r\n".utf8), completion: .contentProcessed { [self] err in
                if err != nil { finish() } else { begin() }
            })
        } else {
            begin()
        }
    }

    /// Collects the complete first TLS record, applies the strategy once, then gets out of the way.
    /// İlk kayıt 2 saniyede tamamlanmazsa zamanlayıcı bekleyen veriyi olduğu gibi iletir;
    /// süre yalnızca yeni veri geldiğinde değil, gerçekten dolduğunda işler.
    private func startFirstFlight(_ initial: [UInt8]) {
        flightPending = initial
        queue.asyncAfter(deadline: .now() + 2) { [self] in
            guard !flightDone, !closed, let upstream else { return }
            flightDone = true
            if !flightPending.isEmpty { send(flightPending, to: upstream) }
            flightPending = []
            // Bekleyen client.receive, geri çağrısında normal aktarıma devam eder.
        }
        continueFirstFlight()
    }

    private func continueFirstFlight() {
        guard let upstream else { return }
        switch TLSClientHello.inspect(flightPending) {
        case .complete(let length):
            flightDone = true
            let record = Array(flightPending[..<length])
            let tail = Array(flightPending[length...])
            flightPending = []
            sendDesynced(record: record, tail: tail)
            return
        case .notTLS:
            flightDone = true
            if !flightPending.isEmpty { send(flightPending, to: upstream) }
            flightPending = []
            pump(from: client, to: upstream, count: countUp)
            return
        case .needMore:
            break
        }
        client.receive(minimumIncompleteLength: 1, maximumLength: 32 * 1024) { [self] data, _, done, error in
            if closed { return }
            if flightDone {
                // Süre doldu: bu okuma artık sıradan aktarımın parçası.
                if let data, !data.isEmpty {
                    countUp(data.count)
                    upstream.send(content: data, completion: .contentProcessed { [self] err in
                        if err != nil { return finish() }
                        if done { halfClose(upstream) } else { pump(from: client, to: upstream, count: countUp) }
                    })
                } else if done || error != nil {
                    halfClose(upstream)
                } else {
                    pump(from: client, to: upstream, count: countUp)
                }
                return
            }
            if let error { note("istemci hata (ilk kayıt): \(error)"); return finish() }
            if done && data == nil { note("istemci ilk kayıttan önce kapattı"); return finish() }
            flightPending += data.map(Array.init) ?? []
            continueFirstFlight()
        }
    }

    private func sendDesynced(record: [UInt8], tail: [UInt8]) {
        let strategy = connectionStrategy
        guard let upstream else { return }
        guard let offset = TLSClientHello.splitOffset(for: strategy, record: record),
              let (a, b) = TLSClientHello.splitRecord(record, bodyOffset: offset) else {
            send(record + tail, to: upstream)
            pump(from: client, to: upstream, count: countUp)
            return
        }
        server.engineStats.didDesync()
        countUp(record.count + tail.count)
        if strategy == .tlsRecordSNITCP {
            upstream.send(content: Data(a), completion: .contentProcessed { [self] _ in
                queue.asyncAfter(deadline: .now() + .milliseconds(10)) { [self] in
                    upstream.send(content: Data(b + tail), completion: .contentProcessed { [self] err in
                        if err != nil { return finish() }
                        pump(from: client, to: upstream, count: countUp)
                    })
                }
            })
        } else {
            upstream.send(content: Data(a + b + tail), completion: .contentProcessed { [self] err in
                if err != nil { return finish() }
                pump(from: client, to: upstream, count: countUp)
            })
        }
    }

    /// Giden baytı hem genel sayaca hem bu bağlantının kaydına ekler.
    private func countUp(_ n: Int) {
        bytesUp += n
        server.engineStats.up(n)
    }

    private func send(_ bytes: [UInt8], to conn: NWConnection) {
        conn.send(content: Data(bytes), completion: .contentProcessed { [self] err in if err != nil { finish() } })
    }

    /// Plain bidirectional copy with backpressure: next read only after the write completed.
    private func pump(from src: NWConnection, to dst: NWConnection, count: @escaping (Int) -> Void) {
        src.receive(minimumIncompleteLength: 1, maximumLength: 256 * 1024) { [self] data, _, done, error in
            if closed { return }
            if let data, !data.isEmpty {
                count(data.count)
                dst.send(content: data, completion: .contentProcessed { [self] err in
                    if err != nil { return finish() }
                    if done { halfClose(dst) } else { pump(from: src, to: dst, count: count) }
                })
            } else if done || error != nil {
                let side = src === client ? "istemci" : "sunucu"
                note(error.map { "\(side) hata: \($0)" } ?? "\(side) kapattı")
                halfClose(dst)
            } else {
                pump(from: src, to: dst, count: count)
            }
        }
    }

    private func halfClose(_ dst: NWConnection) {
        dst.send(content: nil, contentContext: .finalMessage, isComplete: true, completion: .contentProcessed { _ in })
        halfClosed += 1
        if halfClosed >= 2 { finish() }
        else if halfClosed == 1 {
            queue.asyncAfter(deadline: .now() + Self.halfCloseTimeout) { [self] in
                if !closed && halfClosed < 2 { note("yarı kapalı zaman aşımı"); finish() }
            }
        }
    }
}
