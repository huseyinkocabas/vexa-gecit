import Foundation

public enum RobloxStage: String, Codable, Sendable, CaseIterable {
    case launch, bootstrap, authentication, content, gameLaunch, gameConnection, unknown
    public var title: String {
        switch self {
        case .launch: "Uygulama başlatma"
        case .bootstrap: "Başlangıç ayarları"
        case .authentication: "Oturum açma"
        case .content: "Oyun bilgileri / içerik"
        case .gameLaunch: "Oyuna katılma isteği"
        case .gameConnection: "Oyun sunucusu bağlantısı"
        case .unknown: "Aşama belirlenemedi"
        }
    }

    public static func forHost(_ host: String) -> Self {
        switch host.lowercased() {
        case "clientsettingscdn.roblox.com", "clientsettings.roblox.com", "clientsettings.api.roblox.com": .bootstrap
        case "auth.roblox.com", "users.roblox.com", "captcha.roblox.com", "cdn.arkoselabs.com", "roblox-api.arkoselabs.com": .authentication
        case "gamejoin.roblox.com", "assetgame.roblox.com": .gameLaunch
        case "assetdelivery.roblox.com", "games.roblox.com": .content
        default: DiscordDomains.matches(host, suffixes: ["rbxcdn.com"]) ? .content : .unknown
        }
    }
}

public enum RobloxTransport: String, Codable, Sendable { case process, dns, tcpTLS, udp, unknown }
public enum RobloxService: String, Codable, Sendable { case regionalAPI }

public enum RobloxDiagnosticCause: String, Codable, Sendable {
    case processStarted, requestObserved, tlsVerificationFailed, tlsHandshakeFailed
    case dnsFailed, timedOut, connectionFailed, httpFailed, udpObserved
    public var explanation: String {
        switch self {
        case .processStarted: "Uygulama başlatma kaydı görüldü; oturum açıldığı anlamına gelmez."
        case .requestObserved: "Bu aşamaya ait istek görüldü; tamamlandığı doğrulanmadı."
        case .tlsVerificationFailed: "Roblox TLS sertifika doğrulamasını reddetti (TlsVerificationFail). DNS yönlendirmesi veya sertifika zinciri ayrıca incelenmeli."
        case .tlsHandshakeFailed: "Roblox TLS bağlantısını kuramadı (SslConnectFail)."
        case .dnsFailed: "Ad çözümleme başarısız."
        case .timedOut: "Bağlantı zaman aşımına uğradı."
        case .connectionFailed: "Bağlantı kurulamadı veya kesildi."
        case .httpFailed: "HTTP / Roblox hata yanıtı görüldü."
        case .udpObserved: "UDP oyun trafiğine ait kayıt görüldü; başarılı bir oyun oturumu kanıtlanmadı."
        }
    }
}

/// Only enums, a timestamp and a numeric error code ever leave the parser.
/// Never stores source lines, URLs, headers, cookies, login data or identifiers.
public struct RobloxDiagnostic: Codable, Equatable, Sendable {
    public var stage: RobloxStage
    public var transport: RobloxTransport
    public var cause: RobloxDiagnosticCause
    public var code: Int?
    public var date: Date
    public var service: RobloxService?

    public init(stage: RobloxStage, transport: RobloxTransport, cause: RobloxDiagnosticCause, code: Int? = nil, date: Date = Date(), service: RobloxService? = nil) {
        self.stage = stage; self.transport = transport; self.cause = cause; self.code = code; self.date = date
        self.service = service
    }
    public var isFailure: Bool {
        ![.processStarted, .requestObserved, .udpObserved].contains(cause)
    }
    public var safeLogLine: String {
        "Roblox native stage=\(stage.rawValue) transport=\(transport.rawValue) cause=\(cause.rawValue)\(service.map { " service=\($0.rawValue)" } ?? "")\(code.map { " code=\($0)" } ?? "")"
    }
}

public struct RobloxLogParser {
    private var context: RobloxStage = .unknown
    public init() {}

    public mutating func parse(_ line: String) -> RobloxDiagnostic? {
        // Player logs interleave multiple threads. Never attribute a bare error to
        // whichever host happened to occur on an earlier, unrelated line.
        context = .unknown
        let text = line.lowercased()
        // Keep only the service family; dynamic backend labels may be identifiers.
        let service: RobloxService? = text.contains(".rover.na.roblox.net") ? .regionalAPI : nil
        var observedHost = false
        // Match only known public hosts; discard every URL path and query.
        for host in ["clientsettingscdn.roblox.com", "clientsettings.roblox.com", "auth.roblox.com", "users.roblox.com", "gamejoin.roblox.com", "assetgame.roblox.com", "assetdelivery.roblox.com", "setup.rbxcdn.com", "games.roblox.com"] {
            if text.contains(host) { context = .forHost(host); observedHost = true; break }
        }
        if text.contains("applicationdidfinishlaunching") {
            context = .launch
            return .init(stage: .launch, transport: .process, cause: .processStarted)
        }
        if text.contains("[flog::updatecontroller]") || text.contains("settingsurl:") || text.contains("fetch flag exception") { context = .bootstrap }
        if text.contains("[flog::login") || text.contains("[flog::authentication") { context = .authentication }
        if text.contains("[flog::gamejoin") { context = .gameLaunch }
        if text.contains("[flog::contentprovider") { context = .content }
        let udp = text.contains("[flog::network]") && (text.contains("raknet") || text.contains("udp") || text.contains("udmux"))
        if udp { context = .gameConnection }
        let cause: RobloxDiagnosticCause
        let transport: RobloxTransport
        var code: Int?
        if text.contains("tlsverificationfail") { cause = .tlsVerificationFailed; transport = .tcpTLS }
        else if text.contains("sslconnectfail") { cause = .tlsHandshakeFailed; transport = .tcpTLS }
        else if text.contains("could not resolve") || text.contains("couldn't resolve") || text.contains("dns resolution failed") { cause = .dnsFailed; transport = .dns }
        else if text.contains("timedout") || text.contains("timed out") || text.contains("connection timeout") { cause = .timedOut; transport = udp ? .udp : .tcpTLS }
        else if text.contains("connectfail") || text.contains("connection refused") || text.contains("connection reset") { cause = .connectionFailed; transport = udp ? .udp : .tcpTLS }
        else if text.contains("http status code: -1") { cause = .connectionFailed; transport = .tcpTLS }
        else if let range = text.range(of: #"(?:http status code:|error code:)\s*[0-9]{1,4}\b"#, options: .regularExpression),
                let number = Int(text[range].split(separator: ":").last?.trimmingCharacters(in: .whitespaces) ?? ""),
                text[range].hasPrefix("error code:") || number >= 400 {
            cause = .httpFailed; transport = udp ? .udp : .tcpTLS; code = number
        }
        else if udp { cause = .udpObserved; transport = .udp }
        else if observedHost { cause = .requestObserved; transport = .tcpTLS }
        else { return nil }
        return .init(stage: context, transport: transport, cause: cause, code: code, service: service)
    }
}

public enum RobloxProxyEnvironment {
    /// Process-local overrides. No launchctl/setenv, system DNS or certificate changes.
    public static func overrides(port: UInt16) -> [String: String] {
        let proxy = "http://127.0.0.1:\(port)"
        return ["https_proxy": proxy, "HTTPS_PROXY": proxy, "http_proxy": proxy,
                "HTTP_PROXY": proxy, "all_proxy": proxy, "ALL_PROXY": proxy,
                "no_proxy": "localhost,127.0.0.1,::1", "NO_PROXY": "localhost,127.0.0.1,::1"]
    }
}
