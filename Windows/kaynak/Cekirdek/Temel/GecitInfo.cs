using System.Globalization;

namespace Gecit;

/// <summary>Uygulama, motor ve testlerin paylaştığı sabitler.</summary>
public static class GecitInfo
{
    public const string AppVersion = "0.3.1";

    /// <summary>Güncelleme denetiminin baktığı GitHub deposu ("kullanıcıadı/depo").</summary>
    public const string ReleasesRepository = "huseyinkocabas/vexa-gecit";

    /// <summary>Motor yalnızca loopback'te dinler; PAC dosyası ve proxy aynı portu paylaşır.</summary>
    public const string LoopbackHost = "127.0.0.1";
    public const int DefaultPort = 47321;
    public const int LastPort = 47330;
    public const string PacPath = "/gecit.pac";

    public static IEnumerable<int> AllowedPorts => Enumerable.Range(DefaultPort, LastPort - DefaultPort + 1);

    public static string PacUrl(int port) => string.Create(CultureInfo.InvariantCulture, $"http://{LoopbackHost}:{port}{PacPath}");

    /// <summary>Port ne olursa olsun, bu uygulamanın yazmış olabileceği bir PAC adresi mi?</summary>
    public static bool IsOwnedPacUrl(string? url)
    {
        const string prefix = "http://" + LoopbackHost + ":";
        if (url is null || url.Length <= prefix.Length + PacPath.Length
            || !url.StartsWith(prefix, StringComparison.Ordinal) || !url.EndsWith(PacPath, StringComparison.Ordinal)) return false;
        var part = url[prefix.Length..^PacPath.Length];
        return int.TryParse(part, NumberStyles.None, CultureInfo.InvariantCulture, out var port)
            && port is >= DefaultPort and <= LastPort;
    }
}
