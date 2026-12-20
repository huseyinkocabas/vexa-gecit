import Foundation
import GecitCore

/// "Mac açılınca başlat": kullanıcının `~/Library/LaunchAgents` klasörüne, oturum açılınca
/// Geçit'i `open` ile açan küçük bir launchd tanımı yazar; kapatılınca siler.
///
/// Neden SMAppService değil: Geçit ad-hoc imzalıdır ve imzası her derlemede değişir. macOS'un
/// giriş öğesi servisi (BTM) bu durumda `SMAppService.mainApp.register()` çağrısını
/// "Operation not permitted" ile reddeder. LaunchAgent imzadan bağımsız çalışır; macOS onu
/// Giriş Öğeleri'nde "arka planda izin ver" listesinde gösterir.
public struct LoginLauncher: Sendable {
    public static let label = "\(Gecit.bundleID).acilis"

    public let plistURL: URL

    public init(launchAgentsDirectory: URL = FileManager.default.homeDirectoryForCurrentUser
        .appendingPathComponent("Library/LaunchAgents", isDirectory: true)) {
        plistURL = launchAgentsDirectory.appendingPathComponent("\(Self.label).plist")
    }

    public enum Failure: Error, LocalizedError, Equatable {
        case notAnAppBundle(String)

        public var errorDescription: String? {
            switch self {
            case .notAnAppBundle(let path): "Vexa Geçit bir uygulama paketinden (.app) çalışmıyor: \(path)"
            }
        }
    }

    /// Oturum açılınca çalışacak launchd tanımı. Uygulama `open` ile açılır; böylece
    /// LaunchServices üzerinden normal bir uygulama gibi başlar. Ortam değişkeni eklenmez.
    public static func propertyList(appPath: String) -> [String: Any] {
        [
            "Label": label,
            "ProgramArguments": ["/usr/bin/open", appPath],
            "RunAtLoad": true,
            "LimitLoadToSessionType": "Aqua",
            "ProcessType": "Interactive",
        ]
    }

    public var isEnabled: Bool { FileManager.default.fileExists(atPath: plistURL.path) }

    /// Kayıtlı tanımın açtığı uygulama yolu; tanım yoksa ya da okunamıyorsa nil.
    public func registeredAppPath() -> String? {
        guard let data = try? Data(contentsOf: plistURL),
              let plist = try? PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any],
              let args = plist["ProgramArguments"] as? [String], args.count == 2, args[0] == "/usr/bin/open" else { return nil }
        return args[1]
    }

    public func enable(appPath: String) throws {
        guard appPath.hasSuffix(".app") else { throw Failure.notAnAppBundle(appPath) }
        let dir = plistURL.deletingLastPathComponent()
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let data = try PropertyListSerialization.data(fromPropertyList: Self.propertyList(appPath: appPath),
                                                      format: .xml, options: 0)
        try data.write(to: plistURL, options: .atomic)
        try FileManager.default.setAttributes([.posixPermissions: 0o644], ofItemAtPath: plistURL.path)
    }

    public func disable() throws {
        guard isEnabled else { return }
        try FileManager.default.removeItem(at: plistURL)
    }

    /// Açıksa ve uygulama başka bir yere taşınmışsa tanımı yeni yola günceller.
    /// Değişiklik yaptıysa true döner.
    @discardableResult
    public func updatePathIfMoved(currentAppPath: String) throws -> Bool {
        guard isEnabled, currentAppPath.hasSuffix(".app"), registeredAppPath() != currentAppPath else { return false }
        try enable(appPath: currentAppPath)
        return true
    }
}
