import Foundation

/// Roblox's first-party web/API/CDN hosts and the two CAPTCHA hosts explicitly
/// documented by Roblox. See README.md for sources, date and native/UDP limits.
public enum RobloxDomains {
    public static let suffixes = ["roblox.com", "rbxcdn.com"]
    public static let exactHosts = ["cdn.arkoselabs.com", "roblox-api.arkoselabs.com"]

    public static func matches(_ host: String) -> Bool {
        var h = host.lowercased()
        if h.hasSuffix(".") { h.removeLast() }
        return DiscordDomains.matches(h, suffixes: suffixes) || exactHosts.contains(h)
    }
}

/// One immutable scope drives both PAC generation and proxy admission.
public struct ServiceScope: Sendable {
    public enum Route: Equatable, Sendable { case protected, encryptedDNS, systemDirect, denied }
    /// Discord kapatılırsa adları ne PAC'e girer ne de motor tarafından taşınır.
    public var discordEnabled: Bool
    public var robloxEnabled: Bool
    public init(discordEnabled: Bool = true, robloxEnabled: Bool = false) {
        self.discordEnabled = discordEnabled
        self.robloxEnabled = robloxEnabled
    }
    public var suffixes: [String] {
        (discordEnabled ? DiscordDomains.suffixes : []) + (robloxEnabled ? RobloxDomains.suffixes : [])
    }
    public var exactHosts: [String] { robloxEnabled ? RobloxDomains.exactHosts : [] }
    public func matches(_ host: String) -> Bool {
        (discordEnabled && DiscordDomains.matches(host)) || (robloxEnabled && RobloxDomains.matches(host))
    }
    public func route(_ host: String, nativeBridge: Bool, nativeActive: Bool) -> Route {
        if nativeBridge {
            guard nativeActive else { return .systemDirect }
            if robloxEnabled && RobloxDomains.matches(host) { return .protected }
            let local = host.lowercased().trimmingCharacters(in: CharacterSet(charactersIn: "."))
            if local == "localhost" || local.hasSuffix(".localhost") || local.hasSuffix(".local") || !local.contains(".") {
                return .systemDirect
            }
            // All public names supplied by this process's explicit proxy must use
            // the selected resolver. Dynamic backend names must not silently fall
            // back to the blocked system DNS. Only the known service scope gets TLS
            // splitting; unknown services retain their original TLS handshake.
            return .encryptedDNS
        }
        return matches(host) ? .protected : .denied
    }
}
