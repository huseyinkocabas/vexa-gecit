using System.Diagnostics;
using System.Net;
using System.Net.Http.Headers;
using System.Net.Sockets;
using System.Net.WebSockets;
using System.Security.Authentication;
using System.Text;
using System.Text.Json;

namespace Gecit.App;

/// <summary>
/// Hesap gerektirmeyen gerçek erişim kontrolleri. Giriş yapmaz, ileti göndermez, yerel Discord
/// verisini okumaz. TLS sertifikaları her zaman sistemce doğrulanır.
/// </summary>
public sealed class Verifier(IWebProxy? proxy, TimeSpan? timeout = null)
{
    public static readonly Uri WebUrl = new("https://discord.com/app");
    public static readonly Uri ApiUrl = new("https://discord.com/api/v10/gateway");
    public static readonly Uri GatewayUrl = new("wss://gateway.discord.gg/?v=10&encoding=json");
    public static readonly Uri CdnUrl = new("https://cdn.discordapp.com/embed/avatars/0.png");
    /// <summary>Apple'ın bağlantı denetimi sayfası: küçük, değişmez, Discord dışı.</summary>
    public static readonly Uri DirectUrl = new("https://www.apple.com/library/test/success.html");
    public static readonly Uri RobloxWebUrl = new("https://www.roblox.com/");
    public static readonly Uri RobloxAuthUrl = new("https://auth.roblox.com/v2/metadata");
    public static readonly Uri RobloxGamesUrl = new("https://games.roblox.com/v1/games?universeIds=1");
    public static readonly Uri RobloxCdnUrl = new("https://setup.rbxcdn.com/RobloxPlayerInstaller.exe");
    public static readonly Uri RobloxBootstrapUrl = new("https://clientsettingscdn.roblox.com/v2/client-version/WindowsPlayer");

    private readonly TimeSpan _timeout = timeout ?? TimeSpan.FromSeconds(8);

    /// <summary>Doğrudan motor üzerinden: sistem ayarına dokunmadan önce motorun kendisi sınanır.</summary>
    public static Verifier ThroughEngine(int port, TimeSpan? timeout = null) =>
        new(new WebProxy(GecitInfo.LoopbackHost, port), timeout);

    public static HttpClient CreateClient(IWebProxy? proxy, TimeSpan timeout)
    {
        var client = new HttpClient(new SocketsHttpHandler
        {
            Proxy = proxy, UseProxy = proxy is not null, UseCookies = false,
            // Sıkıştırma istenmez: .NET açtığı yanıtın boyut başlığını siler, indirme kontrolü de o boyuta bakar.
            ConnectTimeout = timeout,
        })
        { Timeout = timeout };
        client.DefaultRequestHeaders.UserAgent.Add(new ProductInfoHeaderValue("Gecit", GecitInfo.AppVersion));
        return client;
    }

    public static string Describe(Exception error)
    {
        for (var e = error; e is not null; e = e.InnerException)
        {
            switch (e)
            {
                case OperationCanceledException: return "zaman aşımı";
                case AuthenticationException a:
                    return a.Message.Contains("certificate", StringComparison.OrdinalIgnoreCase)
                        ? "geçersiz sertifika (yönlendirilmiş olabilir)" : "TLS el sıkışması başarısız";
                case SocketException s:
                    return s.SocketErrorCode switch
                    {
                        SocketError.TimedOut => "zaman aşımı",
                        SocketError.ConnectionReset or SocketError.ConnectionAborted => "bağlantı koptu",
                        SocketError.HostNotFound or SocketError.NoData or SocketError.TryAgain => "ad çözümlenemedi",
                        SocketError.NetworkUnreachable or SocketError.NetworkDown => "internet bağlantısı yok",
                        _ => "sunucuya bağlanılamadı",
                    };
                case HttpRequestException { HttpRequestError: HttpRequestError.ProxyTunnelError }: return "motor bağlantıyı kuramadı";
                case HttpIOException or IOException when e.InnerException is null: return "bağlantı koptu";
            }
        }
        return error.Message;
    }

    private static int Ms(long started) => (int)Stopwatch.GetElapsedTime(started).TotalMilliseconds;

    private static async Task<CheckResult> HttpAsync(CheckId id, Uri url, HttpClient client, CancellationToken ct,
        Func<HttpResponseMessage, byte[], string?>? accept = null)
    {
        var started = Stopwatch.GetTimestamp();
        try
        {
            using var request = new HttpRequestMessage(HttpMethod.Get, url)
            {
                Version = HttpVersion.Version20, VersionPolicy = HttpVersionPolicy.RequestVersionOrLower,
            };
            using var response = await client.SendAsync(request, ct);
            var body = await response.Content.ReadAsByteArrayAsync(ct);
            var problem = response.StatusCode != HttpStatusCode.OK ? $"HTTP {(int)response.StatusCode}" : accept?.Invoke(response, body);
            return new CheckResult(id, problem is null, problem ?? "HTTP 200", Ms(started));
        }
        catch (Exception e) when (!ct.IsCancellationRequested && e is HttpRequestException or OperationCanceledException or IOException)
        {
            ct.ThrowIfCancellationRequested();
            return new CheckResult(id, false, Describe(e), Ms(started));
        }
    }

    private async Task<CheckResult> GatewayAsync(CancellationToken ct)
    {
        var started = Stopwatch.GetTimestamp();
        using var limit = CancellationTokenSource.CreateLinkedTokenSource(ct);
        limit.CancelAfter(_timeout);
        using var socket = new ClientWebSocket();
        socket.Options.Proxy = proxy;
        try
        {
            await socket.ConnectAsync(GatewayUrl, limit.Token);
            var buffer = new byte[8192];
            var length = 0;
            ValueWebSocketReceiveResult part;
            do
            {
                part = await socket.ReceiveAsync(buffer.AsMemory(length), limit.Token);
                length += part.Count;
            } while (!part.EndOfMessage && length < buffer.Length);
            var hello = Json(buffer.AsSpan(0, length).ToArray()) is { ValueKind: JsonValueKind.Object } o
                && o.TryGetProperty("op", out var op) && op.ValueKind == JsonValueKind.Number && op.GetInt32() == 10;
            return new CheckResult(CheckId.Gateway, hello, hello ? "HELLO alındı" : "beklenmeyen ilk mesaj", Ms(started));
        }
        catch (Exception e) when (e is WebSocketException or OperationCanceledException or HttpRequestException or IOException)
        {
            ct.ThrowIfCancellationRequested();
            return new CheckResult(CheckId.Gateway, false, Describe(e), Ms(started));
        }
    }

    private static JsonElement? Json(byte[] data)
    {
        try { return JsonSerializer.Deserialize<JsonElement>(data); }
        catch (JsonException) { return null; }
    }

    private static bool Has(byte[] body, string property, JsonValueKind kind) =>
        Json(body) is { ValueKind: JsonValueKind.Object } o && o.TryGetProperty(property, out var v) && v.ValueKind == kind;

    public async Task<CheckResult[]> DiscordAsync(CancellationToken ct = default)
    {
        using var client = CreateClient(proxy, _timeout);
        return await Task.WhenAll(
            HttpAsync(CheckId.Web, WebUrl, client, ct),
            HttpAsync(CheckId.Api, ApiUrl, client, ct, (_, b) =>
                Encoding.UTF8.GetString(b).Contains("gateway.discord.gg", StringComparison.Ordinal) ? null : "beklenmeyen API yanıtı"),
            GatewayAsync(ct),
            HttpAsync(CheckId.Cdn, CdnUrl, client, ct, (_, b) => b.AsSpan().StartsWith((ReadOnlySpan<byte>)[0x89, 0x50, 0x4E, 0x47]) ? null : "PNG değil"));
    }

    /// <summary>Yalnızca herkese açık HTTPS denemeleri: kimlik bilgisi ya da oyuna katılma isteği yok.</summary>
    public async Task<CheckResult[]> RobloxAsync(CancellationToken ct = default)
    {
        using var client = CreateClient(proxy, _timeout);
        return await Task.WhenAll(
            HttpAsync(CheckId.RobloxWeb, RobloxWebUrl, client, ct, (_, b) =>
                Encoding.UTF8.GetString(b).Contains("roblox", StringComparison.OrdinalIgnoreCase) ? null : "beklenmeyen web yanıtı"),
            HttpAsync(CheckId.RobloxBootstrap, RobloxBootstrapUrl, client, ct, (_, b) =>
                Has(b, "clientVersionUpload", JsonValueKind.String) ? null : "beklenmeyen Player başlangıç yanıtı"),
            HttpAsync(CheckId.RobloxAuth, RobloxAuthUrl, client, ct, (_, b) =>
                Json(b) is { ValueKind: JsonValueKind.Object } && !Has(b, "errors", JsonValueKind.Array) ? null : "beklenmeyen giriş servisi yanıtı"),
            HttpAsync(CheckId.RobloxGames, RobloxGamesUrl, client, ct, (_, b) => Has(b, "data", JsonValueKind.Array) ? null : "beklenmeyen oyun API yanıtı"),
            // HEAD, kurulum dosyasını indirmeden denetler.
            DownloadAsync(client, ct));
    }

    /// <summary>Kurucunun yalnızca ilk iki baytı indirilir; engel sayfası ya da boş yanıt indirme sayılmaz.</summary>
    private static async Task<CheckResult> DownloadAsync(HttpClient client, CancellationToken ct)
    {
        var started = Stopwatch.GetTimestamp();
        try
        {
            using var request = new HttpRequestMessage(HttpMethod.Get, RobloxCdnUrl)
            {
                Version = HttpVersion.Version20, VersionPolicy = HttpVersionPolicy.RequestVersionOrLower,
                Headers = { Range = new RangeHeaderValue(0, 1) },
            };
            using var response = await client.SendAsync(request, HttpCompletionOption.ResponseHeadersRead, ct);
            await using var body = await response.Content.ReadAsStreamAsync(ct);
            var first = new byte[2];
            var read = await body.ReadAtLeastAsync(first, 2, throwOnEndOfStream: false, ct);
            var problem = DownloadProblem(response.StatusCode, first.AsSpan(0, read));
            return new CheckResult(CheckId.RobloxCdn, problem is null, problem ?? "indirme başladı", Ms(started));
        }
        catch (Exception e) when (!ct.IsCancellationRequested && e is HttpRequestException or OperationCanceledException or IOException)
        {
            ct.ThrowIfCancellationRequested();
            return new CheckResult(CheckId.RobloxCdn, false, Describe(e), Ms(started));
        }
    }

    /// <summary>Windows programları "MZ" ile başlar.</summary>
    public static string? DownloadProblem(HttpStatusCode status, ReadOnlySpan<byte> first) =>
        status is not (HttpStatusCode.OK or HttpStatusCode.PartialContent) ? $"HTTP {(int)status}"
        : first.SequenceEqual("MZ"u8) ? null : "beklenmeyen indirme yanıtı";

    /// <summary>Sistem proxy'si açıldıktan sonraki tam rapor.</summary>
    public async Task<VerificationReport> FullReportAsync(bool discord, bool roblox, CancellationToken ct = default)
    {
        using var client = CreateClient(proxy, _timeout);
        var discordTask = discord ? DiscordAsync(ct) : Task.FromResult(Array.Empty<CheckResult>());
        var robloxTask = roblox ? RobloxAsync(ct) : Task.FromResult(Array.Empty<CheckResult>());
        var directTask = HttpAsync(CheckId.DirectWeb, DirectUrl, client, ct);
        await Task.WhenAll(discordTask, robloxTask, directTask);
        List<CheckResult> results = [.. discordTask.Result, .. robloxTask.Result];
        // Sistem yolu, yukarıdaki web kontrolünün PAC üzerinden yapılmış hâlidir.
        var web = results.FirstOrDefault(r => r.Id == (discord ? CheckId.Web : CheckId.RobloxWeb));
        results.Add(new CheckResult(CheckId.SystemPath, web?.Ok == true,
            web?.Ok == true ? "sistem ayarlarıyla HTTPS erişimi var" : $"sistem yolu {(discord ? "Discord" : "Roblox")}'a ulaşamadı", web?.Milliseconds));
        results.Add(directTask.Result);
        return new VerificationReport(results, discord, roblox);
    }
}
