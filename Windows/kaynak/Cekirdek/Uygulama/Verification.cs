namespace Gecit.App;

public enum CheckId
{
    Web, Api, Gateway, Cdn, SystemPath, DirectWeb,
    RobloxWeb, RobloxBootstrap, RobloxAuth, RobloxGames, RobloxCdn,
}

public static class Checks
{
    /// <summary>Discord'a ulaşılıp ulaşılmadığını belirleyen kontroller.</summary>
    public static readonly CheckId[] Discord = [CheckId.Web, CheckId.Api, CheckId.Gateway, CheckId.Cdn];
    public static readonly CheckId[] Roblox =
        [CheckId.RobloxWeb, CheckId.RobloxBootstrap, CheckId.RobloxAuth, CheckId.RobloxGames, CheckId.RobloxCdn];

    public static string Title(this CheckId id) => id switch
    {
        CheckId.Web => "Discord web (discord.com)",
        CheckId.Api => "Discord API",
        CheckId.Gateway => "Gerçek zamanlı bağlantı (Gateway)",
        CheckId.Cdn => "Görsel ve dosya sunucusu (CDN)",
        CheckId.SystemPath => "Sistem proxy yolu (tarayıcı/masaüstü)",
        CheckId.DirectWeb => "Discord dışı web (doğrudan)",
        CheckId.RobloxWeb => "Roblox web",
        CheckId.RobloxBootstrap => "Roblox Player başlangıç ayarları (HTTPS)",
        CheckId.RobloxAuth => "Roblox giriş servisi (HTTPS)",
        CheckId.RobloxGames => "Roblox oyun API (HTTPS)",
        _ => "Roblox indirme sunucusu (HTTPS)",
    };

    public static string ShortTitle(this CheckId id) => id switch
    {
        CheckId.Web or CheckId.RobloxWeb => "Web",
        CheckId.Api => "API",
        CheckId.Gateway => "Gateway",
        CheckId.Cdn => "CDN",
        CheckId.RobloxBootstrap => "Başlangıç ayarları",
        CheckId.RobloxAuth => "Giriş servisi",
        CheckId.RobloxGames => "Oyun API",
        CheckId.RobloxCdn => "İndirme sunucusu",
        _ => id.Title(),
    };

    public static int? Median(IEnumerable<int?> values)
    {
        var sorted = values.OfType<int>().Order().ToArray();
        return sorted.Length == 0 ? null : sorted[sorted.Length / 2];
    }
}

public sealed record CheckResult(CheckId Id, bool Ok, string Detail, int? Milliseconds = null);

public enum OutcomeKind { Verified, Partial, Failed }

public sealed record Outcome(OutcomeKind Kind, string? Reason = null)
{
    public static readonly Outcome Verified = new(OutcomeKind.Verified);
    public static readonly Outcome Partial = new(OutcomeKind.Partial);
    public static Outcome Failed(string why) => new(OutcomeKind.Failed, why);
}

public enum ServiceHealth { Reachable, Partial, Unreachable }

public sealed record VerificationReport(IReadOnlyList<CheckResult> Results, bool DiscordRequested = true, bool RobloxRequested = false)
{
    public DateTime Date { get; init; } = DateTime.Now;

    public CheckResult? Result(CheckId id) => Results.FirstOrDefault(r => r.Id == id);
    private bool Ok(CheckId id) => Result(id)?.Ok == true;

    public Outcome Outcome
    {
        get
        {
            if (!RobloxRequested) return DiscordOutcome;
            var any = (DiscordRequested ? Checks.Discord : []).Concat(Checks.Roblox).Any(Ok);
            // HTTP denemeleri girişi, oyuna katılmayı ya da UDP oyun oturumunu kanıtlamaz.
            return any ? Outcome.Partial
                : Outcome.Failed(DiscordRequested ? "Discord ve Roblox erişimi doğrulanamadı." : "Roblox sunucularına ulaşılamadı.");
        }
    }

    public Outcome DiscordOutcome
    {
        get
        {
            var passed = Checks.Discord.Count(Ok);
            if (passed == 0) return Outcome.Failed("Discord sunucularına ulaşılamadı.");
            if (passed < Checks.Discord.Length) return Outcome.Partial;
            // Sistem yolu çalışmıyorsa tarayıcı ve masaüstü uygulaması gerçekte yönlendirilmiyordur.
            return Result(CheckId.SystemPath) is { Ok: false } ? Outcome.Partial : Outcome.Verified;
        }
    }

    public ServiceHealth DiscordHealth => DiscordOutcome.Kind switch
    {
        OutcomeKind.Verified => ServiceHealth.Reachable,
        OutcomeKind.Partial => ServiceHealth.Partial,
        _ => ServiceHealth.Unreachable,
    };

    public ServiceHealth RobloxHealth
    {
        get
        {
            var passed = Checks.Roblox.Count(Ok);
            return passed == Checks.Roblox.Length ? ServiceHealth.Reachable : passed > 0 ? ServiceHealth.Partial : ServiceHealth.Unreachable;
        }
    }

    public bool RobloxPassed => RobloxHealth == ServiceHealth.Reachable;
    public int? DiscordLatency => Latency(Checks.Discord);
    public int? RobloxLatency => Latency(Checks.Roblox);
    private int? Latency(CheckId[] ids) => Checks.Median(Results.Where(r => r.Ok && ids.Contains(r.Id)).Select(r => r.Milliseconds));

    public string LogLine => string.Join(' ', Results.Select(r =>
        $"{r.Id}={(r.Ok ? "ok" : $"BAŞARISIZ({r.Detail})")}{(r.Milliseconds is { } ms ? $"/{ms}ms" : "")}"));
}
