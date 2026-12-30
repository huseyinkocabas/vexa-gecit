using System.Diagnostics;
using System.Net;
using System.Net.Security;
using System.Net.Sockets;
using System.Security.Authentication;
using Gecit.Engine;

namespace Gecit.App;

public enum ScanService { Discord, Roblox }

public enum ConnectKind { Connected, Refused, Unreachable, Timeout, Reset, Certificate, Other }

/// <summary>Tek bir TCP ya da TLS bağlantı denemesinin sonucu.</summary>
public sealed record ConnectOutcome(ConnectKind Kind, int? Milliseconds = null, string? Detail = null)
{
    public bool IsConnected => Kind == ConnectKind.Connected;
    public string Title => Kind switch
    {
        ConnectKind.Connected => $"bağlandı ({Milliseconds} ms)",
        ConnectKind.Refused => "bağlantı reddedildi",
        ConnectKind.Unreachable => "sunucuya ulaşılamadı",
        ConnectKind.Timeout => "zaman aşımı",
        ConnectKind.Reset => "bağlantı kesildi",
        ConnectKind.Certificate => "sertifika geçersiz",
        _ => Detail ?? "bilinmeyen hata",
    };
}

public enum DnsFinding { Correct, WrongAddress, NoAnswer, Unknown }
public enum DirectFinding { Open, Dpi, IpBlocked, Tampered, Unknown }

public sealed record ServiceScan(ScanService Service, string[] SystemAddresses, string[] EncryptedAddresses,
    DnsFinding Dns, DirectFinding Direct, string DirectDetail)
{
    public IReadOnlyList<StrategyResult> Profiles { get; init; } = [];
    public Strategy? Recommended => ProfileSelector.Choose(Profiles);
    public bool IsClear => Dns == DnsFinding.Correct && Direct == DirectFinding.Open;
    public string Summary => ScanAnalysis.Summary(Service, Dns, Direct, Recommended, Profiles.Count > 0);
}

public sealed record HealthScan(bool HasIPv6, ConnectOutcome Internet, int? LatencyMs, int? SystemDnsMs, DohProvider Provider, ConnectOutcome EncryptedDns);

public sealed record NetworkScanReport(DateTime Date, string NetworkKey, HealthScan Health, IReadOnlyList<ServiceScan> Services, string? EngineError)
{
    public ServiceScan? Of(ScanService s) => Services.FirstOrDefault(x => x.Service == s);

    /// <summary>Tek satırlık özet; adres ve ağ adı içermez.</summary>
    public string LogLine => $"internet={(Health.Internet.IsConnected ? "ok" : "yok")} gecikme={Health.LatencyMs?.ToString() ?? "-"} "
        + $"dns={Health.SystemDnsMs?.ToString() ?? "-"} doh={(Health.EncryptedDns.IsConnected ? "ok" : "yok")} "
        + string.Join(' ', Services.Select(s => $"{s.Service}[dns={s.Dns} dogrudan={s.Direct} "
            + $"profiller={string.Join(',', s.Profiles.Select(p => $"{p.Strategy.Id()}:{p.Passed}/{p.Total}"))} oneri={s.Recommended?.Id() ?? "-"}]"))
        + (EngineError is null ? "" : $" motor-hatasi={EngineError}");
}

/// <summary>Karar kuralları: saf işlevler, test edilir.</summary>
public static class ScanAnalysis
{
    public static string Title(this DnsFinding f) => f switch
    {
        DnsFinding.Correct => "Doğru adres",
        DnsFinding.WrongAddress => "Yanlış adres veriyor",
        DnsFinding.NoAnswer => "Yanıt vermiyor",
        _ => "Belirlenemedi",
    };

    public static string Title(this DirectFinding f) => f switch
    {
        DirectFinding.Open => "Açık",
        DirectFinding.Dpi => "El sıkışmada kesiliyor (DPI)",
        DirectFinding.IpBlocked => "Adrese ulaşılamıyor",
        DirectFinding.Tampered => "Araya giriliyor (sertifika)",
        _ => "Belirlenemedi",
    };

    public static string Host(this ScanService s) => s == ScanService.Discord ? "discord.com" : "www.roblox.com";

    /// <summary>true iyi, false engelli, null belirsiz.</summary>
    public static bool? Good(DnsFinding f) => f switch { DnsFinding.Correct => true, DnsFinding.Unknown => null, _ => false };
    public static bool? Good(DirectFinding f) => f switch { DirectFinding.Open => true, DirectFinding.Unknown => null, _ => false };

    /// <summary>
    /// Discord ve Roblox ortak sunucu kullanmaz. Sistem DNS'i ikisi için aynı adresi veriyorsa bu bir engel
    /// sayfasıdır; DPI bağlantıyı da kestiğinde doğru adres başka türlü kanıtlanamaz.
    /// </summary>
    public static DnsFinding WithSharedAddress(DnsFinding finding, string[]? system, string[]? otherService) =>
        finding == DnsFinding.Unknown && system is not null && otherService is not null && system.Intersect(otherService).Any()
            ? DnsFinding.WrongAddress : finding;

    /// <summary>Sistem DNS yanıtını şifreli DNS yanıtıyla ve TLS denemeleriyle karşılaştırır.</summary>
    public static DnsFinding Dns(string[]? system, string[]? encrypted, ConnectOutcome? systemTls, ConnectOutcome? encryptedTls)
    {
        var known = encrypted is { Length: > 0 };
        if (system is not { Length: > 0 }) return known ? DnsFinding.NoAnswer : DnsFinding.Unknown;
        if (system.Any(AddressPolicy.IsNonPublicAddress)) return DnsFinding.WrongAddress;
        if (systemTls?.IsConnected == true) return DnsFinding.Correct;                  // sertifika doğrulandı: gerçek sunucu
        if (systemTls?.Kind == ConnectKind.Certificate) return DnsFinding.WrongAddress;  // başka bir sunucuya yönlendiriyor
        if (!known) return DnsFinding.Unknown;
        if (system.Intersect(encrypted!).Any()) return DnsFinding.Correct;
        // CDN'ler farklı uçlar verebilir; aynı /16 bloğu aynı işletmeci kabul edilir.
        if (system.Any(s => encrypted!.Any(e => SamePrefix16(s, e)))) return DnsFinding.Correct;
        return encryptedTls?.IsConnected == true ? DnsFinding.WrongAddress : DnsFinding.Unknown;
    }

    public static DirectFinding Direct(ConnectOutcome? tcp, ConnectOutcome? tls) => (tcp?.Kind, tls?.Kind) switch
    {
        (ConnectKind.Refused or ConnectKind.Unreachable or ConnectKind.Timeout, _) => DirectFinding.IpBlocked,
        (ConnectKind.Connected, ConnectKind.Connected) => DirectFinding.Open,
        (ConnectKind.Connected, ConnectKind.Reset or ConnectKind.Timeout) => DirectFinding.Dpi,
        (ConnectKind.Connected, ConnectKind.Certificate) => DirectFinding.Tampered,
        _ => DirectFinding.Unknown,
    };

    public static string Summary(ScanService service, DnsFinding dns, DirectFinding direct, Strategy? recommended, bool tried)
    {
        if (dns == DnsFinding.Correct && direct == DirectFinding.Open)
            return $"Engel yok: {service}'a Vexa Geçit olmadan da ulaşılıyor.";
        List<string> reasons = [];
        if (dns == DnsFinding.WrongAddress) reasons.Add("DNS yanlış adres veriyor");
        if (dns == DnsFinding.NoAnswer) reasons.Add("DNS yanıt vermiyor");
        if (direct == DirectFinding.Dpi) reasons.Add("DPI bağlantıyı kesiyor");
        if (direct == DirectFinding.IpBlocked) reasons.Add("sunucu adresine erişim kapalı");
        if (direct == DirectFinding.Tampered) reasons.Add("bağlantıya araya giriliyor");
        var text = reasons.Count == 0 ? $"{service} için engel türü belirlenemedi." : $"{service} bu ağda engelli: {string.Join(" ve ", reasons)}.";
        if (recommended is { } r) text += $" Vexa Geçit ile çalışıyor: {r.Title()}.";
        else if (tried) text += " Vexa Geçit profillerinin hiçbiri tüm kontrolleri geçmedi.";
        return text;
    }

    public static bool SamePrefix16(string a, string b) =>
        IPAddress.TryParse(a, out var x) && IPAddress.TryParse(b, out var y)
        && x.AddressFamily == AddressFamily.InterNetwork && y.AddressFamily == AddressFamily.InterNetwork
        && x.GetAddressBytes().AsSpan(0, 2).SequenceEqual(y.GetAddressBytes().AsSpan(0, 2));
}

/// <summary>
/// "Ağımı Tara": sistem ayarlarına ve açık bağlantıya dokunmayan ölçümler. Profiller boş bir portta
/// geçici, ayrı bir motorla denenir ve motor tarama bitince kapatılır.
/// </summary>
public sealed class NetworkScanner(string executable, DohProvider provider, TimeSpan? timeout = null)
{
    private readonly TimeSpan _timeout = timeout ?? TimeSpan.FromSeconds(5);

    public async Task<NetworkScanReport> RunAsync(IReadOnlyList<ScanService> services, Action<string, double>? progress, CancellationToken ct)
    {
        var network = NetworkIdentity.Current();
        progress?.Invoke("Ağ sağlığı ölçülüyor", 0.05);
        var healthTask = HealthAsync(network, ct);
        progress?.Invoke("DNS ve doğrudan bağlantı deneniyor", 0.15);
        var scans = await Task.WhenAll(services.Select(s => ProbeAsync(s, ct)));
        var health = await healthTask;

        string? engineError = null;
        try
        {
            var results = await TryProfilesAsync(services, progress, ct);
            scans = [.. scans.Select(s => s with { Profiles = results[s.Service] })];
        }
        catch (Exception e) when (!ct.IsCancellationRequested && EngineController.IsControlFailure(e)) { engineError = e.Message; }
        progress?.Invoke("Tamamlandı", 1);
        return new NetworkScanReport(DateTime.Now, network.Key, health, scans, engineError);
    }

    private async Task<HealthScan> HealthAsync(NetworkIdentity network, CancellationToken ct)
    {
        var internet = HttpsAsync(Verifier.DirectUrl, ct);
        var latency = LatencyAsync(ct);
        // Rastgele bir alt ad sorulur; önbellekten yanıt gelmez.
        var dnsStarted = Stopwatch.GetTimestamp();
        var dns = SystemResolveAsync($"gecit-{Guid.NewGuid():N}"[..14] + ".example.com", ct)
            .ContinueWith(t => t.Result.Answered ? Ms(dnsStarted) : (int?)null, ct, TaskContinuationOptions.ExecuteSynchronously, TaskScheduler.Default);
        var doh = EncryptedAsync("discord.com", ct);
        return new HealthScan(network.HasGlobalIPv6, await internet, await latency, await dns, provider, (await doh).Outcome);
    }

    private async Task<ConnectOutcome> HttpsAsync(Uri url, CancellationToken ct)
    {
        using var client = Verifier.CreateClient(null, _timeout);
        var started = Stopwatch.GetTimestamp();
        try
        {
            using var r = await client.GetAsync(url, ct);
            return r.StatusCode == HttpStatusCode.OK ? new(ConnectKind.Connected, Ms(started)) : new(ConnectKind.Other, Detail: "beklenmeyen yanıt");
        }
        catch (Exception e) when (!ct.IsCancellationRequested) { return Classify(e); }
    }

    private async Task<int?> LatencyAsync(CancellationToken ct)
    {
        List<int?> samples = [];
        for (var i = 0; i < 3; i++) samples.Add((await ConnectAsync("1.1.1.1", 443, null, _timeout, ct)).Milliseconds);
        return Checks.Median(samples);
    }

    private async Task<ServiceScan> ProbeAsync(ScanService service, CancellationToken ct)
    {
        var host = service.Host();
        var systemTask = SystemResolveAsync(host, ct);
        var otherTask = SystemResolveAsync((service == ScanService.Discord ? ScanService.Roblox : ScanService.Discord).Host(), ct);
        var encryptedTask = EncryptedAsync(host, ct);
        var system = (await systemTask).Addresses;
        var encrypted = (await encryptedTask).Addresses;

        var real = encrypted?.FirstOrDefault();
        async Task<ConnectOutcome?> Try(string? ip, string? tls) => ip is null ? null : await ConnectAsync(ip, 443, tls, _timeout, ct);
        // Sistemin verdiği adres şifreli DNS'inkiyle aynıysa ayrıca denemeye gerek yok.
        var different = system?.FirstOrDefault(s => encrypted?.Contains(s) != true);
        var results = await Task.WhenAll(Try(real, null), Try(real, host), Try(different, host));
        var (tcp, tls) = (results[0], results[1]);
        var systemTls = results[2] ?? (system is { Length: > 0 } && encrypted is not null ? tls : null);

        var dns = ScanAnalysis.WithSharedAddress(ScanAnalysis.Dns(system, encrypted, systemTls, tls), system, (await otherTask).Addresses);
        var direct = ScanAnalysis.Direct(tcp, tls);
        var detail = real is null ? "şifreli DNS'ten adres alınamadı" : $"TCP: {tcp?.Title ?? "-"} · TLS: {tls?.Title ?? "-"}";
        if (real is null && dns == DnsFinding.Correct && systemTls is not null)
        {
            // Şifreli DNS yoksa, doğru olduğu kanıtlanan sistem adresinin sonucu kullanılır.
            direct = systemTls.IsConnected ? DirectFinding.Open : DirectFinding.Unknown;
            detail = $"TLS: {systemTls.Title}";
        }
        return new ServiceScan(service, system ?? [], encrypted ?? [], dns, direct, detail);
    }

    private async Task<Dictionary<ScanService, List<StrategyResult>>> TryProfilesAsync(
        IReadOnlyList<ScanService> services, Action<string, double>? progress, CancellationToken ct)
    {
        bool discord = services.Contains(ScanService.Discord), roblox = services.Contains(ScanService.Roblox);
        var results = services.ToDictionary(s => s, _ => new List<StrategyResult>());
        using var engine = new EngineController(executable);
        var order = StrategyInfo.AutoOrder;
        await engine.StartAsync(new EngineOptions(order[0], provider, Discord: discord, Roblox: roblox), ct);
        for (var i = 0; i < order.Length; i++)
        {
            ct.ThrowIfCancellationRequested();
            progress?.Invoke($"Profil deneniyor: {order[i].Title()}", 0.3 + 0.65 * i / order.Length);
            if (i > 0)
            {
                await engine.SetStrategyAsync(order[i]);
                if (roblox) await engine.SetRobloxStrategyAsync(order[i]);
                await engine.FlushDnsAsync();
            }
            var verifier = Verifier.ThroughEngine(engine.Port, _timeout + TimeSpan.FromSeconds(1));
            var d = discord ? verifier.DiscordAsync(ct) : null;
            var r = roblox ? verifier.RobloxAsync(ct) : null;
            if (d is not null) results[ScanService.Discord].Add(Result(order[i], await d));
            if (r is not null) results[ScanService.Roblox].Add(Result(order[i], await r));
        }
        return results;

        static StrategyResult Result(Strategy s, CheckResult[] c) =>
            new(s, c.Count(x => x.Ok), c.Length, Checks.Median(c.Where(x => x.Ok).Select(x => x.Milliseconds)));
    }

    // ---- Yardımcılar ----

    private static int Ms(long started) => (int)Stopwatch.GetElapsedTime(started).TotalMilliseconds;

    private async Task<(string[]? Addresses, ConnectOutcome Outcome)> EncryptedAsync(string host, CancellationToken ct)
    {
        using var client = DohQuery.CreateClient(_timeout);
        var last = new ConnectOutcome(ConnectKind.Unreachable);
        foreach (var endpoint in provider.Endpoints())
        {
            var started = Stopwatch.GetTimestamp();
            try
            {
                var answers = await DohQuery.SendAsync(client, endpoint, host, DnsRecordType.A, ct);
                return (answers.Count == 0 ? null : [.. answers.Select(a => a.Address)], new(ConnectKind.Connected, Ms(started)));
            }
            catch (DnsParseException e) when (e.ResponseCode is not null) { return (null, new(ConnectKind.Connected, Ms(started))); }
            catch (Exception e) when (e is DnsParseException or DnsFailureException) { last = new(ConnectKind.Other, Detail: e.Message); }
            catch (Exception e) when (!ct.IsCancellationRequested) { last = Classify(e); }
        }
        return (null, last);
    }

    /// <summary>Sistem DNS'i, yalnızca IPv4. "Böyle bir ad yok" da bir yanıttır; süre aşımı değildir.</summary>
    private async Task<(string[]? Addresses, bool Answered)> SystemResolveAsync(string host, CancellationToken ct)
    {
        try
        {
            var addresses = await Dns.GetHostAddressesAsync(host, AddressFamily.InterNetwork, ct).WaitAsync(_timeout, ct);
            return (addresses.Length == 0 ? null : [.. addresses.Select(a => a.ToString()).Distinct()], true);
        }
        catch (SocketException e) { return (null, e.SocketErrorCode is SocketError.HostNotFound or SocketError.NoData); }
        catch (TimeoutException) { return (null, false); }
    }

    /// <summary>
    /// Belirli bir IP'ye TCP ya da (tlsName verilirse) olağan TLS bağlantısı. Sertifika verilen adla
    /// doğrulanır; sistem proxy'si kullanılmaz.
    /// </summary>
    public static async Task<ConnectOutcome> ConnectAsync(string ip, int port, string? tlsName, TimeSpan timeout, CancellationToken ct = default)
    {
        using var limit = CancellationTokenSource.CreateLinkedTokenSource(ct);
        limit.CancelAfter(timeout);
        var started = Stopwatch.GetTimestamp();
        try
        {
            var address = IPAddress.Parse(ip);
            using var socket = new Socket(address.AddressFamily, SocketType.Stream, ProtocolType.Tcp) { NoDelay = true };
            await socket.ConnectAsync(new IPEndPoint(address, port), limit.Token);
            if (tlsName is not null)
            {
                await using var tls = new SslStream(new NetworkStream(socket));
                await tls.AuthenticateAsClientAsync(new SslClientAuthenticationOptions { TargetHost = tlsName }, limit.Token);
            }
            return new ConnectOutcome(ConnectKind.Connected, Ms(started));
        }
        catch (Exception e) when (!ct.IsCancellationRequested) { return Classify(e); }
    }

    private static ConnectOutcome Classify(Exception error)
    {
        for (var e = error; e is not null; e = e.InnerException)
        {
            switch (e)
            {
                case OperationCanceledException: return new(ConnectKind.Timeout);
                case AuthenticationException a when a.InnerException is null && a.Message.Contains("certificate", StringComparison.OrdinalIgnoreCase):
                    return new(ConnectKind.Certificate);
                case SocketException s:
                    return new(s.SocketErrorCode switch
                    {
                        SocketError.ConnectionRefused => ConnectKind.Refused,
                        SocketError.ConnectionReset or SocketError.ConnectionAborted or SocketError.Shutdown => ConnectKind.Reset,
                        SocketError.TimedOut => ConnectKind.Timeout,
                        _ => ConnectKind.Unreachable,
                    });
            }
        }
        // El sıkışma ortasında kapanan bağlantı, ayrıntısı olmayan bir G/Ç hatası olarak gelir.
        return error is IOException or AuthenticationException ? new(ConnectKind.Reset) : new(ConnectKind.Other, Detail: error.Message);
    }
}
