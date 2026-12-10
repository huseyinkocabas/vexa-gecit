import Foundation

/// Domains routed through the engine. Everything else stays DIRECT and is never touched.
public enum DiscordDomains {
    public static let suffixes: [String] = [
        "discord.com",
        "discord.gg",
        "discord.co",
        "discord.dev",
        "discord.gift",
        "discord.new",
        "discord.media",
        "discord.store",
        "discordapp.com",
        "discordapp.net",
        "discordcdn.com",
        "discordstatus.com",
        "discordactivities.com",
        "discordsays.com",
        "dis.gd",
    ]

    /// Case-insensitive suffix match on label boundaries ("xdiscord.com" does not match).
    public static func matches(_ host: String, suffixes: [String] = suffixes) -> Bool {
        var h = host.lowercased()
        if h.hasSuffix(".") { h.removeLast() }
        return suffixes.contains { h == $0 || h.hasSuffix("." + $0) }
    }
}
