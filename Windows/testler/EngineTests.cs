using System.Diagnostics;
using System.Net;
using System.Net.Security;
using System.Net.Sockets;
using System.Security.Cryptography;
using System.Security.Cryptography.X509Certificates;
using System.Text;
using Gecit.App;
using Gecit.Engine;
using Gecit.Platform;

namespace Gecit.Testler;

/// <summary>Motor süreci ve proxy davranışı. Yalnızca loopback kullanılır; internete çıkılmaz.</summary>
public static class EngineTests
{
    private static string Self => Environment.ProcessPath!;
    private static readonly EngineOptions Default = new(Strategy.TlsRecordSni, DohProvider.Cloudflare);

    private static async Task<string> Exchange(int port, string raw)
    {
        using var client = new TcpClient();
        await client.ConnectAsync(IPAddress.Loopback, port);
        await client.GetStream().WriteAsync(Encoding.UTF8.GetBytes(raw));
        using var reader = new StreamReader(client.GetStream(), Encoding.UTF8);
        return await reader.ReadToEndAsync().WaitAsync(TimeSpan.FromSeconds(5));
    }

    private static Task<string> Get(int port, string host) => Exchange(port, $"GET http://{host}/ HTTP/1.1\r\nHost: {host}\r\n\r\n");
    private static void Status(int code, string reply, string? what = null) =>
        Expect.That(reply.StartsWith($"HTTP/1.1 {code} ", StringComparison.Ordinal), $"{what}: {reply[..Math.Min(40, reply.Length)]}");

    [Test] public static async Task BaslatSaglikYontemDurdur()
    {
        using var engine = new EngineController(Self);
        var crashed = false;
        engine.UnexpectedExit += _ => crashed = true;
        await engine.StartAsync(Default);
        Expect.Equal("tlsrec-sni", (await engine.HealthAsync())!.Strategy);
        await engine.SetStrategyAsync(Strategy.TlsRecordFirst);
        Expect.Equal("tlsrec-1", (await engine.HealthAsync())!.Strategy);
        engine.Stop();
        Expect.That(!engine.IsRunning);
        await Task.Delay(300);
        Expect.That(!crashed, "istenen durdurma çökme sayılmamalı");
        Expect.That(EngineController.IsPortFree(engine.Port));
    }

    [Test] public static async Task SonlandirmaCokmeOlarakBildirilir()
    {
        using var engine = new EngineController(Self);
        var crashed = new TaskCompletionSource();
        engine.UnexpectedExit += _ => crashed.TrySetResult();
        await engine.StartAsync(Default);
        Process.GetProcessById((await engine.HealthAsync())!.Pid).Kill();
        await crashed.Task.WaitAsync(TimeSpan.FromSeconds(5));
    }

    [Test] public static async Task KapsamVeYontemlerBagimsiz()
    {
        using var engine = new EngineController(Self);
        await engine.StartAsync(Default);
        Status(403, await Get(engine.Port, "www.roblox.com"));
        Status(301, await Get(engine.Port, "discord.com"));
        await engine.StartAsync(Default with { Roblox = true });
        foreach (var h in (string[])["www.roblox.com", "setup.rbxcdn.com", "cdn.arkoselabs.com", "gateway.discord.gg"]) Status(301, await Get(engine.Port, h), h);
        foreach (var h in (string[])["xroblox.com", "roblox.com.evil.net", "other.arkoselabs.com", "example.com"]) Status(403, await Get(engine.Port, h), h);
        await engine.SetRobloxStrategyAsync(Strategy.TlsRecordSniTcp);
        var health = (await engine.HealthAsync())!;
        Expect.That(health is { Strategy: "tlsrec-sni", RobloxStrategy: "tlsrec-sni-tcp" });
        await engine.StartAsync(Default with { Discord = false, Roblox = true });
        Status(403, await Get(engine.Port, "discord.com"));
        var pac = await Exchange(engine.Port, "GET /gecit.pac HTTP/1.1\r\n\r\n");
        Expect.That(!pac.Contains("discord", StringComparison.Ordinal) && pac.Contains("roblox.com", StringComparison.Ordinal));
    }

    [Test] public static async Task KontrolAnahtarIster()
    {
        using var engine = new EngineController(Self);
        await engine.StartAsync(Default);
        Status(403, await Exchange(engine.Port, "GET /strategy?name=dns-only HTTP/1.1\r\n\r\n"));
        Status(403, await Exchange(engine.Port, "GET /quit HTTP/1.1\r\nX-Gecit-Token: yanlis\r\n\r\n"));
        Expect.Equal("tlsrec-sni", (await engine.HealthAsync())!.Strategy);
    }

    [Test] public static async Task BozukIstekler()
    {
        using var engine = new EngineController(Self);
        await engine.StartAsync(Default);
        var p = engine.Port;
        foreach (var t in (string[])["[::1]x443", "evil.com#.discord.com:443", "a%0d.discord.com:443", "discord.com:99999", "discord.com:0"])
            Status(400, await Exchange(p, $"CONNECT {t} HTTP/1.1\r\n\r\n"), t);
        Status(400, await Exchange(p, "GET http://127.0.0.1:70000/ HTTP/1.1\r\n\r\n"));
        Status(400, await Exchange(p, "GET http://user@discord.com/ HTTP/1.1\r\n\r\n"));
        Status(400, await Exchange(p, "sacma\r\n\r\n"));
        Status(403, await Exchange(p, $"GET /gecit.pac HTTP/1.1\r\nHost: attacker.example:{p}\r\n\r\n"), "yabancı Host");
        Status(200, await Exchange(p, $"GET /gecit.pac HTTP/1.1\r\nHost: 127.0.0.1:{p}\r\n\r\n"));
        var crlf = await Exchange(p, "GET http://discord.com/a%0d%0aSet-Cookie:%20pwn=1 HTTP/1.1\r\nHost: discord.com\r\n\r\n");
        Status(301, crlf);
        Expect.That(!crlf.Contains("\r\nSet-Cookie", StringComparison.Ordinal) && crlf.Contains("Location: https://discord.com/a%0d%0aSet-Cookie", StringComparison.Ordinal));
        Expect.That(engine.IsRunning);
    }

    [Test] public static async Task KopruYerelHedefleriReddeder()
    {
        using var bridge = new EngineController(Self);
        await bridge.StartAsync(Default with { Roblox = true, NativeBridge = true });
        foreach (var t in (string[])["192.168.1.1:80", "127.0.0.1:443", "127.1:443", "localhost:443", "[::1]:443", "169.254.169.254:80", "10.0.0.1:443", "discord.com:22"])
            Status(403, await Exchange(bridge.Port, $"CONNECT {t} HTTP/1.1\r\n\r\n"), t);
        Expect.Equal(true, (await bridge.HealthAsync())!.NativeEnabled);
        await bridge.SetNativeActiveAsync(false);
        Expect.Equal(false, (await bridge.HealthAsync())!.NativeEnabled);
    }

    private static Process Sleeper() => Process.Start(new ProcessStartInfo(Self, ["--bekle"]) { UseShellExecute = false })!;

    [Test] public static async Task KopruIstemcisiyleKapanir()
    {
        using var client = Sleeper();
        using var bridge = new EngineController(Self);
        await bridge.StartAsync(Default with { Roblox = true, NativeBridge = true });
        await bridge.AttachNativeClientAsync(client.Id);
        await Task.Delay(300);
        Expect.That(bridge.IsRunning);
        client.Kill();
        await Expect.Eventually(() => !bridge.IsRunning, 10);
    }

    /// <summary>Sahip uygulama ölünce olağan motor kapanır; köprü ise doğrudan aktarıma döner ve yaşar.</summary>
    [Test] public static async Task SahipOlunceDavranis()
    {
        foreach (var bridge in (bool[])[false, true])
        {
            using var owner = Sleeper();
            var port = GecitInfo.AllowedPorts.First(EngineController.IsPortFree);
            var info = new ProcessStartInfo(Self, ["--motor", "--port", $"{port}", "--parent-pid", $"{owner.Id}", .. bridge ? (string[])["--native-bridge"] : []])
                { UseShellExecute = false, RedirectStandardOutput = true };
            info.Environment["GECIT_TOKEN"] = "deneme";
            using var engine = Process.Start(info)!;
            try
            {
                await engine.StandardOutput.ReadLineAsync();
                Task<string> Call(string path) => Exchange(port, $"GET {path} HTTP/1.1\r\nX-Gecit-Token: deneme\r\n\r\n");
                if (bridge) Status(200, await Call($"/native/client?pid={Environment.ProcessId}"));
                owner.Kill();
                if (bridge) await Expect.Eventually(async () => (await Call("/health")).Contains("\"nativeEnabled\":false", StringComparison.Ordinal), 10);
                else await Expect.Eventually(() => engine.HasExited, 10);
            }
            finally { if (!engine.HasExited) engine.Kill(); }
        }
    }

    // ---- Tünel: gerçek baytlar ----

    private static (ProxyServer Server, int Port) StartProxy(Strategy strategy)
    {
        var port = GecitInfo.AllowedPorts.First(EngineController.IsPortFree);
        var server = new ProxyServer(new EngineConfig { Port = port, Strategy = strategy, AllowAnyHost = true }, new EngineLog()) { TestResolver = _ => ["127.0.0.1"], Exit = _ => { } };
        server.Start();
        _ = server.AcceptLoopAsync();
        return (server, port);
    }

    private static async Task<(TcpClient Client, TcpClient Upstream)> Tunnel(int port, TcpListener upstream)
    {
        var client = new TcpClient { NoDelay = true };
        await client.ConnectAsync(IPAddress.Loopback, port);
        await client.GetStream().WriteAsync(Encoding.ASCII.GetBytes($"CONNECT discord.com:{((IPEndPoint)upstream.LocalEndpoint).Port} HTTP/1.1\r\n\r\n"));
        var accepted = await upstream.AcceptTcpClientAsync().WaitAsync(TimeSpan.FromSeconds(5));
        var reply = new byte["HTTP/1.1 200 Connection Established\r\n\r\n".Length];
        await client.GetStream().ReadExactlyAsync(reply);
        Status(200, Encoding.ASCII.GetString(reply));
        return (client, accepted);
    }

    [Test] public static async Task IlkKayitBolunurGerisiAynen()
    {
        var hello = Fixtures.ClientHello("discord.com", 1500);
        byte[] later = [.. Enumerable.Range(0, 200_000).Select(i => (byte)(i * 7))];
        foreach (var strategy in StrategyInfo.AutoOrder)
        {
            var (server, port) = StartProxy(strategy);
            using var proxy = server;
            using var upstream = new TcpListener(IPAddress.Loopback, 0);
            upstream.Start();
            var (client, up) = await Tunnel(port, upstream);
            using (client) using (up)
            {
                // Yarım kapanıştan sonra TcpClient.GetStream() çağrılamaz; akışlar baştan alınır.
                NetworkStream down = client.GetStream(), origin = up.GetStream();
                // Kayıt parça parça gelir; motor bütününü bekleyip bir kez bölmeli.
                foreach (var part in hello.Chunk(400)) { await down.WriteAsync(part); await Task.Delay(5); }
                var expected = TlsClientHello.SplitOffset(strategy, hello) is { } o && TlsClientHello.SplitRecord(hello, o) is var (a, b) ? [.. a, .. b] : hello;
                var got = new byte[expected.Length];
                await origin.ReadExactlyAsync(got).AsTask().WaitAsync(TimeSpan.FromSeconds(5));
                Expect.That(got.SequenceEqual(expected), strategy.Id());
                if (strategy is Strategy.TlsRecordSni or Strategy.TlsRecordSniTcp) Expect.That(!Fixtures.Contains(got, "discord.com"));

                var write = down.WriteAsync(later).AsTask();
                var received = new byte[later.Length];
                await origin.ReadExactlyAsync(received).AsTask().WaitAsync(TimeSpan.FromSeconds(5));
                await write;
                Expect.That(received.SequenceEqual(later));

                // Yarım kapanış: istemci göndermeyi bitirse de sunucunun yanıtı ulaşmalı.
                client.Client.Shutdown(SocketShutdown.Send);
                Expect.Equal(0, await origin.ReadAsync(new byte[1]));
                await origin.WriteAsync("son"u8.ToArray());
                up.Client.Shutdown(SocketShutdown.Send);
                using var reader = new StreamReader(down);
                Expect.Equal("son", await reader.ReadToEndAsync().WaitAsync(TimeSpan.FromSeconds(5)));
            }
        }
    }

    [Test] public static async Task EksikKayitIkiSaniyedeIletilir()
    {
        var hello = Fixtures.ClientHello("discord.com");
        var (server, port) = StartProxy(Strategy.TlsRecordSni);
        using var proxy = server;
        using var upstream = new TcpListener(IPAddress.Loopback, 0);
        upstream.Start();
        var (client, up) = await Tunnel(port, upstream);
        using (client) using (up)
        {
            await client.GetStream().WriteAsync(hello.AsMemory(0, 30));
            var first = new byte[30];
            await up.GetStream().ReadExactlyAsync(first).AsTask().WaitAsync(TimeSpan.FromSeconds(4));
            await client.GetStream().WriteAsync(hello.AsMemory(30));
            var rest = new byte[hello.Length - 30];
            await up.GetStream().ReadExactlyAsync(rest).AsTask().WaitAsync(TimeSpan.FromSeconds(4));
            Expect.That(first.Concat(rest).SequenceEqual(hello));
        }
    }

    /// <summary>Bölünmüş ClientHello'yu gerçek bir TLS sunucusu kabul etmeli ve veri iki yönde akmalı.</summary>
    [Test] public static async Task GercekTlsElSikismasi()
    {
        using var key = RSA.Create(2048);
        var request = new CertificateRequest("CN=discord.com", key, HashAlgorithmName.SHA256, RSASignaturePadding.Pkcs1);
        using var self = request.CreateSelfSigned(DateTimeOffset.Now.AddDays(-1), DateTimeOffset.Now.AddDays(1));
        using var certificate = X509CertificateLoader.LoadPkcs12(self.Export(X509ContentType.Pfx), null);
        foreach (var strategy in StrategyInfo.AutoOrder)
        {
            var (server, port) = StartProxy(strategy);
            using var proxy = server;
            using var upstream = new TcpListener(IPAddress.Loopback, 0);
            upstream.Start();
            var (client, up) = await Tunnel(port, upstream);
            using (client) using (up)
            {
                await using var serverTls = new SslStream(up.GetStream());
                await using var clientTls = new SslStream(client.GetStream(), false, (_, c, _, _) => c?.GetCertHashString() == certificate.GetCertHashString());
                await Task.WhenAll(serverTls.AuthenticateAsServerAsync(certificate), clientTls.AuthenticateAsClientAsync("discord.com")).WaitAsync(TimeSpan.FromSeconds(10));
                await clientTls.WriteAsync("merhaba"u8.ToArray());
                var buffer = new byte[7];
                await serverTls.ReadExactlyAsync(buffer);
                Expect.Equal("merhaba", Encoding.UTF8.GetString(buffer));
            }
            Expect.Equal(strategy == Strategy.DnsOnly ? 0 : 1, server.Stats.Snapshot(strategy, DohProvider.Cloudflare, null, null).Desynced);
        }
    }

    [Test] public static async Task YuzBaglantiAyniAnda()
    {
        var (server, port) = StartProxy(Strategy.TlsRecordSni);
        using var proxy = server;
        using var upstream = new TcpListener(IPAddress.Loopback, 0);
        upstream.Start(256);
        var accept = Task.Run(async () =>
        {
            for (var i = 0; i < 100; i++)
            {
                var c = await upstream.AcceptTcpClientAsync();
                _ = Task.Run(async () => { using (c) await c.GetStream().CopyToAsync(c.GetStream()); });
            }
        });
        var target = ((IPEndPoint)upstream.LocalEndpoint).Port;
        await Task.WhenAll(Enumerable.Range(0, 100).Select(async i =>
        {
            using var c = new TcpClient();
            await c.ConnectAsync(IPAddress.Loopback, port);
            await c.GetStream().WriteAsync(Encoding.ASCII.GetBytes($"CONNECT discord.com:{target} HTTP/1.1\r\n\r\n"));
            await c.GetStream().ReadExactlyAsync(new byte["HTTP/1.1 200 Connection Established\r\n\r\n".Length]);
            var data = Encoding.ASCII.GetBytes($"tls-degil-{i}");
            await c.GetStream().WriteAsync(data);
            var back = new byte[data.Length];
            await c.GetStream().ReadExactlyAsync(back);
            Expect.That(back.SequenceEqual(data));
        }));
        await accept;
        await Expect.Eventually(() => server.Stats.Snapshot(Strategy.DnsOnly, DohProvider.Cloudflare, null, null).Active == 0);
    }
}

/// <summary>Gerçek Discord ve Roblox sunucularına, hesap kullanmadan. Yalnızca --ag ile çalışır.</summary>
public static class LiveTests
{
    private static string Self => Environment.ProcessPath!;

    private static async Task WithModel(Func<AppModel, SimulatedPlatform, Task> body) => await Program.RunSingleThreaded(async () =>
    {
        var platform = new SimulatedPlatform(Fixtures.TempFolder());
        var model = new AppModel(platform, Self);
        model.Settings.CheckUpdates = false;
        try { await body(model, platform); }
        finally
        {
            Expect.That(await model.ShutdownAsync());
            Expect.That(!platform.Memory.States[""].PacEnabled, "çıkışta proxy ayarı geri alınmalı");
        }
    });

    private static async Task Settle(AppModel m)
    {
        while (m.CurrentOperation is { } t) await t;
    }

    [Test(Network = true)] public static Task BaslatDogrulaDurdur() => WithModel(async (m, p) =>
    {
        m.Start();
        await Settle(m);
        Console.WriteLine($"           durum={m.State.Title} {m.State.Reason} profil={m.ActiveStrategy?.Id()} discord={m.Report?.DiscordLatency} ms roblox={m.Report?.RobloxLatency} ms");
        Console.WriteLine($"           {m.Report?.LogLine}");
        Expect.That(m.State.IsSettled, m.State.Reason);
        Expect.That(p.Memory.States[""].PacEnabled);
        Expect.That(m.Report!.DiscordHealth == ServiceHealth.Reachable && m.Report.RobloxHealth == ServiceHealth.Reachable);
        await m.OpenDiscordAsync();
        Expect.Equal<int?>(m.EnginePort, p.SimulatedApps.DiscordPort);

        // Motor öldürülürse uygulama kendini toparlamalı.
        Process.GetProcessById((await WaitHealth(m)).Pid).Kill();
        await Expect.Eventually(() => m.CurrentOperation is not null);
        await Settle(m);
        Expect.That(m.State.IsSettled && p.Memory.States[""].PacEnabled, m.State.Reason);

        m.Stop();
        await Settle(m);
        Expect.Equal(StateKind.Off, m.State.Kind);
        Expect.That(!p.Memory.States[""].PacEnabled);
    });

    private static async Task<EngineHealth> WaitHealth(AppModel m)
    {
        await Expect.Eventually(() => m.Health is not null, 8);
        return m.Health!;
    }

    [Test(Network = true)] public static Task BaslarkenDurdur() => WithModel(async (m, p) =>
    {
        foreach (var delay in (int[])[0, 100, 700, 1500])
        {
            m.Start();
            await Task.Delay(delay);
            m.Stop();
            await Settle(m);
            Expect.Equal(StateKind.Off, m.State.Kind);
            Expect.That(!p.Memory.States[""].PacEnabled);
        }
        m.Start();
        await Task.Delay(300);
        m.SetServices(discord: true, roblox: false);
        await Expect.Eventually(() => m.State.IsSettled && m.CurrentOperation is null, 30);
        Expect.That(!m.Report!.RobloxRequested);
    });

    [Test(Network = true)] public static async Task AgTaramasi()
    {
        var r = await new NetworkScanner(Self, DohProvider.Cloudflare).RunAsync([ScanService.Discord, ScanService.Roblox], null, CancellationToken.None);
        foreach (var s in r.Services) Console.WriteLine($"           {s.Summary} [{s.DirectDetail}]");
        Console.WriteLine($"           {r.LogLine}");
        Expect.That(r.EngineError is null, r.EngineError);
        Expect.That(r.Health.Internet.IsConnected && r.Health.EncryptedDns.IsConnected);
        Expect.That(r.Services.All(s => s.Recommended is not null));
    }

    /// <summary>Kontrollerin tek seferlik değil, art arda da tutarlı olduğunu ölçer.</summary>
    [Test(Network = true)] public static async Task RobloxKontrolleriTutarli()
    {
        using var engine = new EngineController(Self);
        await engine.StartAsync(new EngineOptions(Strategy.TlsRecordSni, DohProvider.Cloudflare, Roblox: true));
        List<string> failures = [];
        for (var i = 0; i < 10; i++)
            failures.AddRange((await Verifier.ThroughEngine(engine.Port).RobloxAsync()).Where(c => !c.Ok).Select(c => $"{i}:{c.Id}={c.Detail}"));
        Expect.That(failures.Count == 0, string.Join(" | ", failures));
    }

    [Test(Network = true)] public static async Task HerIkiDnsSaglayicisi()
    {
        foreach (var p in (DohProvider[])[DohProvider.Cloudflare, DohProvider.Google])
        {
            using var dns = new DohResolver(p, true, new EngineStats());
            var a = await dns.ResolveAsync("discord.com");
            Expect.That(a.Length > 0 && a.All(x => !AddressPolicy.IsNonPublicAddress(x)), $"{p}");
        }
    }
}
