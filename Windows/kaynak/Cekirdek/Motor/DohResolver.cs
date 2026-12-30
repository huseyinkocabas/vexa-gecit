using System.Collections.Concurrent;
using System.Net;
using System.Net.Http.Headers;
using System.Net.Security;
using System.Security.Cryptography.X509Certificates;

namespace Gecit.Engine;

public sealed class DnsFailureException(string message, Exception? inner = null) : Exception(message, inner);

/// <summary>Tek bir DoH sorgusu; motor ve "Ağımı Tara" ortak kullanır. Sistem proxy'si ve DNS'i kullanılmaz.</summary>
public static class DohQuery
{
    public static HttpClient CreateClient(TimeSpan timeout) => new(new SocketsHttpHandler
    {
        UseProxy = false,
        UseCookies = false,
        AllowAutoRedirect = false,
        ConnectTimeout = timeout,
        PooledConnectionLifetime = TimeSpan.FromMinutes(5),
        SslOptions = new SslClientAuthenticationOptions { RemoteCertificateValidationCallback = ValidateIpCertificate },
    })
    { Timeout = timeout };

    /// <summary>
    /// Sağlayıcıya IP ile gidilir. Zincir her zaman sistemce doğrulanır; yalnızca "ad uyuşmuyor" sonucu,
    /// sertifikanın IP kaydına bakılarak ikinci kez denetlenir. Başka hiçbir hata kabul edilmez.
    /// </summary>
    private static bool ValidateIpCertificate(object sender, X509Certificate? certificate, X509Chain? chain, SslPolicyErrors errors)
    {
        if (errors == SslPolicyErrors.None) return true;
        return errors == SslPolicyErrors.RemoteCertificateNameMismatch
            && sender is SslStream { TargetHostName: { Length: > 0 } host }
            && IPAddress.TryParse(host, out _)
            && certificate is X509Certificate2 c && c.MatchesHostname(host);
    }

    public static async Task<List<DnsAnswer>> SendAsync(HttpClient client, Uri endpoint, string host, DnsRecordType type, CancellationToken ct)
    {
        using var request = new HttpRequestMessage(HttpMethod.Post, endpoint)
        {
            Version = HttpVersion.Version20,
            VersionPolicy = HttpVersionPolicy.RequestVersionOrLower,
            Content = new ByteArrayContent(DnsMessage.Query(host, type)),
        };
        request.Content.Headers.ContentType = new MediaTypeHeaderValue("application/dns-message");
        request.Headers.Accept.Add(new MediaTypeWithQualityHeaderValue("application/dns-message"));
        using var response = await client.SendAsync(request, ct).ConfigureAwait(false);
        if (response.StatusCode != HttpStatusCode.OK) throw new DnsFailureException($"DoH HTTP {(int)response.StatusCode}");
        return DnsMessage.Parse(await response.Content.ReadAsByteArrayAsync(ct).ConfigureAwait(false), type);
    }
}

/// <summary>Adları DNS-over-HTTPS ile çözer; internet sağlayıcısının DNS yanıtları kullanılmaz.</summary>
public sealed class DohResolver(DohProvider provider, bool includeIPv6, EngineStats stats) : IDisposable
{
    private sealed record Entry(string[] Addresses, long ExpiresAt);

    private static readonly TimeSpan Timeout = TimeSpan.FromSeconds(4);
    private readonly ConcurrentDictionary<string, Entry> _cache = new(StringComparer.Ordinal);
    private readonly ConcurrentDictionary<string, Lazy<Task<string[]>>> _inflight = new(StringComparer.Ordinal);
    private HttpClient _client = DohQuery.CreateClient(Timeout);

    /// <summary>Ağ değişince çağrılır: önbellek ve eski ağda kalmış bağlantılar bırakılır.</summary>
    public void Flush()
    {
        _cache.Clear();
        ResetClient(_client);
    }

    public Task<string[]> ResolveAsync(string host)
    {
        var key = host.ToLowerInvariant();
        if (_cache.TryGetValue(key, out var hit) && hit.ExpiresAt > Environment.TickCount64) return Task.FromResult(hit.Addresses);
        // Aynı ad için eşzamanlı istekler tek sorguyu paylaşır.
        var lazy = _inflight.GetOrAdd(key, k => new Lazy<Task<string[]>>(() => LookupAsync(k)));
        return AwaitAsync(key, lazy);
    }

    private async Task<string[]> AwaitAsync(string key, Lazy<Task<string[]>> lazy)
    {
        try { return await lazy.Value.ConfigureAwait(false); }
        finally { _inflight.TryRemove(KeyValuePair.Create(key, lazy)); }
    }

    private async Task<string[]> LookupAsync(string host)
    {
        try
        {
            var answers = await QueryAsync(host, DnsRecordType.A).ConfigureAwait(false);
            if (includeIPv6)
            {
                try { answers.AddRange(await QueryAsync(host, DnsRecordType.Aaaa).ConfigureAwait(false)); }
                catch (DnsFailureException) { /* IPv4 yeterli */ }
            }
            if (answers.Count == 0) throw new DnsFailureException($"DNS: {host}: yanıt yok");
            var ttl = Math.Clamp(answers.Min(a => a.Ttl), 30u, 1800u);
            var now = Environment.TickCount64;
            // Süresi dolanlar silinir; köprüde her genel ad buradan geçer, önbellek sınırsız büyümesin.
            if (_cache.Count >= 512)
                foreach (var (name, entry) in _cache)
                    if (entry.ExpiresAt <= now) _cache.TryRemove(name, out _);
            if (_cache.Count >= 2048) _cache.Clear();
            var addresses = answers.Select(a => a.Address).ToArray();
            _cache[host] = new Entry(addresses, now + ttl * 1000L);
            stats.DnsResolved();
            return addresses;
        }
        catch (DnsFailureException)
        {
            stats.DnsFailed();
            throw;
        }
    }

    private async Task<List<DnsAnswer>> QueryAsync(string host, DnsRecordType type)
    {
        Exception last = new DnsFailureException("DoH erişilemedi");
        foreach (var endpoint in provider.Endpoints())
        {
            var client = _client;
            try { return await DohQuery.SendAsync(client, endpoint, host, type, CancellationToken.None).ConfigureAwait(false); }
            catch (DnsParseException e) { last = e; }
            catch (DnsFailureException e) { last = e; }
            catch (Exception e) when (e is HttpRequestException or OperationCanceledException or IOException or ObjectDisposedException)
            {
                last = e;
                // Ölü bir HTTP/2 bağlantısı havuzda kalıp sonraki sorguları da düşürmesin.
                ResetClient(client);
            }
        }
        var reason = last is OperationCanceledException ? "zaman aşımı" : last.Message;
        throw new DnsFailureException($"DNS: {host}: {reason}", last);
    }

    private void ResetClient(HttpClient seen)
    {
        var fresh = DohQuery.CreateClient(Timeout);
        if (Interlocked.CompareExchange(ref _client, fresh, seen) != seen) { fresh.Dispose(); return; }
        // Eski istemciyi kullanan sorgular bitsin diye gecikmeli kapatılır.
        _ = Task.Delay(Timeout * 2).ContinueWith(_ => seen.Dispose(), TaskScheduler.Default);
    }

    public void Dispose() => _client.Dispose();
}
