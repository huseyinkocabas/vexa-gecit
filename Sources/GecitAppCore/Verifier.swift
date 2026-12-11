import Foundation
import GecitCore

/// Real, account-free reachability checks. Nothing here logs in, sends messages, or reads
/// local Discord data. TLS certificates are always verified by the system.
public struct Verifier: Sendable {
    public enum Route: Sendable {
        /// Explicitly through the engine (tests the engine itself, before touching the system).
        case engine(port: UInt16)
        /// Through whatever the system proxy settings say (what browsers/desktop apps use).
        case system
    }

    public static let webURL = URL(string: "https://discord.com/app")!
    public static let apiURL = URL(string: "https://discord.com/api/v10/gateway")!
    public static let gatewayURL = URL(string: "wss://gateway.discord.gg/?v=10&encoding=json")!
    public static let cdnURL = URL(string: "https://cdn.discordapp.com/embed/avatars/0.png")!
    /// Apple's captive-portal probe: small, stable, not Discord.
    public static let directURL = URL(string: "https://www.apple.com/library/test/success.html")!
    public static let robloxWebURL = URL(string: "https://www.roblox.com/")!
    public static let robloxAuthURL = URL(string: "https://auth.roblox.com/v2/metadata")!
    public static let robloxGamesURL = URL(string: "https://games.roblox.com/v1/games?universeIds=1")!
    public static let robloxCDNURL = URL(string: "https://setup.rbxcdn.com/mac/Roblox.dmg")!
    public static let robloxBootstrapURL = URL(string: "https://clientsettingscdn.roblox.com/v2/client-version/MacPlayer")!

    public init() {}

    static func session(_ route: Route, timeout: TimeInterval) -> URLSession {
        let cfg = URLSessionConfiguration.ephemeral
        cfg.timeoutIntervalForRequest = timeout
        cfg.timeoutIntervalForResource = timeout + 2
        cfg.urlCache = nil
        cfg.httpCookieStorage = nil
        cfg.httpShouldSetCookies = false
        cfg.httpShouldUsePipelining = false
        cfg.httpMaximumConnectionsPerHost = 2
        switch route {
        case .engine(let port):
            cfg.connectionProxyDictionary = [
                kCFNetworkProxiesHTTPSEnable as String: 1,
                kCFNetworkProxiesHTTPSProxy as String: Gecit.loopbackHost,
                kCFNetworkProxiesHTTPSPort as String: Int(port),
                kCFNetworkProxiesHTTPEnable as String: 1,
                kCFNetworkProxiesHTTPProxy as String: Gecit.loopbackHost,
                kCFNetworkProxiesHTTPPort as String: Int(port),
            ]
        case .system:
            break // ephemeral configs follow the system proxy settings, including PAC
        }
        return URLSession(configuration: cfg)
    }

    static func ms(since t: DispatchTime) -> Int {
        Int((DispatchTime.now().uptimeNanoseconds - t.uptimeNanoseconds) / 1_000_000)
    }

    static func describe(_ error: Error) -> String {
        let e = error as NSError
        switch (e.domain, e.code) {
        case (NSURLErrorDomain, NSURLErrorTimedOut): return "zaman aşımı"
        case (NSURLErrorDomain, NSURLErrorSecureConnectionFailed): return "TLS el sıkışması başarısız"
        case (NSURLErrorDomain, NSURLErrorServerCertificateUntrusted), (NSURLErrorDomain, NSURLErrorServerCertificateHasUnknownRoot):
            return "geçersiz sertifika (yönlendirilmiş olabilir)"
        case (NSURLErrorDomain, NSURLErrorNetworkConnectionLost): return "bağlantı koptu"
        case (NSURLErrorDomain, NSURLErrorCannotConnectToHost): return "sunucuya bağlanılamadı"
        case (NSURLErrorDomain, NSURLErrorNotConnectedToInternet): return "internet bağlantısı yok"
        default: return e.localizedDescription
        }
    }

    func http(_ id: CheckID, _ url: URL, session: URLSession, method: String = "GET", accept: (HTTPURLResponse, Data) -> String?) async -> CheckResult {
        let t = DispatchTime.now()
        do {
            var req = URLRequest(url: url)
            req.httpMethod = method
            req.setValue("Gecit/\(Gecit.appVersion) (erişim testi)", forHTTPHeaderField: "User-Agent")
            let (data, resp) = try await session.data(for: req)
            guard let http = resp as? HTTPURLResponse else { return CheckResult(id: id, ok: false, detail: "HTTP yanıtı yok") }
            if let problem = accept(http, data) {
                return CheckResult(id: id, ok: false, detail: problem, milliseconds: Self.ms(since: t))
            }
            return CheckResult(id: id, ok: true, detail: "HTTP \(http.statusCode)", milliseconds: Self.ms(since: t))
        } catch {
            return CheckResult(id: id, ok: false, detail: Self.describe(error), milliseconds: Self.ms(since: t))
        }
    }

    /// Public HTTPS probes only: no credentials, CAPTCHA submission or join tickets.
    public func robloxChecks(route: Route, timeout: TimeInterval = 8) async -> [CheckResult] {
        let s = Self.session(route, timeout: timeout)
        defer { s.invalidateAndCancel() }
        async let web = http(.robloxWeb, Self.robloxWebURL, session: s) { r, d in
            guard r.statusCode == 200 else { return "HTTP \(r.statusCode)" }
            return String(decoding: d, as: UTF8.self).lowercased().contains("roblox") ? nil : "beklenmeyen web yanıtı"
        }
        async let auth = http(.robloxAuth, Self.robloxAuthURL, session: s) { r, d in
            guard r.statusCode == 200 else { return "HTTP \(r.statusCode)" }
            guard let obj = (try? JSONSerialization.jsonObject(with: d)) as? [String: Any], !obj.isEmpty, obj["errors"] == nil else {
                return "beklenmeyen giriş servisi yanıtı"
            }
            return nil
        }
        async let bootstrap = http(.robloxBootstrap, Self.robloxBootstrapURL, session: s) { r, d in
            guard r.statusCode == 200 else { return "HTTP \(r.statusCode)" }
            let object = (try? JSONSerialization.jsonObject(with: d)) as? [String: Any]
            return object?["clientVersionUpload"] is String && object?["version"] is String ? nil : "beklenmeyen Player başlangıç yanıtı"
        }
        async let games = http(.robloxGames, Self.robloxGamesURL, session: s) { r, d in
            guard r.statusCode == 200 else { return "HTTP \(r.statusCode)" }
            let obj = (try? JSONSerialization.jsonObject(with: d)) as? [String: Any]
            return obj?["data"] is [Any] ? nil : "beklenmeyen oyun API yanıtı"
        }
        // HEAD avoids downloading the installer. A webpage/error document is not a pass.
        async let cdn = http(.robloxCDN, Self.robloxCDNURL, session: s, method: "HEAD") { r, _ in
            Self.robloxDownloadProblem(r)
        }
        return await [web, bootstrap, auth, games, cdn]
    }

    static func robloxDownloadProblem(_ response: HTTPURLResponse) -> String? {
        guard response.statusCode == 200 else { return "HTTP \(response.statusCode)" }
        let type = response.mimeType?.lowercased() ?? ""
        let supported = ["application/dmg", "application/x-apple-diskimage", "application/octet-stream", "binary/octet-stream"]
        let length = response.value(forHTTPHeaderField: "Content-Length").flatMap(Int64.init) ?? response.expectedContentLength
        return supported.contains(type) && length > 0 ? nil : "beklenmeyen indirme yanıtı"
    }

    func gateway(session: URLSession) async -> CheckResult {
        let t = DispatchTime.now()
        let task = session.webSocketTask(with: Self.gatewayURL)
        task.resume()
        defer { task.cancel(with: .normalClosure, reason: nil) }
        do {
            let msg = try await task.receive()
            let text: String
            switch msg {
            case .string(let s): text = s
            case .data(let d): text = String(decoding: d, as: UTF8.self)
            @unknown default: text = ""
            }
            guard let obj = try JSONSerialization.jsonObject(with: Data(text.utf8)) as? [String: Any],
                  obj["op"] as? Int == 10 else {
                return CheckResult(id: .gateway, ok: false, detail: "beklenmeyen ilk mesaj", milliseconds: Self.ms(since: t))
            }
            return CheckResult(id: .gateway, ok: true, detail: "HELLO alındı", milliseconds: Self.ms(since: t))
        } catch {
            return CheckResult(id: .gateway, ok: false, detail: Self.describe(error), milliseconds: Self.ms(since: t))
        }
    }

    /// Discord checks over `route`, run concurrently.
    public func discordChecks(route: Route, timeout: TimeInterval = 8) async -> [CheckResult] {
        let s = Self.session(route, timeout: timeout)
        defer { s.invalidateAndCancel() }
        async let web = http(.web, Self.webURL, session: s) { r, _ in r.statusCode == 200 ? nil : "HTTP \(r.statusCode)" }
        async let api = http(.api, Self.apiURL, session: s) { r, d in
            guard r.statusCode == 200 else { return "HTTP \(r.statusCode)" }
            return String(decoding: d, as: UTF8.self).contains("gateway.discord.gg") ? nil : "beklenmeyen API yanıtı"
        }
        async let gw = gateway(session: s)
        async let cdn = http(.cdn, Self.cdnURL, session: s) { r, d in
            guard r.statusCode == 200 else { return "HTTP \(r.statusCode)" }
            return d.starts(with: [0x89, 0x50, 0x4E, 0x47]) ? nil : "PNG değil"
        }
        return await [web, api, gw, cdn]
    }

    /// Full report used after the system proxy is in place.
    public func fullReport(timeout: TimeInterval = 8, includeDiscord: Bool = true, includeRoblox: Bool = false) async -> VerificationReport {
        async let discord = includeDiscord ? discordChecks(route: .system, timeout: timeout) : []
        async let roblox = includeRoblox ? robloxChecks(route: .system, timeout: timeout) : []
        var results = await discord
        results += await roblox
        if includeRoblox {
            results += [
                CheckResult(id: .robloxLogin, ok: false, detail: "Doğrulanmadı; uygulamada oturum açıp test edin.", unverified: true),
                CheckResult(id: .robloxLaunch, ok: false, detail: "Doğrulanmadı; gerçek Roblox uygulamasından bir oyun başlatın.", unverified: true),
                CheckResult(id: .robloxGame, ok: false, detail: "Doğrulanmadı; UDP 49152–65535 doğrudan gider, motor UDP engelini aşmaz.", unverified: true),
            ]
        }
        // The system path check is the web check above done through PAC; record it explicitly.
        // Discord kapalıysa aynı ölçüm Roblox web kontrolünden okunur.
        let web = results.first { $0.id == (includeDiscord ? .web : .robloxWeb) }
        let service = includeDiscord ? "Discord" : "Roblox"
        results.append(CheckResult(id: .systemPath, ok: web?.ok == true,
                                   detail: web?.ok == true ? "sistem ayarlarıyla HTTPS erişimi var; uygulama oturumu test edilmedi" : "sistem yolu \(service)'a ulaşamadı",
                                   milliseconds: web?.milliseconds))
        let s = Self.session(.system, timeout: timeout)
        defer { s.invalidateAndCancel() }
        results.append(await http(.directWeb, Self.directURL, session: s) { r, _ in r.statusCode == 200 ? nil : "HTTP \(r.statusCode)" })
        return VerificationReport(results: results, robloxRequested: includeRoblox, discordRequested: includeDiscord)
    }
}
