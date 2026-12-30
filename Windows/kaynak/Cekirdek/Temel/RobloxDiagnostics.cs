using System.Globalization;
using System.Text;
using System.Text.RegularExpressions;

namespace Gecit;

public enum RobloxStage { Launch, Bootstrap, Authentication, Content, GameLaunch, GameConnection, Unknown }

public enum RobloxTransport { Process, Dns, TcpTls, Udp }

public enum RobloxCause
{
    ProcessStarted, RequestObserved, TlsVerificationFailed, TlsHandshakeFailed,
    DnsFailed, TimedOut, ConnectionFailed, HttpFailed, UdpObserved,
}

public static class RobloxStages
{
    public static RobloxStage ForHost(string host) => host.ToLowerInvariant() switch
    {
        "clientsettingscdn.roblox.com" or "clientsettings.roblox.com" or "clientsettings.api.roblox.com" => RobloxStage.Bootstrap,
        "auth.roblox.com" or "users.roblox.com" or "captcha.roblox.com" or "cdn.arkoselabs.com" or "roblox-api.arkoselabs.com" => RobloxStage.Authentication,
        "gamejoin.roblox.com" or "assetgame.roblox.com" => RobloxStage.GameLaunch,
        "assetdelivery.roblox.com" or "games.roblox.com" => RobloxStage.Content,
        var h => HostMatcher.MatchesSuffix(h, ["rbxcdn.com"]) ? RobloxStage.Content : RobloxStage.Unknown,
    };

    public static string Title(this RobloxStage s) => s switch
    {
        RobloxStage.Launch => "Uygulama başlatma",
        RobloxStage.Bootstrap => "Başlangıç ayarları",
        RobloxStage.Authentication => "Oturum açma",
        RobloxStage.Content => "Oyun bilgileri / içerik",
        RobloxStage.GameLaunch => "Oyuna katılma isteği",
        RobloxStage.GameConnection => "Oyun sunucusu bağlantısı",
        _ => "Aşama belirlenemedi",
    };

    public static string Explanation(this RobloxCause c) => c switch
    {
        RobloxCause.ProcessStarted => "Uygulama başlatma kaydı görüldü; oturum açıldığı anlamına gelmez.",
        RobloxCause.RequestObserved => "Bu aşamaya ait istek görüldü; tamamlandığı doğrulanmadı.",
        RobloxCause.TlsVerificationFailed => "Roblox TLS sertifika doğrulamasını reddetti (TlsVerificationFail). DNS yönlendirmesi veya sertifika zinciri ayrıca incelenmeli.",
        RobloxCause.TlsHandshakeFailed => "Roblox TLS bağlantısını kuramadı (SslConnectFail).",
        RobloxCause.DnsFailed => "Ad çözümleme başarısız.",
        RobloxCause.TimedOut => "Bağlantı zaman aşımına uğradı.",
        RobloxCause.ConnectionFailed => "Bağlantı kurulamadı veya kesildi.",
        RobloxCause.HttpFailed => "HTTP / Roblox hata yanıtı görüldü.",
        _ => "UDP oyun trafiğine ait kayıt görüldü; başarılı bir oyun oturumu kanıtlanmadı.",
    };
}

/// <summary>
/// Ayrıştırıcıdan yalnızca sabit türler, zaman ve sayısal hata kodu çıkar. Ham satır, adres, başlık,
/// çerez, giriş verisi ya da kimlik saklanmaz.
/// </summary>
public sealed record RobloxDiagnostic(RobloxStage Stage, RobloxTransport Transport, RobloxCause Cause, int? Code = null)
{
    public DateTime Date { get; init; } = DateTime.Now;
    public bool IsFailure => Cause is not (RobloxCause.ProcessStarted or RobloxCause.RequestObserved or RobloxCause.UdpObserved);
    public string SafeLogLine => $"Roblox aşama={Stage} taşıma={Transport} neden={Cause}" + (Code is { } c ? $" kod={c}" : "");
    public bool SameAs(RobloxDiagnostic? o) => o is not null && o.Stage == Stage && o.Cause == Cause && o.Code == Code;
}

public static partial class RobloxLogParser
{
    private static readonly string[] KnownHosts =
    [
        "clientsettingscdn.roblox.com", "clientsettings.roblox.com", "auth.roblox.com", "users.roblox.com",
        "gamejoin.roblox.com", "assetgame.roblox.com", "assetdelivery.roblox.com", "setup.rbxcdn.com", "games.roblox.com",
    ];

    [GeneratedRegex(@"(http status code:|error code:)\s*([0-9]{1,4})\b", RegexOptions.CultureInvariant)]
    private static partial Regex CodePattern();

    /// <summary>Satırlar farklı iş parçacıklarından karışık gelir: her satır yalnızca kendi içeriğiyle değerlendirilir.</summary>
    public static RobloxDiagnostic? Parse(string line)
    {
        var t = line.ToLowerInvariant();
        bool Has(string s) => t.Contains(s, StringComparison.Ordinal);

        var stage = RobloxStage.Unknown;
        var host = Array.Find(KnownHosts, Has);
        if (host is not null) stage = RobloxStages.ForHost(host);
        if (Has("applicationdidfinishlaunching")) return new(RobloxStage.Launch, RobloxTransport.Process, RobloxCause.ProcessStarted);
        if (Has("[flog::updatecontroller]") || Has("settingsurl:") || Has("fetch flag exception")) stage = RobloxStage.Bootstrap;
        if (Has("[flog::login") || Has("[flog::authentication")) stage = RobloxStage.Authentication;
        if (Has("[flog::gamejoin")) stage = RobloxStage.GameLaunch;
        if (Has("[flog::contentprovider")) stage = RobloxStage.Content;
        var udp = Has("[flog::network]") && (Has("raknet") || Has("udp") || Has("udmux"));
        if (udp) stage = RobloxStage.GameConnection;
        var stream = udp ? RobloxTransport.Udp : RobloxTransport.TcpTls;

        if (Has("tlsverificationfail")) return new(stage, RobloxTransport.TcpTls, RobloxCause.TlsVerificationFailed);
        if (Has("sslconnectfail")) return new(stage, RobloxTransport.TcpTls, RobloxCause.TlsHandshakeFailed);
        if (Has("could not resolve") || Has("couldn't resolve") || Has("dns resolution failed") || Has("dnsresolve"))
            return new(stage, RobloxTransport.Dns, RobloxCause.DnsFailed);
        if (Has("timedout") || Has("timed out") || Has("connection timeout")) return new(stage, stream, RobloxCause.TimedOut);
        if (Has("connectfail") || Has("connection refused") || Has("connection reset")) return new(stage, stream, RobloxCause.ConnectionFailed);
        if (Has("http status code: -1")) return new(stage, RobloxTransport.TcpTls, RobloxCause.ConnectionFailed);
        if (CodePattern().Match(t) is { Success: true } m)
        {
            var code = int.Parse(m.Groups[2].Value, CultureInfo.InvariantCulture);
            if (m.Groups[1].Value == "error code:" || code >= 400) return new(stage, stream, RobloxCause.HttpFailed, code);
        }
        if (udp) return new(stage, RobloxTransport.Udp, RobloxCause.UdpObserved);
        return host is null ? null : new(stage, RobloxTransport.TcpTls, RobloxCause.RequestObserved);
    }
}

/// <summary>Roblox Player günlüğünü sınırlı parçalarla okur. Ham satırlar dışarı verilmez.</summary>
public sealed class RobloxLogReader(string directory)
{
    private const int MaxChunk = 262_144;
    private readonly Dictionary<string, long> _offsets = new(StringComparer.OrdinalIgnoreCase);

    private List<FileInfo> Files()
    {
        try
        {
            return [.. new DirectoryInfo(directory).EnumerateFiles("*.log")
                .Where(f => f.Name.Contains("_Player_", StringComparison.Ordinal) && !f.Name.Contains("CrashHandler", StringComparison.Ordinal))
                .OrderByDescending(f => f.LastWriteTimeUtc)];
        }
        catch (Exception e) when (e is IOException or UnauthorizedAccessException) { return []; }
    }

    /// <summary>Var olan günlükler okunmuş sayılır; önceki oturumun hataları yeniymiş gibi gösterilmez.</summary>
    public void BeginSession()
    {
        _offsets.Clear();
        foreach (var f in Files()) _offsets[f.FullName] = f.Length;
    }

    public List<RobloxDiagnostic> LatestSnapshot() =>
        Files().FirstOrDefault() is { } f ? [.. Parse(Read(f.FullName, 0).Lines).TakeLast(20)] : [];

    public List<RobloxDiagnostic> Poll()
    {
        if (Files().FirstOrDefault() is not { } f) return [];
        var (lines, offset) = Read(f.FullName, _offsets.GetValueOrDefault(f.FullName));
        _offsets[f.FullName] = offset;
        return [.. Parse(lines)];
    }

    private static IEnumerable<RobloxDiagnostic> Parse(IEnumerable<string> lines) =>
        lines.Select(RobloxLogParser.Parse).OfType<RobloxDiagnostic>();

    private static (string[] Lines, long Offset) Read(string path, long since)
    {
        try
        {
            using var file = new FileStream(path, FileMode.Open, FileAccess.Read, FileShare.ReadWrite | FileShare.Delete);
            var end = file.Length;
            var start = Math.Max(since <= end ? since : 0, end - MaxChunk);
            file.Position = start;
            var buffer = new byte[(int)Math.Min(MaxChunk, end - start)];
            var n = file.ReadAtLeast(buffer, buffer.Length, throwOnEndOfStream: false);
            var newline = Array.LastIndexOf(buffer, (byte)'\n', Math.Max(0, n - 1), n);
            if (newline < 0) return ([], start);
            var lines = Encoding.UTF8.GetString(buffer, 0, newline + 1).Split('\n', StringSplitOptions.RemoveEmptyEntries);
            // Ortadan başlandıysa ilk satır yarımdır.
            return (start > since && since <= end && lines.Length > 0 ? lines[1..] : lines, start + newline + 1);
        }
        catch (Exception e) when (e is IOException or UnauthorizedAccessException) { return ([], since); }
    }
}
