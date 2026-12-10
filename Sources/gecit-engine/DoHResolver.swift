import Foundation
import GecitCore

/// Resolves names over DNS-over-HTTPS so the ISP resolver's answers are never used for Discord.
actor DoHResolver {
    struct Entry {
        let addresses: [String]
        let expires: Date
    }

    private let provider: DoHProvider
    private let includeIPv6: Bool
    private let session: URLSession
    private var cache: [String: Entry] = [:]
    private var inflight: [String: Task<[String], Error>] = [:]
    private let stats: EngineStats

    init(provider: DoHProvider, includeIPv6: Bool, stats: EngineStats) {
        self.provider = provider
        self.includeIPv6 = includeIPv6
        self.stats = stats
        let cfg = URLSessionConfiguration.ephemeral
        // Never let the resolver itself go through the system proxy (our own PAC).
        cfg.connectionProxyDictionary = [
            kCFNetworkProxiesHTTPEnable as String: 0,
            kCFNetworkProxiesHTTPSEnable as String: 0,
            kCFNetworkProxiesProxyAutoConfigEnable as String: 0,
            kCFNetworkProxiesSOCKSEnable as String: 0,
        ]
        cfg.timeoutIntervalForRequest = 4
        cfg.httpMaximumConnectionsPerHost = 2
        cfg.urlCache = nil
        session = URLSession(configuration: cfg)
    }

    func flush() {
        cache.removeAll()
    }

    func resolve(_ host: String) async throws -> [String] {
        let key = host.lowercased()
        if let hit = cache[key], hit.expires > Date() { return hit.addresses }
        if let running = inflight[key] { return try await running.value }
        let task = Task { try await self.lookup(key) }
        inflight[key] = task
        defer { inflight[key] = nil }
        return try await task.value
    }

    private func lookup(_ host: String) async throws -> [String] {
        var answers = try await query(host, .a)
        if includeIPv6 {
            answers += (try? await query(host, .aaaa)) ?? []
        }
        guard !answers.isEmpty else {
            stats.dnsFailed()
            throw EngineError.dns("\(host): yanıt yok")
        }
        let ttl = TimeInterval(min(max(answers.map(\.ttl).min() ?? 60, 30), 1800))
        let addrs = answers.map(\.address)
        // Süresi dolan kayıtlar silinir; native köprüde her genel ad buradan geçtiği için
        // önbellek uzun oturumda sınırsız büyümesin.
        if cache.count >= 512 { let now = Date(); cache = cache.filter { $0.value.expires > now } }
        if cache.count >= 2048 { cache.removeAll() }
        cache[host] = Entry(addresses: addrs, expires: Date().addingTimeInterval(ttl))
        stats.dnsResolved()
        return addrs
    }

    private func query(_ host: String, _ type: DNSMessage.RecordType) async throws -> [DNSMessage.Answer] {
        var lastError: Error = EngineError.dns("DoH erişilemedi")
        for url in provider.endpoints {
            var req = URLRequest(url: url)
            req.httpMethod = "POST"
            req.setValue("application/dns-message", forHTTPHeaderField: "Content-Type")
            req.setValue("application/dns-message", forHTTPHeaderField: "Accept")
            req.httpBody = Data(DNSMessage.query(name: host, type: type))
            do {
                let (data, resp) = try await session.data(for: req)
                guard (resp as? HTTPURLResponse)?.statusCode == 200 else {
                    lastError = EngineError.dns("DoH HTTP \((resp as? HTTPURLResponse)?.statusCode ?? 0)")
                    continue
                }
                return try DNSMessage.parse(Array(data), type: type)
            } catch {
                lastError = error
            }
        }
        stats.dnsFailed()
        throw lastError
    }
}

enum EngineError: Error, CustomStringConvertible {
    case dns(String)
    case connect(String)
    case badRequest(String)

    var description: String {
        switch self {
        case .dns(let m): "DNS: \(m)"
        case .connect(let m): "Bağlantı: \(m)"
        case .badRequest(let m): "İstek: \(m)"
        }
    }
}
