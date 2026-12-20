import Foundation

/// Identifiers and fixed locations shared by the app, the engine and the privileged helper.
public enum Gecit {
    public static let appVersion = "0.3.1"
    public static let bundleID = "com.huseyinkocabas.gecit"

    /// Güncelleme denetiminin baktığı GitHub deposu, "kullanıcıadı/depo" biçiminde.
    /// Boşken denetim yapılmaz. Depo: https://github.com/huseyinkocabas/vexa-gecit
    public static let releasesRepository = "huseyinkocabas/vexa-gecit"

    /// Engine listens only on loopback; the PAC file and the proxy share one port.
    public static let loopbackHost = "127.0.0.1"
    public static let defaultPort: UInt16 = 47321
    public static let allowedPorts: ClosedRange<UInt16> = 47321...47330
    public static let pacPath = "/gecit.pac"

    public static func pacURL(port: UInt16) -> String {
        "http://\(loopbackHost):\(port)\(pacPath)"
    }

    /// True for any PAC URL this app could have written, regardless of port.
    public static func isOwnedPACURL(_ url: String?) -> Bool {
        guard let url, url.hasPrefix("http://\(loopbackHost):"), url.hasSuffix(pacPath) else { return false }
        let portPart = url.dropFirst("http://\(loopbackHost):".count).dropLast(pacPath.count)
        guard let port = UInt16(portPart) else { return false }
        return allowedPorts.contains(port)
    }

    public enum Helper {
        /// Bump whenever the helper binary or protocol changes; the app reinstalls on mismatch.
        public static let version = "3"
        public static let label = "com.huseyinkocabas.gecit.helper"
        public static let installPath = "/Library/PrivilegedHelperTools/com.huseyinkocabas.gecit.helper"
        public static let plistPath = "/Library/LaunchDaemons/com.huseyinkocabas.gecit.helper.plist"
        public static let socketPath = "/var/run/com.huseyinkocabas.gecit.helper.sock"
        public static let stateDirectory = "/Library/Application Support/Gecit"
        public static let statePath = "/Library/Application Support/Gecit/helper-state.json"
    }
}
