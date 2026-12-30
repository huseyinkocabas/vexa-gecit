using System.Globalization;
using System.IO.Compression;
using System.Runtime.InteropServices;
using System.Text;

namespace Gecit.App;

/// <summary>Bilgisayara özgü kısımların kendi kendini denetimi. Her adım tek tek "geçti/kaldı" yazar.</summary>
public static class SelfCheck
{
    /// <param name="changeProxy">true ise proxy ayarı kısa süreliğine açılıp geri alınır; yalnızca Geçit kapalıyken.</param>
    public static string Run(IPlatform platform, ProxyManager proxy, bool changeProxy)
    {
        var output = new StringBuilder();
        void Step(string name, Func<string> body)
        {
            try { output.AppendLine($"[TAMAM] {name}: {body()}"); }
            catch (Exception e) { output.AppendLine($"[HATA]  {name}: {e.GetType().Name}: {e.Message}"); }
        }

        var system = platform.Proxy;
        Step("Proxy ayarını oku", () => string.Join("; ", system.Connections().Select((c, i) => $"{(i == 0 ? "LAN" : $"bağlantı {i}")} {Describe(system.Read(c))}")));
        if (changeProxy) Step("Proxy ayarını yaz ve geri al", () => RoundTrip(system, proxy));
        if (OperatingSystem.IsWindows()) Step("PAC dosyasını Windows'a çalıştır", EvaluatePac);
        Step("Discord", () => platform.Apps.DiscordInstalled ? $"kurulu, {(platform.Apps.DiscordRunning ? "açık" : "kapalı")}" : "bulunamadı");
        Step("Roblox", () => platform.Apps.RobloxInstalled ? $"kurulu, {platform.Apps.RunningRoblox().Length} süreç açık" : "bulunamadı");
        Step("Windows açılınca başlat", () => platform.Login.IsEnabled ? "açık" : "kapalı");
        Step("Veri klasörüne yazma", () =>
        {
            Directory.CreateDirectory(platform.DataDirectory);
            var file = Path.Combine(platform.DataDirectory, "deneme.tmp");
            File.WriteAllText(file, "x");
            File.Delete(file);
            return "yazılabiliyor";
        });
        return output.ToString();
    }

    /// <summary>PAC adresi başka bir programa ait olabilir; adresin kendisi rapora yazılmaz.</summary>
    private static string Describe(ProxyState s) =>
        $"pac={(s.PacEnabled ? GecitInfo.IsOwnedPacUrl(s.PacUrl) ? "Geçit" : "başka" : "kapalı")} otomatik-algıla={(s.AutoDetect ? "açık" : "kapalı")}";

    private static string RoundTrip(ISystemProxy system, ProxyManager proxy)
    {
        var before = system.Connections().ToDictionary(c => c, system.Read);
        try
        {
            proxy.Apply(GecitInfo.LastPort);
            if (system.Read("") is var s && (!s.PacEnabled || s.PacUrl != GecitInfo.PacUrl(GecitInfo.LastPort) || s.AutoDetect))
                throw new InvalidOperationException($"yazılan ayar okunamadı ({Describe(s)})");
        }
        finally { proxy.Restore(); }
        foreach (var (connection, state) in before)
            if (system.Read(connection) != state) throw new InvalidOperationException($"eski ayar birebir geri gelmedi ({Describe(system.Read(connection))})");
        return "yazıldı, okundu ve eski hâline döndü";
    }

    /// <summary>Geçici bir motorla: Windows, Discord'u motora, başka bir siteyi doğrudan yönlendirmeli.</summary>
    private static string EvaluatePac()
    {
        if (!OperatingSystem.IsWindows()) return "atlandı";
        using var engine = new EngineController(Environment.ProcessPath!);
        Task.Run(() => engine.StartAsync(new EngineOptions(Strategy.TlsRecordSni, DohProvider.Cloudflare))).GetAwaiter().GetResult();
        var pac = GecitInfo.PacUrl(engine.Port);
        var discord = WinHttpPacProxy.Evaluate(pac, "https://discord.com/", out var e1);
        var other = WinHttpPacProxy.Evaluate(pac, "https://example.com/", out var e2);
        if (discord?.Port != engine.Port) throw new InvalidOperationException($"discord.com motora yönlenmedi (sonuç {discord?.Port.ToString() ?? "doğrudan"}, kod {e1})");
        if (other is not null) throw new InvalidOperationException($"example.com motora yönlendi (kod {e2})");
        return "discord.com motora, diğer siteler doğrudan";
    }
}

/// <summary>
/// Deneyen kişinin gönderebileceği tek dosya: özet, günlükler ve kendi kendini denetim sonucu.
/// Kullanıcı adı ve ağ adresi dosyaya yazılmaz; hiçbir yere kendiliğinden gönderilmez.
/// </summary>
public static class DiagnosticsExport
{
    public static string Create(IPlatform platform, ProxyManager proxy, AppLog log, string summary, bool changeProxy)
    {
        var text = new StringBuilder()
            .AppendLine($"Vexa Geçit {GecitInfo.AppVersion} tanılama dosyası")
            .AppendLine(DateTime.Now.ToString("yyyy-MM-dd HH:mm:sszzz", CultureInfo.InvariantCulture))
            .AppendLine($"{RuntimeInformation.OSDescription} {RuntimeInformation.OSArchitecture} · {RuntimeInformation.FrameworkDescription}")
            .AppendLine().AppendLine("== Durum ==").AppendLine(summary)
            .AppendLine("== Kendi kendini denetim ==").AppendLine(SelfCheck.Run(platform, proxy, changeProxy)).ToString();

        Directory.CreateDirectory(platform.ExportDirectory);
        var path = Path.Combine(platform.ExportDirectory, $"Vexa-Gecit-tanilama-{DateTime.Now.ToString("yyyyMMdd-HHmmss", CultureInfo.InvariantCulture)}.zip");
        using var zip = ZipFile.Open(path, ZipArchiveMode.Create);
        Add(zip, "ozet.txt", text);
        foreach (var file in (string[])[log.FilePath + ".1", log.FilePath, log.EnginePath, Path.Combine(log.Folder, "cokme.log")])
            if (ReadShared(file) is { } content) Add(zip, Path.GetFileName(file), content);
        return path;
    }

    private static void Add(ZipArchive zip, string name, string content)
    {
        using var writer = new StreamWriter(zip.CreateEntry(name).Open(), new UTF8Encoding(encoderShouldEmitUTF8Identifier: true));
        writer.Write(Redact(content));
    }

    /// <summary>Kullanıcı klasörünün yolu (kullanıcı adını içerir) gizlenir.</summary>
    public static string Redact(string text)
    {
        var profile = Environment.GetFolderPath(Environment.SpecialFolder.UserProfile);
        return profile.Length > 3 ? text.Replace(profile, "%KULLANICI%", StringComparison.OrdinalIgnoreCase) : text;
    }

    private static string? ReadShared(string path)
    {
        try
        {
            using var reader = new StreamReader(new FileStream(path, FileMode.Open, FileAccess.Read, FileShare.ReadWrite | FileShare.Delete), Encoding.UTF8);
            return reader.ReadToEnd();
        }
        catch (Exception e) when (e is IOException or UnauthorizedAccessException) { return null; }
    }
}
