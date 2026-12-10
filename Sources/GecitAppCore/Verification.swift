import Foundation
import GecitCore

public enum CheckID: String, Codable, CaseIterable, Sendable {
    case web, api, gateway, cdn, systemPath, directWeb
    case robloxWeb, robloxAuth, robloxGames, robloxCDN, robloxBootstrap
    case robloxLogin, robloxLaunch, robloxGame

    public var title: String {
        switch self {
        case .web: "Discord web (discord.com)"
        case .api: "Discord API"
        case .gateway: "Gerçek zamanlı bağlantı (Gateway)"
        case .cdn: "Görsel ve dosya sunucusu (CDN)"
        case .systemPath: "Sistem proxy yolu (tarayıcı/masaüstü)"
        case .directWeb: "Discord dışı web (doğrudan)"
        case .robloxWeb: "Roblox web"
        case .robloxAuth: "Roblox giriş servisi (HTTPS)"
        case .robloxGames: "Roblox oyun API (HTTPS)"
        case .robloxCDN: "Roblox indirme sunucusu (HTTPS)"
        case .robloxBootstrap: "Roblox Player başlangıç ayarları (HTTPS)"
        case .robloxLogin: "Roblox uygulamasında giriş"
        case .robloxLaunch: "Roblox oyun başlatma"
        case .robloxGame: "Roblox oyun sunucusu (UDP)"
        }
    }

    /// Checks that decide whether Discord itself is reachable.
    public static let discordChecks: [CheckID] = [.web, .api, .gateway, .cdn]
    public static let robloxHTTPChecks: [CheckID] = [.robloxWeb, .robloxBootstrap, .robloxAuth, .robloxGames, .robloxCDN]
}

public struct CheckResult: Codable, Equatable, Sendable, Identifiable {
    public var id: CheckID
    public var ok: Bool
    public var detail: String
    public var milliseconds: Int?
    public var unverified: Bool

    public init(id: CheckID, ok: Bool, detail: String, milliseconds: Int? = nil, unverified: Bool = false) {
        self.id = id
        self.ok = ok
        self.detail = detail
        self.milliseconds = milliseconds
        self.unverified = unverified
    }
}

public enum VerificationOutcome: Equatable, Sendable {
    case verified
    case partial
    case failed(String)
}

public struct VerificationReport: Equatable, Sendable {
    public var results: [CheckResult]
    public var date: Date
    public var robloxRequested: Bool

    public init(results: [CheckResult], date: Date = Date(), robloxRequested: Bool = false) {
        self.results = results
        self.date = date
        self.robloxRequested = robloxRequested
    }

    public func result(_ id: CheckID) -> CheckResult? { results.first { $0.id == id } }

    /// Discord checks decide the outcome. A failing system path means the browser/desktop
    /// apps are not actually routed, so it caps the outcome at partial.
    public var outcome: VerificationOutcome {
        guard robloxRequested else { return discordOutcome }
        let anyReachable = (CheckID.discordChecks + CheckID.robloxHTTPChecks).contains { result($0)?.ok == true }
        // HTTP probes cannot prove native login, launch or a UDP game session.
        return anyReachable ? .partial : .failed("Discord ve Roblox erişimi doğrulanamadı.")
    }

    public var discordOutcome: VerificationOutcome {
        let discord = CheckID.discordChecks.compactMap { result($0) }
        let passed = discord.filter(\.ok).count
        if discord.isEmpty || passed == 0 {
            return .failed("Discord sunucularına ulaşılamadı.")
        }
        if passed < CheckID.discordChecks.count { return .partial }
        if let sys = result(.systemPath), !sys.ok { return .partial }
        return .verified
    }

    public var robloxHTTPPassed: Bool {
        CheckID.robloxHTTPChecks.allSatisfy { result($0)?.ok == true }
    }

    /// Median latency of passing Discord checks, used to compare profiles.
    public var medianLatency: Int? {
        let values = results.filter { CheckID.discordChecks.contains($0.id) && $0.ok }.compactMap(\.milliseconds).sorted()
        guard !values.isEmpty else { return nil }
        return values[values.count / 2]
    }
}
