using System.Diagnostics;
using System.Text;
using System.Text.Json;
using Gecit.App;
using Gecit.Platform;

namespace Gecit.Testler;

public static class Fixtures
{
    /// <summary>Yapısı geçerli, SNI uzantılı bir ClientHello kaydı.</summary>
    public static byte[] ClientHello(string host, int padding = 0)
    {
        static byte[] U16(int v) => [(byte)(v >> 8), (byte)v];
        var name = Encoding.ASCII.GetBytes(host);
        byte[] entry = [0, .. U16(name.Length), .. name];
        byte[] sni = [.. U16(0), .. U16(entry.Length + 2), .. U16(entry.Length), .. entry];
        byte[] alpn = [.. U16(0x10), .. U16(5), .. U16(3), 2, (byte)'h', (byte)'2'];
        byte[] pad = padding > 0 ? [.. U16(0x15), .. U16(padding), .. new byte[padding]] : [];
        byte[] extensions = [.. alpn, .. sni, .. pad];
        byte[] body = [3, 3, .. Enumerable.Repeat((byte)0xAB, 32), 32, .. Enumerable.Repeat((byte)0xCD, 32),
            .. U16(4), 0x13, 1, 0x13, 2, 1, 0, .. U16(extensions.Length), .. extensions];
        byte[] handshake = [1, 0, .. U16(body.Length), .. body];
        return [0x16, 3, 1, .. U16(handshake.Length), .. handshake];
    }

    public static bool Contains(byte[] data, string text) => data.AsSpan().IndexOf(Encoding.ASCII.GetBytes(text)) >= 0;

    public static VerificationReport Report(CheckId[] passing, int latency = 100, bool? system = null)
    {
        var results = Checks.Discord.Select(id => new CheckResult(id, passing.Contains(id), "", latency)).ToList();
        if (system is { } ok) results.Add(new CheckResult(CheckId.SystemPath, ok, ""));
        return new VerificationReport(results);
    }

    /// <summary>Bu çalıştırmanın geçici klasörü; sonunda silinir.</summary>
    public static readonly string TempRoot = Path.Combine(Path.GetTempPath(), $"gecit-test-{Environment.ProcessId}");

    public static string TempFolder()
    {
        var path = Path.Combine(TempRoot, Guid.NewGuid().ToString("N"));
        Directory.CreateDirectory(path);
        return path;
    }
}

public static class DomainTests
{
    [Test] public static void SonekEslesmesi()
    {
        foreach (var h in (string[])["discord.com", "GATEWAY.discord.gg", "cdn.discordapp.com.", "brazil1234.discord.media", "DISCORD.COM"])
            Expect.That(DiscordDomains.Matches(h), h);
        foreach (var h in (string[])["xdiscord.com", "discord.com.evil.net", "example.com"]) Expect.That(!DiscordDomains.Matches(h), h);
        Expect.That(RobloxDomains.Matches("WWW.Roblox.com") && RobloxDomains.Matches("cdn.arkoselabs.com"));
        Expect.That(!RobloxDomains.Matches("evil.cdn.arkoselabs.com") && !RobloxDomains.Matches("roblox.com.evil.net"));
    }

    /// <summary>PAC betiği gerçek bir JavaScript motorunda çalıştırılır ve motorun kapsamıyla karşılaştırılır.</summary>
    [Test] public static void PacMotorKapsamiylaAyni()
    {
        string[] hosts = [.. DiscordDomains.Suffixes.SelectMany(s => (string[])[s, "sub." + s]), "WWW.Roblox.com", "setup.rbxcdn.com", "t7.rbxcdn.com.",
            "cdn.arkoselabs.com", "example.com", "xroblox.com", "xdiscord.com", "roblox.com.evil.net", "evil.cdn.arkoselabs.com", "www.google.com"];
        foreach (var (d, r) in ((bool, bool)[])[(true, true), (true, false), (false, true), (false, false)])
        {
            var scope = new ServiceScope(d, r);
            var script = Pac.Script(47321, scope.Suffixes, scope.ExactHosts)
                + "function dnsDomainIs(h, d) { return h.length >= d.length && h.substring(h.length - d.length) == d; }\n"
                + $"console.log(JSON.stringify({JsonSerializer.Serialize(hosts)}.map(h => FindProxyForURL('https://' + h + '/', h))));";
            var results = JsonSerializer.Deserialize<string[]>(RunNode(script))!;
            for (var i = 0; i < hosts.Length; i++)
                Expect.That(results[i] == (scope.Matches(hosts[i]) ? "PROXY 127.0.0.1:47321; DIRECT" : "DIRECT"), $"{hosts[i]} -> {results[i]}");
        }
        Expect.That(!Pac.Script(1, DiscordDomains.Suffixes).Contains("dnsResolve", StringComparison.Ordinal));
    }

    private static string RunNode(string script)
    {
        try
        {
            using var p = Process.Start(new ProcessStartInfo("node", ["-"]) { RedirectStandardInput = true, RedirectStandardOutput = true, UseShellExecute = false })!;
            p.StandardInput.Write(script);
            p.StandardInput.Close();
            return p.StandardOutput.ReadToEnd();
        }
        catch (System.ComponentModel.Win32Exception) { throw new Skipped("node kurulu değil"); }
    }

    [Test] public static void SahipOlunanPacAdresi()
    {
        Expect.That(GecitInfo.IsOwnedPacUrl("http://127.0.0.1:47321/gecit.pac") && GecitInfo.IsOwnedPacUrl("http://127.0.0.1:47330/gecit.pac"));
        foreach (var u in (string?[])["http://127.0.0.1:8080/gecit.pac", "http://127.0.0.1:47321/other.pac", "http://corp.example/proxy.pac",
                     "http://127.0.0.1:/gecit.pac", "http://127.0.0.1:+47321/gecit.pac", "", null]) Expect.That(!GecitInfo.IsOwnedPacUrl(u), u);
    }

    [Test] public static void KopruYollari()
    {
        var s = new ServiceScope(false, true);
        Expect.Equal(Route.Protected, s.RouteFor("www.roblox.com", true, true));
        Expect.Equal(Route.EncryptedDns, s.RouteFor("x.rover.na.roblox.net", true, true));
        Expect.Equal(Route.SystemDirect, s.RouteFor("yazici.local", true, true));
        Expect.Equal(Route.SystemDirect, s.RouteFor("www.roblox.com", true, false));
        Expect.Equal(Route.Denied, s.RouteFor("discord.com", false, true));
    }

    [Test] public static void AdresKurallari()
    {
        foreach (var a in (string[])["127.0.0.1", "127.1", "10.1.2.3", "172.16.0.1", "172.31.255.255", "192.168.1.1", "169.254.169.254", "100.64.0.1", "0.0.0.0",
                     "224.0.0.1", "255.255.255.255", "::1", "::", "fe80::1", "fd00::1", "ff02::1", "::ffff:192.168.1.1", "::ffff:127.0.0.1"])
            Expect.That(AddressPolicy.IsNonPublicAddress(a), a);
        foreach (var a in (string[])["1.1.1.1", "162.159.135.232", "172.32.0.1", "195.175.254.2", "2606:4700::6810:84e5", "discord.com"])
            Expect.That(!AddressPolicy.IsNonPublicAddress(a), a);
        foreach (var h in (string[])["", "evil.com#.discord.com", "a b.com", "a\r\nb.com", "a\0.discord.com", "x@discord.com", "a/b.com", "ı.com", new('a', 254)])
            Expect.That(!AddressPolicy.IsValidHostSyntax(h), h);
        Expect.That(AddressPolicy.IsLoopbackName("LOCALHOST.") && AddressPolicy.IsLoopbackName("x.localhost") && !AddressPolicy.IsLoopbackName("localhost.example.com"));
    }
}

public static class TlsTests
{
    [Test] public static void KayitDurumlari()
    {
        var hello = Fixtures.ClientHello("discord.com");
        Expect.Equal((HelloState.NeedMore, 5), TlsClientHello.Inspect([]));
        Expect.Equal((HelloState.NeedMore, 5), TlsClientHello.Inspect(hello.AsSpan(0, 3)));
        Expect.Equal((HelloState.NeedMore, hello.Length), TlsClientHello.Inspect(hello.AsSpan(0, 20)));
        Expect.Equal((HelloState.Complete, hello.Length), TlsClientHello.Inspect(hello));
        Expect.Equal(HelloState.NotTls, TlsClientHello.Inspect("GET / HTTP/1.1"u8).State);
    }

    [Test] public static void SniBulunur()
    {
        var hello = Fixtures.ClientHello("gateway.discord.gg");
        var (start, length) = TlsClientHello.SniRange(hello)!.Value;
        Expect.Equal("gateway.discord.gg", Encoding.ASCII.GetString(hello, start, length));
    }

    /// <summary>Her kesik ve rastgele bozulmuş kayıt hatasız (istisnasız) işlenmeli.</summary>
    [Test] public static void BozukKayitCokertmez()
    {
        var hello = Fixtures.ClientHello("discord.com", 50);
        for (var n = 0; n < hello.Length; n++) TlsClientHello.SniRange(hello.AsSpan(0, n));
        var random = new Random(1);
        for (var i = 0; i < 50_000; i++)
        {
            var copy = (byte[])hello.Clone();
            for (var k = 0; k < 4; k++) copy[random.Next(copy.Length)] = (byte)random.Next(256);
            if (TlsClientHello.SplitOffset(Strategy.TlsRecordSni, copy) is { } offset) TlsClientHello.SplitRecord(copy, offset);
        }
    }

    [Test] public static void BolmeElSikismayiKorur()
    {
        var hello = Fixtures.ClientHello("discord.com", 1200);
        foreach (var s in (Strategy[])[Strategy.TlsRecordSni, Strategy.TlsRecordFirst, Strategy.TlsRecordSniTcp])
        {
            var (a, b) = TlsClientHello.SplitRecord(hello, TlsClientHello.SplitOffset(s, hello)!.Value)!.Value;
            foreach (var part in (byte[][])[a, b])
                Expect.That(part[0] == 0x16 && part[1] == 3 && part[2] == 1 && (part[3] << 8 | part[4]) == part.Length - 5);
            Expect.That(a[5..].Concat(b[5..]).SequenceEqual(hello[5..]));
            if (s != Strategy.TlsRecordFirst) Expect.That(!Fixtures.Contains(a, "discord.com") && !Fixtures.Contains(b, "discord.com"));
        }
        Expect.That(TlsClientHello.SplitOffset(Strategy.DnsOnly, hello) is null);
        Expect.That(TlsClientHello.SplitRecord(hello, 0) is null && TlsClientHello.SplitRecord(hello, hello.Length) is null);
    }
}

public static class DnsTests
{
    [Test] public static void SorguBicimi()
    {
        var q = DnsMessage.Query("discord.com", DnsRecordType.A);
        byte[] expected = [0, 0, 1, 0, 0, 1, 0, 0, 0, 0, 0, 0, 7, .. "discord"u8, 3, .. "com"u8, 0, 0, 1, 0, 1];
        Expect.That(q.SequenceEqual(expected));
    }

    [Test] public static void CnameVeSikistirma()
    {
        byte[] m = [0, 0, 0x81, 0x80, 0, 1, 0, 3, 0, 0, 0, 0, .. DnsMessage.Query("cdn.discordapp.com", DnsRecordType.A)[12..],
            0xC0, 0x0C, 0, 5, 0, 1, 0, 0, 0, 60, 0, 2, 0xC0, 0x0C,
            0xC0, 0x0C, 0, 1, 0, 1, 0, 0, 1, 44, 0, 4, 162, 159, 133, 233,
            0xC0, 0x0C, 0, 1, 0, 1, 0, 0, 0, 120, 0, 4, 162, 159, 134, 233];
        var a = DnsMessage.Parse(m, DnsRecordType.A);
        Expect.That(a.SequenceEqual([new DnsAnswer("162.159.133.233", 300), new DnsAnswer("162.159.134.233", 120)]));
        // Her kesik yanıt yalnızca DnsParseException üretmeli.
        for (var n = 0; n < m.Length; n++) try { DnsMessage.Parse(m.AsSpan(0, n), DnsRecordType.A); } catch (DnsParseException) { }
    }

    [Test] public static void HataKodlari()
    {
        try { DnsMessage.Parse([0, 0, 0x81, 0x83, 0, 0, 0, 0, 0, 0, 0, 0], DnsRecordType.A); Expect.That(false); }
        catch (DnsParseException e) { Expect.Equal(3, e.ResponseCode); }
    }
}

public static class StateTests
{
    [Test] public static void DogrulamaOlmadanBagliOlmaz()
    {
        var s = StateMachine.Reduce(ConnectionState.Off, EventKind.StartRequested);
        Expect.Equal(StateKind.Starting, s.Kind);
        s = StateMachine.Reduce(s, EventKind.EngineReady);
        Expect.Equal(StateKind.EngineRunning, s.Kind);
        foreach (var e in (EventKind[])[EventKind.StartRequested, EventKind.EngineReady, EventKind.Stopped])
            Expect.That(StateMachine.Reduce(s, e).Kind != StateKind.Verified);
        s = StateMachine.Reduce(s, EventKind.VerificationStarted);
        Expect.Equal(StateKind.Partial, StateMachine.Reduce(s, new(EventKind.VerificationFinished, Outcome.Partial)).Kind);
        Expect.Equal(StateKind.Failed, StateMachine.Reduce(s, new(EventKind.VerificationFinished, Outcome.Failed("x"))).Kind);
    }

    [Test] public static void DurdurVeCokme()
    {
        foreach (var k in (StateKind[])[StateKind.Starting, StateKind.EngineRunning, StateKind.Verifying, StateKind.Partial, StateKind.Verified])
            Expect.Equal(StateKind.Stopping, StateMachine.Reduce(new(k), EventKind.StopRequested).Kind);
        Expect.Equal(StateKind.Off, StateMachine.Reduce(ConnectionState.Off, EventKind.StopRequested).Kind);
        Expect.Equal(StateKind.Starting, StateMachine.Reduce(new(StateKind.Verified), new(EventKind.EngineExited, Restarting: true)).Kind);
        Expect.Equal(StateKind.Failed, StateMachine.Reduce(new(StateKind.Verified), new(EventKind.EngineExited)).Kind);
        Expect.Equal(StateKind.Stopping, StateMachine.Reduce(new(StateKind.Stopping), new(EventKind.EngineExited)).Kind);
        Expect.Equal(StateKind.Off, StateMachine.Reduce(ConnectionState.Off, new(EventKind.Failure, Reason: "x")).Kind);
    }
}

public static class VerificationTests
{
    [Test] public static void Sonuclar()
    {
        Expect.Equal(OutcomeKind.Verified, Fixtures.Report(Checks.Discord, system: true).Outcome.Kind);
        Expect.Equal(OutcomeKind.Partial, Fixtures.Report(Checks.Discord, system: false).Outcome.Kind);
        Expect.Equal(OutcomeKind.Partial, Fixtures.Report([CheckId.Web, CheckId.Api]).Outcome.Kind);
        Expect.Equal(OutcomeKind.Failed, Fixtures.Report([]).Outcome.Kind);
        Expect.Equal(OutcomeKind.Failed, new VerificationReport([]).Outcome.Kind);
    }

    [Test] public static void RobloxHttpsGirisiKanitlamaz()
    {
        var roblox = Checks.Roblox.Select(id => new CheckResult(id, true, "", 60)).ToList();
        var both = new VerificationReport([.. Fixtures.Report(Checks.Discord, system: true).Results, .. roblox], true, true);
        Expect.Equal(OutcomeKind.Partial, both.Outcome.Kind);
        Expect.That(both.RobloxPassed && both.DiscordHealth == ServiceHealth.Reachable);
        var only = new VerificationReport(roblox, false, true);
        Expect.Equal(60, only.RobloxLatency);
        Expect.That(new VerificationReport([], false, true).Outcome.Reason!.Contains("Roblox", StringComparison.Ordinal));
    }

    [Test] public static void GecikmeBasarisizlariSaymaz()
    {
        var r = new VerificationReport([new(CheckId.Web, true, "", 100), new(CheckId.Api, true, "", 300), new(CheckId.Gateway, false, "", 8000),
            new(CheckId.Cdn, true, "", 200), new(CheckId.DirectWeb, true, "", 5)]);
        Expect.Equal(200, r.DiscordLatency);
    }

    [Test] public static void EngelSayfasiIndirmeSayilmaz()
    {
        Expect.That(Verifier.DownloadProblem(System.Net.HttpStatusCode.PartialContent, "MZ"u8) is null);
        Expect.That(Verifier.DownloadProblem(System.Net.HttpStatusCode.OK, "<!"u8) is not null);
        Expect.That(Verifier.DownloadProblem(System.Net.HttpStatusCode.OK, []) is not null);
        Expect.That(Verifier.DownloadProblem(System.Net.HttpStatusCode.Forbidden, "MZ"u8) is not null);
    }
}

public static class ProfileTests
{
    [Test] public static void EnAzMudahaleliProfilSecilir()
    {
        static ProfileTrial T(Strategy s, int ms, CheckId[]? passing = null) => new(s, Fixtures.Report(passing ?? Checks.Discord, ms));
        Expect.Equal<Strategy?>(Strategy.TlsRecordSni, ProfileSelector.Choose([T(Strategy.TlsRecordSniTcp, 110), T(Strategy.TlsRecordSni, 120)]));
        Expect.Equal<Strategy?>(Strategy.TlsRecordSniTcp, ProfileSelector.Choose([T(Strategy.TlsRecordSni, 400), T(Strategy.TlsRecordSniTcp, 150)]));
        Expect.Equal<Strategy?>(Strategy.DnsOnly, ProfileSelector.Choose(StrategyInfo.AutoOrder.Select(s => T(s, 100))));
        Expect.Equal<Strategy?>(null, ProfileSelector.Choose([T(Strategy.TlsRecordSni, 100, [CheckId.Web, CheckId.Api, CheckId.Cdn]), T(Strategy.DnsOnly, 100, [])]));
    }

    [Test] public static void AyarlarSaklanir()
    {
        var path = Path.Combine(Fixtures.TempFolder(), "ayarlar.json");
        var s = Settings.Load(path);
        Expect.That(s is { DiscordEnabled: true, RobloxEnabled: true, AutoProfile: true });
        s.RobloxEnabled = false;
        s.Remember(Strategy.TlsRecordFirst, "a|192.168.1.1");
        var again = Settings.Load(path);
        Expect.That(!again.RobloxEnabled);
        Expect.Equal<Strategy?>(Strategy.TlsRecordFirst, again.LastGood("a|192.168.1.1"));
        Expect.Equal<Strategy?>(null, again.LastGood("a|10.0.0.1"));
        File.WriteAllText(path, "{bozuk");
        Expect.That(Settings.Load(path).DiscordEnabled);
    }
}

public static class ProxyManagerTests
{
    private const string Ours = "http://127.0.0.1:47321/gecit.pac";
    private static (MemoryProxy, ProxyManager, string) Make()
    {
        var journal = Path.Combine(Fixtures.TempFolder(), "yedek.json");
        var memory = new MemoryProxy();
        return (memory, new ProxyManager(memory, journal), journal);
    }

    [Test] public static void OncekiAyarBirebirDoner()
    {
        foreach (var original in (ProxyState[])[new(false, true, null), new(false, false, null), new(true, false, "http://corp/proxy.pac"), new(true, true, "http://corp/proxy.pac"), new(false, true, "http://corp/kapali.pac")])
        {
            var (memory, manager, journal) = Make();
            memory.States[""] = original;
            memory.States["VPN"] = new(false, true, null);
            manager.Apply(47321);
            Expect.Equal(new ProxyState(true, false, Ours), memory.States[""]);
            Expect.That(manager.IsActive(47321) && File.Exists(journal));
            Expect.Equal(2, manager.Restore());
            Expect.Equal(original, memory.States[""]);
            Expect.Equal(new ProxyState(false, true, null), memory.States["VPN"]);
            Expect.That(!File.Exists(journal));
        }
    }

    /// <summary>Uygulama çöktü, yeniden açıldı ve başka portla başlatıldı: ilk yedek korunmalı.</summary>
    [Test] public static void CokmeSonrasiIlkYedekKorunur()
    {
        var (memory, manager, journal) = Make();
        memory.States[""] = new(true, false, "http://corp/proxy.pac");
        manager.Apply(47321);
        var second = new ProxyManager(memory, journal);
        second.Apply(47322);
        Expect.Equal("http://127.0.0.1:47322/gecit.pac", memory.States[""].PacUrl);
        second.Restore();
        Expect.Equal(new ProxyState(true, false, "http://corp/proxy.pac"), memory.States[""]);
    }

    [Test] public static void BaskasininAyarinaDokunulmaz()
    {
        var (memory, manager, _) = Make();
        manager.Apply(47321);
        memory.States[""] = new(true, false, "http://other/x.pac");
        Expect.Equal(0, manager.Restore());
        Expect.Equal("http://other/x.pac", memory.States[""].PacUrl);
    }

    [Test] public static void YedekKaybolduysaBizimkiKapatilir()
    {
        var (memory, manager, journal) = Make();
        manager.Apply(47321);
        File.WriteAllText(journal, "bozuk");
        Expect.Equal(1, manager.Restore());
        Expect.Equal(new ProxyState(false, true, null), memory.States[""]);
    }

    /// <summary>Sahipsiz kalan eski motor, yeniden açılmış uygulamanın ayarını silmemeli.</summary>
    [Test] public static void EskiMotorYeniAyariSilmez()
    {
        var (memory, manager, journal) = Make();
        manager.Apply(47322);
        Expect.Equal(0, manager.Restore(onlyPort: 47321));
        Expect.That(manager.IsActive(47322) && File.Exists(journal));
        Expect.Equal(1, manager.Restore(onlyPort: 47322));
    }
}

public static class RobloxLogTests
{
    [Test] public static void Ayristirma()
    {
        var d = RobloxLogParser.Parse("[FLog::UpdateController] HttpError: TlsVerificationFail https://clientsettingscdn.roblox.com/v2/x?token=GIZLI")!;
        Expect.That(d is { Stage: RobloxStage.Bootstrap, Cause: RobloxCause.TlsVerificationFailed });
        Expect.That(!d.SafeLogLine.Contains("GIZLI", StringComparison.Ordinal));
        Expect.Equal(RobloxStage.Unknown, RobloxLogParser.Parse("HttpError: Timedout")!.Stage);
        Expect.Equal(403, RobloxLogParser.Parse("auth.roblox.com HTTP Status Code: 403")!.Code);
        Expect.That(RobloxLogParser.Parse("[FLog::Network] RakNet connected")!.Cause == RobloxCause.UdpObserved);
        Expect.That(RobloxLogParser.Parse("olağan satır") is null);
    }

    [Test] public static void YalnizcaYeniSatirlarOkunur()
    {
        var folder = Fixtures.TempFolder();
        var file = Path.Combine(folder, "0.1_20261230T1_Player_ABC_last.log");
        File.WriteAllText(file, "HttpError: SslConnectFail\n");
        var reader = new RobloxLogReader(folder);
        Expect.Equal(1, reader.LatestSnapshot().Count);
        reader.BeginSession();
        Expect.Equal(0, reader.Poll().Count);
        File.AppendAllText(file, "HttpError: Timedout\nyarım satır HttpError: SslCon");
        Expect.Equal(RobloxCause.TimedOut, reader.Poll().Single().Cause);
        File.AppendAllText(file, "nectFail\n");
        Expect.Equal(RobloxCause.TlsHandshakeFailed, reader.Poll().Single().Cause);
        Expect.Equal(0, new RobloxLogReader(Path.Combine(folder, "yok")).Poll().Count);
    }
}

public static class UpdateTests
{
    private static byte[] Json(string tag, string page, string asset, bool draft = false) => JsonSerializer.SerializeToUtf8Bytes(
        new { tag_name = tag, html_url = page, draft, prerelease = false, assets = new[] { new { name = asset } } });
    private const string Page = "https://github.com/a/b/releases/tag/v0.4.0";

    [Test] public static void SurumYaniti()
    {
        Expect.Equal("0.4.0", UpdateChecker.Parse(Json("v0.4.0", Page, "Vexa-Gecit-0.4.0-windows-x64.zip"), "a/b")?.Version);
        Expect.That(UpdateChecker.Parse(Json("v0.4.0", Page, "Vexa-Gecit-0.4.0-universal.dmg"), "a/b") is null, "yalnızca Mac sürümü");
        Expect.That(UpdateChecker.Parse(Json("v0.4.0", "https://evil.com/a/b/releases/x", "windows"), "a/b") is null);
        Expect.That(UpdateChecker.Parse(Json("v0.4.0", Page, "windows", draft: true), "a/b") is null);
        Expect.That(UpdateChecker.Parse("[]"u8.ToArray(), "a/b") is null && UpdateChecker.Parse("x"u8.ToArray(), "a/b") is null);
    }

    [Test] public static void SurumKarsilastirma()
    {
        Expect.That(UpdateChecker.IsNewer("0.3.10", "0.3.9") && UpdateChecker.IsNewer("1.0", "0.9.9.9"));
        Expect.That(!UpdateChecker.IsNewer("0.3.1", "0.3.1.0") && !UpdateChecker.IsNewer("abc", "0.1"));
        var now = new DateTime(2026, 12, 30, 12, 0, 0, DateTimeKind.Utc);
        Expect.That(UpdateChecker.IsDue(null, now) && !UpdateChecker.IsDue(now.AddHours(-1), now) && UpdateChecker.IsDue(now.AddDays(-1), now) && UpdateChecker.IsDue(now.AddDays(1), now));
    }
}

public static class ScanTests
{
    private static ConnectOutcome O(ConnectKind k) => new(k, k == ConnectKind.Connected ? 10 : null);

    [Test] public static void DnsVeDpiKararlari()
    {
        Expect.Equal(DnsFinding.WrongAddress, ScanAnalysis.Dns(["195.175.254.2"], ["162.159.135.232"], O(ConnectKind.Timeout), O(ConnectKind.Connected)));
        Expect.Equal(DnsFinding.WrongAddress, ScanAnalysis.Dns(["192.168.1.1"], null, null, null));
        Expect.Equal(DnsFinding.Correct, ScanAnalysis.Dns(["162.159.1.1"], ["162.159.2.2"], O(ConnectKind.Reset), O(ConnectKind.Reset)));
        Expect.Equal(DnsFinding.NoAnswer, ScanAnalysis.Dns(null, ["1.2.3.4"], null, null));
        Expect.Equal(DnsFinding.Unknown, ScanAnalysis.Dns(null, null, null, null));
        Expect.Equal(DnsFinding.WrongAddress, ScanAnalysis.WithSharedAddress(DnsFinding.Unknown, ["195.175.254.2"], ["195.175.254.2"]));
        Expect.Equal(DnsFinding.Unknown, ScanAnalysis.WithSharedAddress(DnsFinding.Unknown, ["1.2.3.4"], ["195.175.254.2"]));
        Expect.Equal(DirectFinding.Dpi, ScanAnalysis.Direct(O(ConnectKind.Connected), O(ConnectKind.Reset)));
        Expect.Equal(DirectFinding.IpBlocked, ScanAnalysis.Direct(O(ConnectKind.Timeout), null));
        Expect.Equal(DirectFinding.Open, ScanAnalysis.Direct(O(ConnectKind.Connected), O(ConnectKind.Connected)));
        Expect.Equal("Discord bu ağda engelli: DNS yanlış adres veriyor ve DPI bağlantıyı kesiyor. Vexa Geçit ile çalışıyor: TLS kayıt bölme (SNI).",
            ScanAnalysis.Summary(ScanService.Discord, DnsFinding.WrongAddress, DirectFinding.Dpi, Strategy.TlsRecordSni, true));
    }
}

public static class PlatformTests
{
    [Test] public static void EnYeniSurumKlasoru()
    {
        var root = Fixtures.TempFolder();
        foreach (var v in (string[])["app-1.0.9", "app-1.0.10", "app-1.0.11"]) Directory.CreateDirectory(Path.Combine(root, v));
        File.WriteAllText(Path.Combine(root, "app-1.0.9", "Discord.exe"), "");
        File.WriteAllText(Path.Combine(root, "app-1.0.10", "Discord.exe"), "");
        // app-1.0.11 yarım güncelleme: içinde Discord.exe yok.
#pragma warning disable CA1416 // yalnızca dosya sistemi kullanan saf yardımcı
        Expect.That(WindowsApps.NewestVersion(root, "app-", "Discord.exe")!.Contains("app-1.0.10", StringComparison.Ordinal));
        Expect.That(WindowsApps.NewestVersion(Path.Combine(root, "yok"), "app-", "Discord.exe") is null);
#pragma warning restore CA1416
        Expect.Equal("--proxy-pac-url=http://127.0.0.1:47323/gecit.pac", ProcessProxy.DiscordArgument(47323));
        Expect.Equal("http://127.0.0.1:47323", ProcessProxy.Environment(47323)["HTTPS_PROXY"]);
    }

    [Test] public static void TanilamaDosyasiKullaniciAdiniGizler()
    {
        var profile = Environment.GetFolderPath(Environment.SpecialFolder.UserProfile);
        Expect.That(!DiagnosticsExport.Redact($"yol {profile}/x").Contains(profile, StringComparison.Ordinal));
        var platform = new SimulatedPlatform(Fixtures.TempFolder());
        var log = new AppLog(Path.Combine(platform.DataDirectory, "gunluk"));
        log.Write($"deneme {profile}");
        var manager = new ProxyManager(platform.Proxy, Path.Combine(platform.DataDirectory, "y.json"));
        var path = DiagnosticsExport.Create(platform, manager, log, "özet", changeProxy: true);
        using var zip = System.IO.Compression.ZipFile.OpenRead(path);
        foreach (var e in zip.Entries)
        {
            using var r = new StreamReader(e.Open());
            var text = r.ReadToEnd();
            Expect.That(!text.Contains(profile, StringComparison.Ordinal), e.Name);
            if (e.Name == "ozet.txt") Expect.That(text.Contains("eski hâline döndü", StringComparison.Ordinal) && !text.Contains("[HATA]", StringComparison.Ordinal), text);
        }
        Expect.Equal(2, zip.Entries.Count);
    }
}
