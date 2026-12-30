using System.Net;
using System.Net.Sockets;

namespace Gecit;

/// <summary>
/// Proxy hedefleri için ad ve adres kuralları. Motor yalnızca loopback'te dinler ama aynı
/// bilgisayardaki her süreç ona bağlanabilir; bu yüzden yerel ağ ve loopback hedeflerine
/// aktarım yapılmaz (SSRF koruması).
/// </summary>
public static class AddressPolicy
{
    /// <summary>Harf, rakam, '-', '_', '.' ve IPv6 için ':'. En fazla 253 karakter.</summary>
    public static bool IsValidHostSyntax(string host) =>
        host.Length is > 0 and <= 253 && host.All(c => char.IsAsciiLetterOrDigit(c) || c is '-' or '.' or '_' or ':');

    /// <summary><c>localhost</c> ve <c>*.localhost</c> her zaman loopback'e çözülür.</summary>
    public static bool IsLoopbackName(string host)
    {
        var h = host.ToLowerInvariant().Trim('.');
        return h == "localhost" || h.EndsWith(".localhost", StringComparison.Ordinal);
    }

    /// <summary>
    /// Sabit IP; loopback, özel ağ, bağlantı-yerel, CGNAT, çoklu yayın veya ayrılmış aralıktaysa true.
    /// IP olmayan metin için false. "127.1" gibi kısaltılmış yazımlar da IP sayılır.
    /// </summary>
    public static bool IsNonPublicAddress(string text) => IPAddress.TryParse(text, out var ip) && IsNonPublic(ip);

    public static bool IsNonPublic(IPAddress ip)
    {
        if (ip.IsIPv4MappedToIPv6) ip = ip.MapToIPv4();
        var b = ip.GetAddressBytes();
        if (ip.AddressFamily == AddressFamily.InterNetwork)
        {
            return b[0] == 0 || b[0] == 10 || b[0] == 127
                || (b[0] == 100 && (b[1] & 0xC0) == 64)     // 100.64/10 CGNAT
                || (b[0] == 169 && b[1] == 254)
                || (b[0] == 172 && (b[1] & 0xF0) == 16)
                || (b[0] == 192 && b[1] == 168)
                || b[0] >= 224;                               // çoklu yayın ve ayrılmış
        }
        return ip.Equals(IPAddress.IPv6Any) || ip.Equals(IPAddress.IPv6Loopback)
            || (b[0] & 0xFE) == 0xFC                          // fc00::/7
            || (b[0] == 0xFE && (b[1] & 0xC0) == 0x80)        // fe80::/10
            || b[0] == 0xFF;                                  // ff00::/8
    }
}
