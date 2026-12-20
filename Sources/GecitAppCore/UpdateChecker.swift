import Foundation
import GecitCore

/// GitHub'da yayınlanan en son sürüm.
public struct ReleaseInfo: Equatable, Sendable {
    /// Baştaki "v" atılmış sürüm, örneğin "0.3.2".
    public var version: String
    public var name: String
    /// Sürüm sayfası; yalnızca https://github.com/<depo>/releases/ altındaki adresler kabul edilir.
    public var pageURL: URL

    public init(version: String, name: String, pageURL: URL) {
        self.version = version
        self.name = name
        self.pageURL = pageURL
    }
}

/// "Yeni sürüm var" denetimi. GitHub'ın herkese açık sürüm adresine tek bir GET isteği atar;
/// hesap, çerez ya da cihaz bilgisi gönderilmez. İndirme ve kurulum yapmaz: kullanıcıya
/// yalnızca sürüm sayfası açılır.
public struct UpdateChecker: Sendable {
    public enum Failure: Error, Equatable, CustomStringConvertible {
        case notConfigured
        case noRelease
        case badResponse(Int)
        case unexpected

        public var description: String {
            switch self {
            case .notConfigured: "GitHub depo adresi henüz ayarlanmadı."
            case .noRelease: "GitHub'da yayınlanmış bir sürüm yok."
            case .badResponse(let code): "GitHub yanıtı beklenmedik (HTTP \(code))."
            case .unexpected: "GitHub yanıtı okunamadı."
            }
        }
    }

    public let repository: String
    public var timeout: TimeInterval

    public init(repository: String = Gecit.releasesRepository, timeout: TimeInterval = 10) {
        self.repository = repository
        self.timeout = timeout
    }

    /// "kullanıcıadı/depo": GitHub'ın izin verdiği karakterler, tek bir "/".
    public static func isValidRepository(_ text: String) -> Bool {
        let parts = text.split(separator: "/", omittingEmptySubsequences: false)
        guard parts.count == 2 else { return false }
        return parts.allSatisfy { part in
            !part.isEmpty && part.count <= 100 && part != "." && part != ".."
                && part.unicodeScalars.allSatisfy { CharacterSet.alphanumerics.contains($0) && $0.isASCII || "-_.".unicodeScalars.contains($0) }
        }
    }

    public var isConfigured: Bool { Self.isValidRepository(repository) }

    public func latest() async throws -> ReleaseInfo {
        guard isConfigured, let url = URL(string: "https://api.github.com/repos/\(repository)/releases/latest") else {
            throw Failure.notConfigured
        }
        let cfg = URLSessionConfiguration.ephemeral
        cfg.timeoutIntervalForRequest = timeout
        cfg.urlCache = nil
        cfg.httpCookieStorage = nil
        cfg.httpShouldSetCookies = false
        let session = URLSession(configuration: cfg)
        defer { session.invalidateAndCancel() }
        var req = URLRequest(url: url)
        req.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept")
        req.setValue("Gecit/\(Gecit.appVersion)", forHTTPHeaderField: "User-Agent")
        let (data, resp) = try await session.data(for: req)
        guard let http = resp as? HTTPURLResponse else { throw Failure.unexpected }
        if http.statusCode == 404 { throw Failure.noRelease }
        guard http.statusCode == 200 else { throw Failure.badResponse(http.statusCode) }
        guard let info = Self.parse(data, repository: repository) else { throw Failure.unexpected }
        return info
    }

    /// GitHub "releases/latest" yanıtı. Taslak ve ön sürümler yok sayılır; sayfa adresi
    /// yalnızca bu deponun github.com'daki sürüm sayfasıysa kabul edilir.
    public static func parse(_ data: Data, repository: String) -> ReleaseInfo? {
        guard let obj = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any],
              let tag = obj["tag_name"] as? String,
              let page = obj["html_url"] as? String, let url = URL(string: page),
              obj["draft"] as? Bool != true, obj["prerelease"] as? Bool != true,
              let version = normalized(tag), Version(version) != nil else { return nil }
        let expectedPrefix = "/\(repository)/releases/".lowercased()
        guard url.scheme == "https", url.host?.lowercased() == "github.com",
              url.path.lowercased().hasPrefix(expectedPrefix) else { return nil }
        let name = (obj["name"] as? String).flatMap { $0.isEmpty ? nil : $0 } ?? "Vexa Geçit \(version)"
        return ReleaseInfo(version: version, name: String(name.prefix(80)), pageURL: url)
    }

    static func normalized(_ tag: String) -> String? {
        var t = tag.trimmingCharacters(in: .whitespaces)
        if t.hasPrefix("v") || t.hasPrefix("V") { t.removeFirst() }
        return t.isEmpty ? nil : t
    }

    public static func isNewer(_ remote: String, than local: String) -> Bool {
        guard let r = Version(remote), let l = Version(local) else { return false }
        return r > l
    }

    /// Son denetimden bu yana yeterli süre geçti mi (varsayılan bir gün).
    public static func isDue(lastCheck: Date?, now: Date = Date(), interval: TimeInterval = 24 * 3600) -> Bool {
        guard let lastCheck else { return true }
        // Saat geri alınmışsa da denetle.
        return now.timeIntervalSince(lastCheck) >= interval || lastCheck > now
    }
}

/// "1.2.3" biçiminde, en fazla dört parçalı sayısal sürüm. "1.2" ile "1.2.0" eşittir.
struct Version: Comparable {
    let parts: [Int]

    init?(_ text: String) {
        let pieces = text.split(separator: ".", omittingEmptySubsequences: false)
        guard (1...4).contains(pieces.count) else { return nil }
        var out: [Int] = []
        for p in pieces {
            guard !p.isEmpty, p.count <= 6, p.allSatisfy(\.isASCII), let n = Int(p), n >= 0 else { return nil }
            out.append(n)
        }
        while out.count < 4 { out.append(0) }
        parts = out
    }

    static func < (a: Version, b: Version) -> Bool { a.parts.lexicographicallyPrecedes(b.parts) }
}
