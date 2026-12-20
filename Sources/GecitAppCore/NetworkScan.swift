import Foundation
import Network
import GecitCore

// MARK: - Sonuç türleri

/// "Ağımı Tara" hangi hizmet için yapılıyor.
public enum ScanService: String, Codable, CaseIterable, Sendable {
    case discord, roblox

    public var title: String {
        switch self {
        case .discord: "Discord"
        case .roblox: "Roblox"
        }
    }

    /// DNS ve doğrudan bağlantı denemesinin yapıldığı ad.
    public var probeHost: String {
        switch self {
        case .discord: "discord.com"
        case .roblox: "www.roblox.com"
        }
    }
}

/// Tek bir TCP ya da TLS bağlantı denemesinin sonucu.
public enum ConnectOutcome: Equatable, Sendable {
    case connected(ms: Int)
    case refused
    case unreachable
    case timeout
    case reset
    case certificate
    case other(String)

    public var isConnected: Bool {
        if case .connected = self { return true }
        return false
    }

    public var milliseconds: Int? {
        if case .connected(let ms) = self { return ms }
        return nil
    }

    public var title: String {
        switch self {
        case .connected(let ms): "bağlandı (\(ms) ms)"
        case .refused: "bağlantı reddedildi"
        case .unreachable: "sunucuya ulaşılamadı"
        case .timeout: "zaman aşımı"
        case .reset: "bağlantı kesildi"
        case .certificate: "sertifika geçersiz"
        case .other(let text): text
        }
    }
}

/// Sistem DNS'inin bu ad için verdiği yanıtın değerlendirmesi.
public enum DNSFinding: String, Codable, Equatable, Sendable {
    case correct, wrongAddress, noAnswer, unknown

    public var title: String {
        switch self {
        case .correct: "Doğru adres"
        case .wrongAddress: "Yanlış adres veriyor"
        case .noAnswer: "Yanıt vermiyor"
        case .unknown: "Belirlenemedi"
        }
    }

    public var isBlocking: Bool { self == .wrongAddress || self == .noAnswer }
}

/// Doğru adrese, Geçit olmadan, olağan TLS ile bağlanma denemesinin değerlendirmesi.
public enum DirectFinding: String, Codable, Equatable, Sendable {
    case open, dpi, ipBlocked, tampered, unknown

    public var title: String {
        switch self {
        case .open: "Açık"
        case .dpi: "El sıkışmada kesiliyor (DPI)"
        case .ipBlocked: "Sunucu adresine ulaşılamıyor"
        case .tampered: "Sertifika geçersiz (araya giriliyor)"
        case .unknown: "Belirlenemedi"
        }
    }

    public var isBlocking: Bool { self == .dpi || self == .ipBlocked || self == .tampered }
}

/// Bir Geçit profilinin, geçici motor üzerinden yapılan hizmet kontrollerindeki sonucu.
public struct StrategyResult: Equatable, Sendable {
    public var strategy: Strategy
    public var passed: Int
    public var total: Int
    public var latency: Int?

    public init(strategy: Strategy, passed: Int, total: Int, latency: Int? = nil) {
        self.strategy = strategy
        self.passed = passed
        self.total = total
        self.latency = latency
    }

    public var fullyPassed: Bool { total > 0 && passed == total }
}

public struct ServiceScan: Equatable, Sendable {
    public var service: ScanService
    public var systemAddresses: [String]
    public var encryptedAddresses: [String]
    public var dns: DNSFinding
    public var direct: DirectFinding
    /// Doğrudan denemenin ham sonucu (ipucu metni için).
    public var directDetail: String
    public var profiles: [StrategyResult]
    public var recommended: Strategy?

    public init(service: ScanService, systemAddresses: [String], encryptedAddresses: [String], dns: DNSFinding,
                direct: DirectFinding, directDetail: String, profiles: [StrategyResult], recommended: Strategy?) {
        self.service = service
        self.systemAddresses = systemAddresses
        self.encryptedAddresses = encryptedAddresses
        self.dns = dns
        self.direct = direct
        self.directDetail = directDetail
        self.profiles = profiles
        self.recommended = recommended
    }

    public var summary: String {
        NetworkScanAnalysis.summary(service: service, dns: dns, direct: direct,
                                    recommended: recommended, profilesTried: !profiles.isEmpty)
    }
}

public struct HealthScan: Equatable, Sendable {
    public var interface: String?
    public var hasIPv6: Bool
    /// Discord ve Roblox dışı bir siteye doğrudan HTTPS (Apple'ın bağlantı denetimi).
    public var internet: ConnectOutcome
    /// 1.1.1.1:443'e TCP bağlantı süresinin ortancası.
    public var latencyMs: Int?
    /// Sistem DNS'inin rastgele bir ada yanıt süresi; nil ise yanıt gelmedi.
    public var systemDNSMs: Int?
    public var provider: DoHProvider
    /// Şifreli DNS sağlayıcısına erişim; bağlandıysa süreyi taşır.
    public var encryptedDNS: ConnectOutcome

    public init(interface: String?, hasIPv6: Bool, internet: ConnectOutcome, latencyMs: Int?, systemDNSMs: Int?,
                provider: DoHProvider, encryptedDNS: ConnectOutcome) {
        self.interface = interface
        self.hasIPv6 = hasIPv6
        self.internet = internet
        self.latencyMs = latencyMs
        self.systemDNSMs = systemDNSMs
        self.provider = provider
        self.encryptedDNS = encryptedDNS
    }
}

public struct NetworkScanReport: Equatable, Sendable {
    public var date: Date
    public var networkKey: String
    public var health: HealthScan
    public var services: [ServiceScan]
    /// Geçici motor başlatılamadıysa nedeni; profil denemeleri bu durumda boştur.
    public var engineError: String?

    public init(date: Date, networkKey: String, health: HealthScan, services: [ServiceScan], engineError: String?) {
        self.date = date
        self.networkKey = networkKey
        self.health = health
        self.services = services
        self.engineError = engineError
    }

    public func service(_ s: ScanService) -> ServiceScan? { services.first { $0.service == s } }

    /// Günlüğe yazılacak tek satırlık özet. Adres ve ağ adı içermez.
    public var logLine: String {
        var parts = ["internet=\(health.internet.isConnected ? "ok" : "yok")",
                     "gecikme=\(health.latencyMs.map(String.init) ?? "-")",
                     "dns=\(health.systemDNSMs.map(String.init) ?? "-")",
                     "doh=\(health.encryptedDNS.isConnected ? "ok" : "yok")"]
        for s in services {
            let profiles = s.profiles.map { "\($0.strategy.rawValue):\($0.passed)/\($0.total)" }.joined(separator: ",")
            parts.append("\(s.service.rawValue)[dns=\(s.dns.rawValue) dogrudan=\(s.direct.rawValue) profiller=\(profiles) oneri=\(s.recommended?.rawValue ?? "-")]")
        }
        if let engineError { parts.append("motor-hatasi=\(engineError)") }
        return parts.joined(separator: " ")
    }
}

// MARK: - Karar kuralları (saf, test edilir)

public enum NetworkScanAnalysis {
    /// Sistem DNS yanıtını şifreli DNS yanıtıyla ve bağlantı denemeleriyle karşılaştırır.
    /// - system: sistem DNS'inin verdiği adresler (hata ya da boş yanıtta nil)
    /// - encrypted: şifreli DNS'in verdiği adresler (erişilemediyse nil)
    /// - systemTLS: sistem adresine doğru adla TLS denemesi
    /// - encryptedTLS: şifreli DNS adresine doğru adla TLS denemesi
    public static func dnsFinding(system: [String]?, encrypted: [String]?,
                                  systemTLS: ConnectOutcome?, encryptedTLS: ConnectOutcome?) -> DNSFinding {
        let encrypted = (encrypted?.isEmpty == false) ? encrypted : nil
        guard let system, !system.isEmpty else { return encrypted == nil ? .unknown : .noAnswer }
        if system.contains(where: AddressPolicy.isNonPublicAddress) { return .wrongAddress }
        if systemTLS?.isConnected == true { return .correct }      // sertifika doğrulandı: gerçek sunucu
        if systemTLS == .certificate { return .wrongAddress }        // başka bir sunucuya yönlendiriyor
        guard let encrypted else { return .unknown }
        if !Set(system).isDisjoint(with: encrypted) { return .correct }
        // CDN'ler farklı uçlar verebilir; aynı /16 bloğu aynı işletmeci kabul edilir.
        if system.contains(where: { s in encrypted.contains { samePrefix16(s, $0) } }) { return .correct }
        // Gerçek adrese TLS geçiyor ama sistemin verdiğine geçmiyorsa sorun adrestedir.
        if encryptedTLS?.isConnected == true { return .wrongAddress }
        return .unknown
    }

    /// tcp: gerçek adrese düz TCP; tls: aynı adrese doğru adla olağan TLS (bölme yok).
    public static func directFinding(tcp: ConnectOutcome?, tls: ConnectOutcome?) -> DirectFinding {
        guard let tcp else { return .unknown }
        switch tcp {
        case .connected: break
        case .refused, .unreachable, .timeout: return .ipBlocked
        default: return .unknown
        }
        switch tls {
        case .connected?: return .open
        case .reset?, .timeout?: return .dpi
        case .certificate?: return .tampered
        default: return .unknown
        }
    }

    /// Tüm kontrolleri geçen en az müdahaleli profil; eşitlikte düşük gecikme. Daha müdahaleli
    /// bir profil ancak `latencySlackMs`'den fazla hızlıysa seçilir (ProfileSelector ile aynı kural).
    public static func recommend(_ results: [StrategyResult], latencySlackMs: Int = 40) -> Strategy? {
        let latency = { (r: StrategyResult) in r.latency ?? Int.max / 2 }
        let full = results.filter(\.fullyPassed).sorted {
            ($0.strategy.overheadRank, latency($0)) < ($1.strategy.overheadRank, latency($1))
        }
        guard var best = full.first else { return nil }
        for candidate in full.dropFirst() where candidate.strategy.overheadRank > best.strategy.overheadRank {
            if latency(candidate) + latencySlackMs < latency(best) { best = candidate }
        }
        return best.strategy
    }

    public static func summary(service: ScanService, dns: DNSFinding, direct: DirectFinding,
                               recommended: Strategy?, profilesTried: Bool) -> String {
        let name = service.title
        if dns == .correct && direct == .open {
            return "Engel yok: \(name)'a Vexa Geçit olmadan da ulaşılıyor."
        }
        var reasons: [String] = []
        switch dns {
        case .wrongAddress: reasons.append("DNS yanlış adres veriyor")
        case .noAnswer: reasons.append("DNS yanıt vermiyor")
        default: break
        }
        switch direct {
        case .dpi: reasons.append("DPI bağlantıyı kesiyor")
        case .ipBlocked: reasons.append("sunucu adresine erişim kapalı")
        case .tampered: reasons.append("bağlantıya araya giriliyor")
        default: break
        }
        var text = reasons.isEmpty
            ? "\(name) için engel türü belirlenemedi."
            : "\(name) bu ağda engelli: \(reasons.joined(separator: " ve "))."
        if let recommended {
            text += " Vexa Geçit ile çalışıyor: \(recommended.title)."
        } else if profilesTried {
            text += " Vexa Geçit profillerinin hiçbiri tüm kontrolleri geçmedi."
        }
        return text
    }

    static func samePrefix16(_ a: String, _ b: String) -> Bool {
        var x = in_addr(), y = in_addr()
        guard inet_pton(AF_INET, a, &x) == 1, inet_pton(AF_INET, b, &y) == 1 else { return false }
        return UInt32(bigEndian: x.s_addr) >> 16 == UInt32(bigEndian: y.s_addr) >> 16
    }

    static func median(_ values: [Int]) -> Int? {
        guard !values.isEmpty else { return nil }
        let sorted = values.sorted()
        return sorted[sorted.count / 2]
    }
}

// MARK: - Ölçümler

/// Hesap gerektirmeyen ölçümler. Sistem proxy, DNS, yönlendirme ya da güvenlik duvarı
/// ayarlarına dokunmaz; Geçit açıksa çalışan bağlantıyı da değiştirmez. Profil denemeleri
/// boş bir porttaki geçici, ayrı bir motorla yapılır ve tarama bitince kapatılır.
public struct NetworkScanner: Sendable {
    public let engineBinary: URL
    public let provider: DoHProvider
    public var timeout: TimeInterval

    public init(engineBinary: URL, provider: DoHProvider, timeout: TimeInterval = 5) {
        self.engineBinary = engineBinary
        self.provider = provider
        self.timeout = timeout
    }

    public typealias Progress = @MainActor @Sendable (String, Double) -> Void

    public func run(services: [ScanService], progress: Progress? = nil) async -> NetworkScanReport {
        let network = NetworkIdentity.current()
        await progress?("Ağ sağlığı ölçülüyor", 0.05)
        async let health = measureHealth(network: network)
        await progress?("DNS ve doğrudan bağlantı deneniyor", 0.15)
        var scans: [ServiceScan] = []
        await withTaskGroup(of: ServiceScan.self) { group in
            for s in services { group.addTask { await self.probeService(s) } }
            for await scan in group { scans.append(scan) }
        }
        scans.sort { (ScanService.allCases.firstIndex(of: $0.service) ?? 0) < (ScanService.allCases.firstIndex(of: $1.service) ?? 0) }
        let measured = await health

        var engineError: String?
        if !Task.isCancelled, !services.isEmpty {
            do {
                let results = try await tryProfiles(services: services, progress: progress)
                for i in scans.indices {
                    scans[i].profiles = results[scans[i].service] ?? []
                    scans[i].recommended = NetworkScanAnalysis.recommend(scans[i].profiles)
                }
            } catch is CancellationError {
            } catch {
                engineError = "\(error)"
            }
        }
        await progress?("Tamamlandı", 1)
        return NetworkScanReport(date: Date(), networkKey: network.key, health: measured,
                                 services: scans, engineError: engineError)
    }

    // MARK: Ağ sağlığı

    func measureHealth(network: NetworkIdentity.Snapshot) async -> HealthScan {
        async let internet = httpsReachability(Verifier.directURL)
        async let latency = tcpLatency()
        async let dnsTime = systemDNSTime()
        async let doh = encryptedLookup("discord.com")
        let dohResult = await doh
        return HealthScan(interface: network.interface, hasIPv6: network.hasGlobalIPv6,
                          internet: await internet, latencyMs: await latency, systemDNSMs: await dnsTime,
                          provider: provider, encryptedDNS: dohResult.outcome)
    }

    func httpsReachability(_ url: URL) async -> ConnectOutcome {
        let session = Self.directSession(timeout: timeout)
        defer { session.invalidateAndCancel() }
        let t = DispatchTime.now()
        do {
            var req = URLRequest(url: url)
            req.setValue("Gecit/\(Gecit.appVersion) (ag taramasi)", forHTTPHeaderField: "User-Agent")
            let (_, resp) = try await session.data(for: req)
            guard let http = resp as? HTTPURLResponse, http.statusCode == 200 else { return .other("beklenmeyen yanıt") }
            return .connected(ms: Self.ms(since: t))
        } catch {
            let e = error as NSError
            switch e.code {
            case NSURLErrorTimedOut: return .timeout
            case NSURLErrorNotConnectedToInternet, NSURLErrorCannotConnectToHost, NSURLErrorCannotFindHost: return .unreachable
            case NSURLErrorNetworkConnectionLost, NSURLErrorSecureConnectionFailed: return .reset
            case NSURLErrorServerCertificateUntrusted, NSURLErrorServerCertificateHasUnknownRoot,
                 NSURLErrorServerCertificateHasBadDate, NSURLErrorServerCertificateNotYetValid: return .certificate
            default: return .other(e.localizedDescription)
            }
        }
    }

    func tcpLatency() async -> Int? {
        var samples: [Int] = []
        for _ in 0..<3 {
            if Task.isCancelled { break }
            if let ms = await Self.connect(ip: "1.1.1.1", tlsName: nil, timeout: timeout).milliseconds { samples.append(ms) }
        }
        return NetworkScanAnalysis.median(samples)
    }

    /// Rastgele bir alt ad sorulur; önbellekten yanıt gelmez, gerçek DNS sunucusu ölçülür.
    func systemDNSTime() async -> Int? {
        let name = "gecit-\(UUID().uuidString.prefix(8).lowercased()).example.com"
        let t = DispatchTime.now()
        let answered = await Self.systemResolve(name, timeout: timeout).answered
        return answered ? Self.ms(since: t) : nil
    }

    // MARK: Hizmet denemesi

    func probeService(_ service: ScanService) async -> ServiceScan {
        let host = service.probeHost
        async let systemLookup = Self.systemResolve(host, timeout: timeout)
        async let encryptedResult = encryptedLookup(host)
        let system = await systemLookup.addresses
        let encrypted = await encryptedResult.addresses

        let realIP = encrypted?.first
        async let tcp = Self.connect(ip: realIP, tlsName: nil, timeout: timeout)
        async let tls = Self.connect(ip: realIP, tlsName: host, timeout: timeout)
        // Sistemin verdiği adres şifreli DNS'inkiyle aynıysa ayrıca denemeye gerek yok.
        let systemIP = system?.first(where: { encrypted?.contains($0) != true })
        async let systemTLS = Self.connect(ip: systemIP, tlsName: host, timeout: timeout)
        let tcpResult = await tcp, tlsResult = await tls
        var systemTLSResult = await systemTLS
        if systemTLSResult == nil, system?.isEmpty == false, let tlsResult, encrypted != nil {
            systemTLSResult = tlsResult // aynı adres
        }

        let dns = NetworkScanAnalysis.dnsFinding(system: system, encrypted: encrypted,
                                                 systemTLS: systemTLSResult, encryptedTLS: tlsResult)
        var direct = NetworkScanAnalysis.directFinding(tcp: tcpResult, tls: tlsResult)
        var detail = realIP == nil ? "şifreli DNS'ten adres alınamadı" : "TCP: \(tcpResult?.title ?? "-") · TLS: \(tlsResult?.title ?? "-")"
        if realIP == nil, dns == .correct, let systemTLSResult {
            // Şifreli DNS yoksa doğru olduğu doğrulanan sistem adresinin sonucu kullanılır.
            direct = systemTLSResult.isConnected ? .open : .unknown
            detail = "TLS: \(systemTLSResult.title)"
        }
        return ServiceScan(service: service, systemAddresses: system ?? [], encryptedAddresses: encrypted ?? [],
                           dns: dns, direct: direct, directDetail: detail, profiles: [], recommended: nil)
    }

    // MARK: Profil denemeleri

    func tryProfiles(services: [ScanService], progress: Progress?) async throws -> [ScanService: [StrategyResult]] {
        let engine = EngineController(binaryURL: engineBinary)
        defer { engine.stop() }
        let order = Strategy.autoOrder
        try await engine.start(strategy: order[0], provider: provider, includeIPv6: false,
                               discordEnabled: services.contains(.discord), robloxEnabled: services.contains(.roblox))
        var results: [ScanService: [StrategyResult]] = [:]
        let verifier = Verifier()
        for (index, strategy) in order.enumerated() {
            try Task.checkCancellation()
            await progress?("Profil deneniyor: \(strategy.title)", 0.3 + 0.65 * Double(index) / Double(order.count))
            if index > 0 {
                if services.contains(.discord) { try await engine.setStrategy(strategy) }
                if services.contains(.roblox) { try await engine.setRobloxStrategy(strategy) }
                await engine.flushDNS()
            }
            let route = Verifier.Route.engine(port: engine.port)
            async let discord = services.contains(.discord) ? verifier.discordChecks(route: route, timeout: timeout + 1) : []
            async let roblox = services.contains(.roblox) ? verifier.robloxChecks(route: route, timeout: timeout + 1) : []
            let d = await discord, r = await roblox
            try Task.checkCancellation()
            if services.contains(.discord) { results[.discord, default: []].append(Self.result(strategy, d)) }
            if services.contains(.roblox) { results[.roblox, default: []].append(Self.result(strategy, r)) }
        }
        return results
    }

    static func result(_ strategy: Strategy, _ checks: [CheckResult]) -> StrategyResult {
        StrategyResult(strategy: strategy, passed: checks.filter(\.ok).count, total: checks.count,
                       latency: NetworkScanAnalysis.median(checks.filter(\.ok).compactMap(\.milliseconds)))
    }

    // MARK: Yardımcılar

    /// Sistem proxy ayarını (Geçit'in PAC'i dahil) kullanmayan oturum.
    static func directSession(timeout: TimeInterval) -> URLSession {
        let cfg = URLSessionConfiguration.ephemeral
        cfg.connectionProxyDictionary = [
            kCFNetworkProxiesHTTPEnable as String: 0,
            kCFNetworkProxiesHTTPSEnable as String: 0,
            kCFNetworkProxiesProxyAutoConfigEnable as String: 0,
            kCFNetworkProxiesSOCKSEnable as String: 0,
        ]
        cfg.timeoutIntervalForRequest = timeout
        cfg.timeoutIntervalForResource = timeout + 2
        cfg.urlCache = nil
        cfg.httpCookieStorage = nil
        cfg.httpShouldSetCookies = false
        return URLSession(configuration: cfg)
    }

    /// Şifreli DNS (DoH) ile A kaydı. Sağlayıcıya IP adresiyle gidilir; sistem DNS'i kullanılmaz.
    func encryptedLookup(_ host: String) async -> (addresses: [String]?, outcome: ConnectOutcome) {
        let session = Self.directSession(timeout: timeout)
        defer { session.invalidateAndCancel() }
        var last: ConnectOutcome = .unreachable
        for endpoint in provider.endpoints {
            if Task.isCancelled { break }
            var req = URLRequest(url: endpoint)
            req.httpMethod = "POST"
            req.setValue("application/dns-message", forHTTPHeaderField: "Content-Type")
            req.setValue("application/dns-message", forHTTPHeaderField: "Accept")
            req.httpBody = Data(DNSMessage.query(name: host, type: .a))
            let t = DispatchTime.now()
            do {
                let (data, resp) = try await session.data(for: req)
                guard (resp as? HTTPURLResponse)?.statusCode == 200 else { last = .other("beklenmeyen yanıt"); continue }
                let ms = Self.ms(since: t)
                let answers = try DNSMessage.parse([UInt8](data), type: .a).map(\.address)
                return (answers.isEmpty ? nil : answers, .connected(ms: ms))
            } catch let error as DNSMessage.ParseError {
                if case .responseCode = error { return (nil, .connected(ms: Self.ms(since: t))) }
                last = .other("bozuk DNS yanıtı")
            } catch {
                last = (error as NSError).code == NSURLErrorTimedOut ? .timeout : .unreachable
            }
        }
        return (nil, last)
    }

    /// Sistem DNS'i (getaddrinfo), yalnızca IPv4. Süre sınırını aşarsa yanıtsız sayılır.
    static func systemResolve(_ host: String, timeout: TimeInterval) async -> (addresses: [String]?, answered: Bool) {
        await withTaskGroup(of: ([String]?, Bool)?.self) { group in
            group.addTask {
                await withCheckedContinuation { cont in
                    DispatchQueue.global(qos: .userInitiated).async {
                        cont.resume(returning: getaddrinfoV4(host))
                    }
                }
            }
            group.addTask {
                try? await Task.sleep(nanoseconds: UInt64(timeout * 1e9))
                return nil
            }
            let first = await group.next() ?? nil
            group.cancelAll()
            return first.map { ($0.0, $0.1) } ?? (nil, false)
        }
    }

    /// (adresler, yanıt geldi mi). "Böyle bir ad yok" da bir yanıttır.
    public static func getaddrinfoV4(_ host: String) -> ([String]?, Bool) {
        var hints = addrinfo()
        hints.ai_family = AF_INET
        hints.ai_socktype = SOCK_STREAM
        var res: UnsafeMutablePointer<addrinfo>?
        let rc = getaddrinfo(host, "443", &hints, &res)
        defer { if let res { freeaddrinfo(res) } }
        guard rc == 0 else { return (nil, rc == EAI_NONAME) }
        var out: [String] = []
        var p = res
        while let cur = p {
            if let sa = cur.pointee.ai_addr, sa.pointee.sa_family == sa_family_t(AF_INET) {
                var a = sa.withMemoryRebound(to: sockaddr_in.self, capacity: 1) { $0.pointee.sin_addr }
                var buf = [CChar](repeating: 0, count: Int(INET_ADDRSTRLEN))
                if inet_ntop(AF_INET, &a, &buf, socklen_t(buf.count)) != nil {
                    let text = String(cString: buf)
                    if !out.contains(text) { out.append(text) }
                }
            }
            p = cur.pointee.ai_next
        }
        return (out.isEmpty ? nil : out, true)
    }

    /// Adres yoksa deneme yapılmaz.
    static func connect(ip: String?, tlsName: String?, timeout: TimeInterval) async -> ConnectOutcome? {
        guard let ip else { return nil }
        return await connect(ip: ip, port: 443, tlsName: tlsName, timeout: timeout)
    }

    /// Belirli bir IP'ye TCP ya da (tlsName verilirse) olağan TLS bağlantısı. TLS sertifikası
    /// sistemce, verilen adla doğrulanır. Sistem proxy'si kullanılmaz.
    public static func connect(ip: String, port: UInt16 = 443, tlsName: String?, timeout: TimeInterval) async -> ConnectOutcome {
        let tcp = NWProtocolTCP.Options()
        tcp.connectionTimeout = max(1, Int(timeout.rounded()))
        let params: NWParameters
        if let tlsName {
            let tls = NWProtocolTLS.Options()
            sec_protocol_options_set_tls_server_name(tls.securityProtocolOptions, tlsName)
            params = NWParameters(tls: tls, tcp: tcp)
        } else {
            params = NWParameters(tls: nil, tcp: tcp)
        }
        params.preferNoProxies = true
        let connection = NWConnection(host: NWEndpoint.Host(ip), port: NWEndpoint.Port(rawValue: port)!, using: params)
        let queue = DispatchQueue(label: "gecit.tarama.baglanti")
        let once = Once()
        let start = DispatchTime.now()
        return await withTaskCancellationHandler {
            await withCheckedContinuation { (cont: CheckedContinuation<ConnectOutcome, Never>) in
                let finish: @Sendable (ConnectOutcome) -> Void = { outcome in
                    guard once.claim() else { return }
                    connection.stateUpdateHandler = nil
                    connection.cancel()
                    cont.resume(returning: outcome)
                }
                connection.stateUpdateHandler = { state in
                    switch state {
                    case .ready: finish(.connected(ms: ms(since: start)))
                    case .waiting(let error), .failed(let error): finish(outcome(for: error))
                    case .cancelled: finish(.other("iptal edildi"))
                    default: break
                    }
                }
                connection.start(queue: queue)
                queue.asyncAfter(deadline: .now() + timeout) { finish(.timeout) }
            }
        } onCancel: {
            connection.cancel()
        }
    }

    static func outcome(for error: NWError) -> ConnectOutcome {
        switch error {
        case .posix(let code):
            switch code {
            case .ECONNREFUSED: return .refused
            case .ECONNRESET, .EPIPE, .ENOTCONN, .ECONNABORTED: return .reset
            case .ETIMEDOUT: return .timeout
            case .ENETUNREACH, .EHOSTUNREACH, .ENETDOWN, .EHOSTDOWN, .EADDRNOTAVAIL: return .unreachable
            default: return .other("POSIX \(code.rawValue)")
            }
        case .tls(let status):
            // errSSLClosedGraceful, errSSLClosedAbort, errSSLClosedNoNotify, errSSLConnectionRefused
            if [-9805, -9806, -9816, -9844].contains(status) { return .reset }
            // Sertifika zinciri, kök, süre ve ad uyuşmazlığı hataları; errSecNotTrusted vb.
            if (-9815 ... -9807).contains(status) || [-9825, -9843, -67843, -67808, -67609].contains(status) {
                return .certificate
            }
            return .other("TLS \(status)")
        case .dns(let code):
            return .other("DNS \(code)")
        default:
            return .other("\(error)")
        }
    }

    static func ms(since t: DispatchTime) -> Int {
        Int((DispatchTime.now().uptimeNanoseconds - t.uptimeNanoseconds) / 1_000_000)
    }
}

/// Devamın yalnızca bir kez sürdürülmesi için.
private final class Once: @unchecked Sendable {
    private let lock = NSLock()
    private var done = false

    func claim() -> Bool {
        lock.lock(); defer { lock.unlock() }
        if done { return false }
        done = true
        return true
    }
}
