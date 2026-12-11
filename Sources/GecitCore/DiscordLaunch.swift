import Foundation

/// Discord masaüstünü Geçit ile açmak için süreç başına ayarlar.
///
/// Neden gerekli: Discord'un ana penceresi (Chromium) sistem PAC'ini izler, ama sesli
/// görüşmenin çalıştığı doğrulanan düzen, PAC adresinin Discord'a başlatırken doğrudan
/// verildiği düzendir. Güncelleyici (`updater_bootstrap`) ise PAC okumaz; yalnızca
/// HTTPS_PROXY ortam değişkenini izler. Sistem ayarlarına ve DNS'e dokunulmaz.
public enum DiscordLaunch {
    public static let bundleID = "com.hnc.Discord"

    /// Chromium'a verilen PAC adresi; motor durunca PAC alınamaz ve Chromium doğrudan bağlanır.
    public static func arguments(port: UInt16) -> [String] {
        ["--proxy-pac-url=\(Gecit.pacURL(port: port))"]
    }

    /// Güncelleyici için ortam değişkenleri (Roblox köprüsüyle aynı biçim).
    public static func environment(port: UInt16) -> [String: String] {
        RobloxProxyEnvironment.overrides(port: port)
    }
}
