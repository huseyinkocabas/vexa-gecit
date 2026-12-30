namespace Gecit;

/// <summary>Motorun uygulayabildiği DPI aşma yöntemleri.</summary>
public enum Strategy
{
    /// <summary>ClientHello, SNI adının içinden iki TLS kaydına bölünür; tek yazma.</summary>
    TlsRecordSni,
    /// <summary>ClientHello ilk el sıkışma baytından sonra bölünür; tek yazma.</summary>
    TlsRecordFirst,
    /// <summary>SNI kaydı bölünür ve iki kayıt ayrı TCP segmentleriyle gider.</summary>
    TlsRecordSniTcp,
    /// <summary>Pakete dokunulmaz; yalnızca doğru DNS.</summary>
    DnsOnly,
}

public enum DohProvider { Cloudflare, Google }

public static class StrategyInfo
{
    /// <summary>Otomatik seçicinin deneme sırası.</summary>
    public static readonly Strategy[] AutoOrder =
        [Strategy.TlsRecordSni, Strategy.TlsRecordFirst, Strategy.TlsRecordSniTcp, Strategy.DnsOnly];

    public static readonly Strategy[] All = AutoOrder;

    public static string Id(this Strategy s) => s switch
    {
        Strategy.TlsRecordSni => "tlsrec-sni",
        Strategy.TlsRecordFirst => "tlsrec-1",
        Strategy.TlsRecordSniTcp => "tlsrec-sni-tcp",
        _ => "dns-only",
    };

    public static Strategy? Parse(string? id) => id is null ? null : All.Cast<Strategy?>().FirstOrDefault(s => s!.Value.Id() == id);

    public static string Title(this Strategy s) => s switch
    {
        Strategy.TlsRecordSni => "TLS kayıt bölme (SNI)",
        Strategy.TlsRecordFirst => "TLS kayıt bölme (baş)",
        Strategy.TlsRecordSniTcp => "TLS kayıt + TCP bölme",
        _ => "Yalnızca DNS düzeltme",
    };

    public static string Detail(this Strategy s) => s switch
    {
        Strategy.TlsRecordSni => "İlk ClientHello iki TLS kaydına bölünür; tek yazma, ek bekleme yok.",
        Strategy.TlsRecordFirst => "Bölme noktası el sıkışmanın ilk baytı; tek yazma, ek bekleme yok.",
        Strategy.TlsRecordSniTcp => "Kayıtlar ayrı TCP segmentleriyle gönderilir; bağlantı başına ~10 ms ek.",
        _ => "Paketlere dokunulmaz; motorun kapsadığı hizmet adları şifreli DNS ile çözülür.",
    };

    /// <summary>Düşük olan daha az müdahalelidir.</summary>
    public static int OverheadRank(this Strategy s) => s switch
    {
        Strategy.DnsOnly => 0,
        Strategy.TlsRecordSniTcp => 2,
        _ => 1,
    };

    public static string Id(this DohProvider p) => p == DohProvider.Google ? "google" : "cloudflare";

    public static DohProvider? ParseProvider(string? id) => id switch
    {
        "cloudflare" => DohProvider.Cloudflare,
        "google" => DohProvider.Google,
        _ => null,
    };

    public static string Title(this DohProvider p) => p == DohProvider.Google ? "Google (8.8.8.8)" : "Cloudflare (1.1.1.1)";

    /// <summary>IP ile adreslenir; engellenen sistem DNS'ine hiç gidilmez.</summary>
    public static Uri[] Endpoints(this DohProvider p) => p == DohProvider.Google
        ? [new("https://8.8.8.8/dns-query"), new("https://8.8.4.4/dns-query")]
        : [new("https://1.1.1.1/dns-query"), new("https://1.0.0.1/dns-query")];
}
