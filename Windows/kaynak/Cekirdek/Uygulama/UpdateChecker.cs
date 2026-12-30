using System.Net;
using System.Text.Json;

namespace Gecit.App;

public sealed record ReleaseInfo(string Version, Uri Page);

public sealed class UpdateException(string message) : Exception(message);

/// <summary>
/// GitHub'ın herkese açık sürüm adresine tek bir GET isteği atar; hesap ya da cihaz bilgisi gönderilmez.
/// İndirme ve kurulum yapmaz, yalnızca sürüm sayfasını açar.
/// </summary>
public static class UpdateChecker
{
    public static async Task<ReleaseInfo> LatestAsync(string repository = GecitInfo.ReleasesRepository)
    {
        using var client = Verifier.CreateClient(HttpClient.DefaultProxy, TimeSpan.FromSeconds(10));
        client.DefaultRequestHeaders.Accept.ParseAdd("application/vnd.github+json");
        using var response = await client.GetAsync(new Uri($"https://api.github.com/repos/{repository}/releases/latest"));
        if (response.StatusCode == HttpStatusCode.NotFound) throw new UpdateException("GitHub'da yayınlanmış bir sürüm yok.");
        if (response.StatusCode != HttpStatusCode.OK) throw new UpdateException($"GitHub yanıtı beklenmedik (HTTP {(int)response.StatusCode}).");
        return Parse(await response.Content.ReadAsByteArrayAsync(), repository) ?? throw new UpdateException("Yayında Windows sürümü bulunamadı.");
    }

    /// <summary>
    /// Taslak ve ön sürümler ile içinde Windows dosyası olmayan (yalnızca Mac için) sürümler yok sayılır.
    /// Sayfa adresi yalnızca bu deponun github.com'daki sürüm sayfasıysa kabul edilir.
    /// </summary>
    public static ReleaseInfo? Parse(byte[] data, string repository)
    {
        try
        {
            using var document = JsonDocument.Parse(data);
            var o = document.RootElement;
            static bool Flag(JsonElement e, string name) => e.TryGetProperty(name, out var v) && v.ValueKind == JsonValueKind.True;
            if (Flag(o, "draft") || Flag(o, "prerelease")) return null;
            var version = o.GetProperty("tag_name").GetString()?.Trim().TrimStart('v', 'V');
            if (ParseVersion(version) is null) return null;
            if (!Uri.TryCreate(o.GetProperty("html_url").GetString(), UriKind.Absolute, out var page) || page.Scheme != "https"
                || !page.Host.Equals("github.com", StringComparison.OrdinalIgnoreCase)
                || !page.AbsolutePath.StartsWith($"/{repository}/releases/", StringComparison.OrdinalIgnoreCase)) return null;
            var hasWindows = o.TryGetProperty("assets", out var assets) && assets.ValueKind == JsonValueKind.Array
                && assets.EnumerateArray().Any(a => a.TryGetProperty("name", out var n)
                    && n.GetString()?.Contains("windows", StringComparison.OrdinalIgnoreCase) == true);
            return hasWindows ? new ReleaseInfo(version!, page) : null;
        }
        catch (Exception e) when (e is JsonException or KeyNotFoundException or InvalidOperationException) { return null; }
    }

    /// <summary>En fazla dört parçalı sayısal sürüm; "1.2" ile "1.2.0" eşittir.</summary>
    private static int[]? ParseVersion(string? text)
    {
        var pieces = text?.Split('.');
        if (pieces is not { Length: >= 1 and <= 4 } || pieces.Any(p => p.Length is 0 or > 6 || !p.All(char.IsAsciiDigit))) return null;
        return [.. pieces.Select(p => int.Parse(p, System.Globalization.CultureInfo.InvariantCulture)), .. new int[4 - pieces.Length]];
    }

    public static bool IsNewer(string remote, string local) =>
        ParseVersion(remote) is { } r && ParseVersion(local) is { } l && r.AsSpan().SequenceCompareTo(l) > 0;

    /// <summary>En fazla günde bir; saat geri alınmışsa da denetlenir.</summary>
    public static bool IsDue(DateTime? last, DateTime now) => last is not { } l || now - l >= TimeSpan.FromDays(1) || l > now;
}
