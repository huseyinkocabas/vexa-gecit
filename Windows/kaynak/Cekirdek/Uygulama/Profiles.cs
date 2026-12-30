namespace Gecit.App;

public sealed record ProfileTrial(Strategy Strategy, VerificationReport Report)
{
    public int PassedCount => Checks.Discord.Count(id => Report.Result(id)?.Ok == true);
    public bool FullyPassed => PassedCount == Checks.Discord.Length;
}

/// <summary>Bir profilin kaç kontrolden geçtiği (Ağımı Tara).</summary>
public sealed record StrategyResult(Strategy Strategy, int Passed, int Total, int? Latency = null)
{
    public bool FullyPassed => Total > 0 && Passed == Total;
}

public static class ProfileSelector
{
    /// <summary>
    /// Bütün kontrolleri geçen en az müdahaleli profil; eşitlikte düşük gecikme. Daha müdahaleli bir profil
    /// ancak <paramref name="slackMs"/>'den fazla hızlıysa seçilir. Hiçbiri tam çalışmıyorsa null.
    /// </summary>
    public static Strategy? Choose(IEnumerable<StrategyResult> results, int slackMs = 40)
    {
        static int Latency(StrategyResult r) => r.Latency ?? int.MaxValue / 2;
        var full = results.Where(r => r.FullyPassed).OrderBy(r => r.Strategy.OverheadRank()).ThenBy(Latency).ToList();
        if (full.Count == 0) return null;
        var best = full[0];
        foreach (var c in full.Skip(1))
            if (c.Strategy.OverheadRank() > best.Strategy.OverheadRank() && Latency(c) + slackMs < Latency(best)) best = c;
        return best.Strategy;
    }

    public static Strategy? Choose(IEnumerable<ProfileTrial> trials) =>
        Choose(trials.Select(t => new StrategyResult(t.Strategy, t.PassedCount, Checks.Discord.Length, t.Report.DiscordLatency)));
}
