namespace Gecit;

/// <summary>Motor üzerinden yönlendirilen Discord alanları. Geri kalan her şey doğrudan gider.</summary>
public static class DiscordDomains
{
    public static readonly string[] Suffixes =
    [
        "discord.com", "discord.gg", "discord.co", "discord.dev", "discord.gift", "discord.new",
        "discord.media", "discord.store", "discordapp.com", "discordapp.net", "discordcdn.com",
        "discordstatus.com", "discordactivities.com", "discordsays.com", "dis.gd",
    ];

    public static bool Matches(string host) => HostMatcher.MatchesSuffix(host, Suffixes);
}

/// <summary>
/// Roblox'un kendi web/API/CDN alanları ve Roblox'un belgelediği iki CAPTCHA adresi.
/// Kaynaklar ana README'dedir.
/// </summary>
public static class RobloxDomains
{
    public static readonly string[] Suffixes = ["roblox.com", "rbxcdn.com"];
    public static readonly string[] ExactHosts = ["cdn.arkoselabs.com", "roblox-api.arkoselabs.com"];

    public static bool Matches(string host) =>
        HostMatcher.MatchesSuffix(host, Suffixes) || ExactHosts.Contains(HostMatcher.Normalize(host), StringComparer.Ordinal);
}

public static class HostMatcher
{
    public static string Normalize(string host)
    {
        var h = host.ToLowerInvariant();
        return h.EndsWith('.') ? h[..^1] : h;
    }

    /// <summary>Etiket sınırında sonek eşleşmesi ("xdiscord.com" eşleşmez).</summary>
    public static bool MatchesSuffix(string host, IEnumerable<string> suffixes)
    {
        var h = Normalize(host);
        return suffixes.Any(s => h == s || h.EndsWith("." + s, StringComparison.Ordinal));
    }
}

public enum Route { Protected, EncryptedDns, SystemDirect, Denied }

/// <summary>Hem PAC üretimini hem motorun kabul kuralını belirleyen tek kapsam.</summary>
public sealed record ServiceScope(bool DiscordEnabled = true, bool RobloxEnabled = false)
{
    public IEnumerable<string> Suffixes =>
        (DiscordEnabled ? DiscordDomains.Suffixes : []).Concat(RobloxEnabled ? RobloxDomains.Suffixes : []);

    public IEnumerable<string> ExactHosts => RobloxEnabled ? RobloxDomains.ExactHosts : [];

    public bool Matches(string host) =>
        (DiscordEnabled && DiscordDomains.Matches(host)) || (RobloxEnabled && RobloxDomains.Matches(host));

    public Route RouteFor(string host, bool nativeBridge, bool nativeActive)
    {
        if (!nativeBridge) return Matches(host) ? Route.Protected : Route.Denied;
        if (!nativeActive) return Route.SystemDirect;
        if (RobloxEnabled && RobloxDomains.Matches(host)) return Route.Protected;
        var local = host.ToLowerInvariant().Trim('.');
        if (AddressPolicy.IsLoopbackName(local) || local.EndsWith(".local", StringComparison.Ordinal) || !local.Contains('.'))
            return Route.SystemDirect;
        // Bu sürecin açık proxy'sine verdiği bütün genel adlar şifreli DNS kullanır; değişken
        // sunucu adları engellenen sistem DNS'ine sessizce düşmesin. TLS bölme yalnızca kapsama uygulanır.
        return Route.EncryptedDns;
    }
}

public static class Pac
{
    /// <summary>
    /// Seçili hizmetler için PAC betiği. <c>dnsResolve</c>/<c>isInNet</c> bilerek kullanılmaz: tarayıcı
    /// adları engellenen sistem DNS'iyle çözmeye kalkardı. Sondaki DIRECT, motor durursa ağı bozmaz.
    /// </summary>
    public static string Script(int port, IEnumerable<string> suffixes, IEnumerable<string>? exactHosts = null)
    {
        var parts = suffixes.Select(s => $"h == \"{s}\" || dnsDomainIs(h, \".{s}\")")
            .Concat((exactHosts ?? []).Select(h => $"h == \"{h}\"")).ToList();
        var condition = parts.Count == 0 ? "false" : string.Join(" ||\n        ", parts);
        return "function FindProxyForURL(url, host) {\n"
            + "  var h = host.toLowerCase();\n"
            + "  if (h.charAt(h.length - 1) == \".\") h = h.slice(0, -1);\n"
            + $"  if ({condition}) {{\n"
            + $"    return \"PROXY {GecitInfo.LoopbackHost}:{port}; DIRECT\";\n"
            + "  }\n"
            + "  return \"DIRECT\";\n"
            + "}\n";
    }
}

/// <summary>Yalnızca Geçit'in açtığı sürece verilen proxy ayarları. Sistem geneli ortam değişmez.</summary>
public static class ProcessProxy
{
    public static IReadOnlyDictionary<string, string> Environment(int port)
    {
        // Windows'ta ortam değişkeni adları büyük/küçük harf ayırmaz; tek yazım yeterlidir.
        var proxy = $"http://{GecitInfo.LoopbackHost}:{port}";
        return new Dictionary<string, string>
        {
            ["HTTPS_PROXY"] = proxy,
            ["HTTP_PROXY"] = proxy,
            ["ALL_PROXY"] = proxy,
            ["NO_PROXY"] = "localhost,127.0.0.1,::1",
        };
    }

    /// <summary>
    /// Discord'a (Chromium) doğrudan verilen PAC adresi. Mac'te sesli görüşmenin çalıştığı doğrulanan
    /// düzen budur. Motor durunca PAC alınamaz ve Chromium doğrudan bağlanır.
    /// </summary>
    public static string DiscordArgument(int port) => $"--proxy-pac-url={GecitInfo.PacUrl(port)}";
}
