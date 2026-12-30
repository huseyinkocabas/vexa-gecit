using System.Diagnostics;
using System.Globalization;
using System.Net;
using System.Net.Sockets;
using System.Text;

namespace Gecit.Engine;

/// <summary>
/// Kabul edilen tek bir istemci bağlantısı: istek başlığını okur, sonra ya yerel kaynağı sunar
/// ya da hedefe tünel açar.
/// </summary>
public sealed class ClientSession(Socket client, ProxyServer server)
{
    private const int MaxHead = 16 * 1024;
    /// <summary>İstek başlığı bu sürede tamamlanmazsa bağlantı kapanır (slowloris).</summary>
    private static readonly TimeSpan HeadTimeout = TimeSpan.FromSeconds(10);
    private static readonly TimeSpan ConnectTimeout = TimeSpan.FromSeconds(5);
    private static readonly TimeSpan FirstRecordTimeout = TimeSpan.FromSeconds(2);
    /// <summary>Bir yön kapandıktan sonra diğer yön için tanınan süre.</summary>
    private static readonly TimeSpan HalfCloseTimeout = TimeSpan.FromSeconds(60);

    private static int _nextId;
    private readonly int _id = Interlocked.Increment(ref _nextId);
    private readonly long _openedAt = Stopwatch.GetTimestamp();
    private Socket? _upstream;
    private string _target = "-";
    private string? _closeNote;
    private long _up, _down;
    private long _firstDownMs = -1;

    private long ElapsedMs => (long)Stopwatch.GetElapsedTime(_openedAt).TotalMilliseconds;
    private void Note(string reason) => _closeNote ??= reason;

    public async Task RunAsync()
    {
        server.Stats.Opened();
        try
        {
            client.NoDelay = true;
            if (await ReadHeadAsync().ConfigureAwait(false) is { } request)
                await HandleAsync(request.Head, request.Extra).ConfigureAwait(false);
        }
        catch (Exception e) when (e is SocketException or IOException or ObjectDisposedException or OperationCanceledException)
        {
            Note($"hata: {e.Message}");
        }
        catch (Exception e)
        {
            server.Stats.Failure(e.GetType().Name);
            Note($"beklenmeyen hata: {e.GetType().Name}");
        }
        finally
        {
            client.Dispose();
            _upstream?.Dispose();
            server.Stats.Closed();
            if (server.Log.Enabled)
            {
                var first = _firstDownMs >= 0 ? $"{_firstDownMs} ms" : "yok";
                server.Log.Info($"#{_id} kapandı {_target} süre={ElapsedMs} ms ↑{_up} ↓{_down} ilk-yanıt={first} neden={_closeNote ?? "tamam"}");
            }
        }
    }

    // ---- İstek başlığı ----

    private async Task<(string Head, byte[] Extra)?> ReadHeadAsync()
    {
        using var timeout = new CancellationTokenSource(HeadTimeout);
        var buffer = new byte[MaxHead];
        var length = 0;
        while (true)
        {
            var n = await client.ReceiveAsync(buffer.AsMemory(length), SocketFlags.None, timeout.Token).ConfigureAwait(false);
            if (n == 0) { Note("istemci başlıktan önce kapattı"); return null; }
            var searchFrom = Math.Max(0, length - 3);
            length += n;
            var end = buffer.AsSpan(searchFrom, length - searchFrom).IndexOf("\r\n\r\n"u8);
            if (end >= 0)
            {
                end += searchFrom;
                return (Encoding.UTF8.GetString(buffer, 0, end), buffer[(end + 4)..length]);
            }
            if (length == buffer.Length) { Note("istek başlığı çok büyük"); return null; }
        }
    }

    private async Task RespondAsync(int code, string type, byte[] body, string? extraHeader = null)
    {
        var reason = code switch
        {
            200 => "OK", 301 => "Moved Permanently", 400 => "Bad Request", 403 => "Forbidden",
            404 => "Not Found", 502 => "Bad Gateway", _ => "Error",
        };
        Note($"yerel yanıt {code}");
        var head = $"HTTP/1.1 {code} {reason}\r\nContent-Type: {type}\r\nContent-Length: {body.Length}\r\nCache-Control: no-store\r\n"
            + extraHeader + (code == 502 ? "Proxy-Connection: close\r\n" : "") + "Connection: close\r\n\r\n";
        byte[] response = [.. Encoding.UTF8.GetBytes(head), .. body];
        await SendAsync(client, response).ConfigureAwait(false);
        client.Shutdown(SocketShutdown.Send);
        // İstemcinin gönderdiği okunmamış veri varsa hemen kapatmak yanıtı da düşürür (RST); kısa süre boşaltılır.
        using var drain = new CancellationTokenSource(TimeSpan.FromMilliseconds(500));
        var sink = new byte[1024];
        try { while (await client.ReceiveAsync(sink.AsMemory(), SocketFlags.None, drain.Token).ConfigureAwait(false) > 0) { } }
        catch (Exception e) when (e is OperationCanceledException or SocketException) { }
    }

    private Task BadRequestAsync() => RespondAsync(400, "text/plain", []);

    private async Task HandleAsync(string head, byte[] rest)
    {
        var lines = head.Split("\r\n");
        var parts = lines[0].Split(' ', 3, StringSplitOptions.RemoveEmptyEntries);
        if (parts.Length != 3) { await BadRequestAsync().ConfigureAwait(false); return; }
        var (method, target) = (parts[0], parts[1]);

        if (method == "CONNECT")
        {
            if (SplitHostPort(target, 443) is not { } connect || !AddressPolicy.IsValidHostSyntax(connect.Host))
                await BadRequestAsync().ConfigureAwait(false);
            else
                await TunnelAsync(connect.Host, connect.Port, rest, connectReply: true).ConfigureAwait(false);
            return;
        }

        if (target.StartsWith('/')) { await LocalAsync(method, target, lines).ConfigureAwait(false); return; }

        // Mutlak biçimli düz HTTP isteği. Yol ve sorgu yüzde kodlu kalır: %0d%0a gibi diziler
        // çözülüp başlığa CR/LF olarak eklenemez.
        const string scheme = "http://";
        if (!target.StartsWith(scheme, StringComparison.OrdinalIgnoreCase)) { await BadRequestAsync().ConfigureAwait(false); return; }
        var remainder = target[scheme.Length..];
        var fragment = remainder.IndexOf('#');
        if (fragment >= 0) remainder = remainder[..fragment];
        var pathStart = remainder.IndexOfAny(['/', '?']);
        var authority = pathStart < 0 ? remainder : remainder[..pathStart];
        var originForm = pathStart < 0 ? "/" : remainder[pathStart..];
        if (originForm[0] == '?') originForm = "/" + originForm;
        if (SplitHostPort(authority, 80) is not { } origin || !AddressPolicy.IsValidHostSyntax(origin.Host)
            || originForm.Any(c => c is < '!' or > '~'))
        {
            await BadRequestAsync().ConfigureAwait(false);
            return;
        }
        if (server.RouteFor(origin.Host) == Route.Protected)
        {
            // Düz metin istek yerelde HTTPS'e yönlendirilir; Host başlığı süzülen hatta çıkmaz.
            await RespondAsync(301, "text/plain", [], $"Location: https://{origin.Host}{originForm}\r\n").ConfigureAwait(false);
            return;
        }
        // Tek istek, tek bağlantı: aynı bağlantıdan başka bir sunucuya ait ikinci istek gelirse yanlış yere gitmesin.
        var rewritten = new StringBuilder($"{method} {originForm} {parts[2]}\r\n");
        foreach (var line in lines.Skip(1))
        {
            if (line.Length == 0 || line.StartsWith("proxy-", StringComparison.OrdinalIgnoreCase)
                || line.StartsWith("connection:", StringComparison.OrdinalIgnoreCase)) continue;
            rewritten.Append(line).Append("\r\n");
        }
        rewritten.Append("Connection: close\r\n\r\n");
        await TunnelAsync(origin.Host, origin.Port, [.. Encoding.UTF8.GetBytes(rewritten.ToString()), .. rest], connectReply: false).ConfigureAwait(false);
    }

    /// <summary>Yerel kaynak: PAC (herkese açık) ya da kontrol uç noktaları (anahtar ister).</summary>
    private async Task LocalAsync(string method, string target, string[] lines)
    {
        string? Header(string name) => lines.Skip(1)
            .Where(l => l.StartsWith(name + ":", StringComparison.OrdinalIgnoreCase))
            .Select(l => l[(name.Length + 1)..].Trim()).LastOrDefault();

        // DNS yeniden bağlama saldırısı: başka bir ad üzerinden gelen tarayıcı isteklerine yanıt verme.
        if (Header("host") is { } host && !IsLoopbackHostHeader(host))
        {
            await RespondAsync(403, "text/plain", []).ConfigureAwait(false);
            return;
        }
        var split = target.Split('?', 2);
        if (method == "GET" && split[0] == GecitInfo.PacPath)
        {
            await RespondAsync(200, "application/x-ns-proxy-autoconfig", server.PacData).ConfigureAwait(false);
            return;
        }
        var query = new Dictionary<string, string>(StringComparer.Ordinal);
        if (split.Length == 2)
            foreach (var pair in split[1].Split('&'))
                if (pair.Split('=', 2) is [var key, var value]) query[key] = Uri.UnescapeDataString(value);
        var (code, type, body) = server.Control(split[0], query, Header("x-gecit-token"));
        await RespondAsync(code, type, body).ConfigureAwait(false);
    }

    private bool IsLoopbackHostHeader(string value) =>
        value.ToLowerInvariant() is var v && (v is "127.0.0.1" or "localhost"
            || v == $"127.0.0.1:{server.Config.Port}" || v == $"localhost:{server.Config.Port}");

    public static (string Host, int Port)? SplitHostPort(string s, int defaultPort)
    {
        if (s.StartsWith('['))
        {
            var close = s.IndexOf(']');
            if (close < 0) return null;
            var after = s[(close + 1)..];
            if (after.Length == 0) return (s[1..close], defaultPort);
            return after[0] == ':' && ParsePort(after[1..]) is { } p6 ? (s[1..close], p6) : null;
        }
        var parts = s.Split(':');
        if (parts.Length == 1) return (parts[0], defaultPort);
        return parts.Length == 2 && ParsePort(parts[1]) is { } port ? (parts[0], port) : null;

        static int? ParsePort(string text) =>
            ushort.TryParse(text, NumberStyles.None, CultureInfo.InvariantCulture, out var p) && p > 0 ? p : null;
    }

    // ---- Tünel ----

    private async Task TunnelAsync(string host, int port, byte[] initial, bool connectReply)
    {
        var route = server.RouteFor(host);
        var isProtected = route == Route.Protected;
        var strategy = server.StrategyFor(host);
        var anyHost = server.Config.AllowAnyHost;
        _target = $"{host}:{port}";
        server.Log.Info($"#{_id} istek {(connectReply ? "CONNECT" : "HTTP")} {_target} yol={route} yöntem={(isProtected ? strategy.Id() : "yok")}");

        if (route == Route.Denied && !anyHost)
        {
            server.Stats.Failure("kapsam dışı ad reddedildi");
            await RespondAsync(403, "text/plain", "Gecit yalnizca etkin hizmetlerin alan adlarini tasir.\n"u8.ToArray()).ConfigureAwait(false);
            return;
        }
        if (!anyHost && (port is not (443 or 80) || AddressPolicy.IsNonPublicAddress(host) || AddressPolicy.IsLoopbackName(host)))
        {
            server.Stats.Failure("izin verilmeyen hedef reddedildi");
            await RespondAsync(403, "text/plain", []).ConfigureAwait(false);
            return;
        }
        if (server.Config.NativeBridge) server.Stats.NativeRequest(RobloxStages.ForHost(host));

        IPAddress[] addresses;
        try { addresses = await ResolveAsync(host, route, anyHost).ConfigureAwait(false); }
        catch (Exception e) when (e is DnsFailureException or SocketException)
        {
            server.Log.Info($"#{_id} DNS hatası {host}: {e.Message}");
            server.Stats.Failure(e.Message);
            await RespondAsync(502, "text/plain; charset=utf-8", Encoding.UTF8.GetBytes(e.Message + "\n")).ConfigureAwait(false);
            return;
        }

        _upstream = await ConnectAsync(addresses, port).ConfigureAwait(false);
        if (_upstream is null)
        {
            server.Log.Info($"#{_id} hedefe ulaşılamadı {_target} ({addresses.Length} adres denendi)");
            server.Stats.Failure($"aşama={RobloxStages.ForHost(host)} hedefe ulaşılamadı");
            await RespondAsync(502, "text/plain", "upstream unreachable\n"u8.ToArray()).ConfigureAwait(false);
            return;
        }

        if (connectReply) await SendAsync(client, "HTTP/1.1 200 Connection Established\r\n\r\n"u8.ToArray()).ConfigureAwait(false);
        var down = PumpAsync(_upstream, client, isUp: false);
        var up = isProtected && connectReply
            ? FirstFlightThenPumpAsync(initial, strategy)
            : ForwardThenPumpAsync(initial);
        await RelayAsync(up, down).ConfigureAwait(false);
    }

    private async Task<IPAddress[]> ResolveAsync(string host, Route route, bool anyHost)
    {
        if (IPAddress.TryParse(host, out var literal)) return [literal];
        if (route == Route.SystemDirect && !anyHost)
            // Yerel adlar ya da Durdur'dan sonraki bütün Roblox istekleri olağan DNS'i kullanır.
            return await System.Net.Dns.GetHostAddressesAsync(host).ConfigureAwait(false);
        if (server.TestResolver is { } test) return [.. test(host).Select(IPAddress.Parse)];
        var resolved = (await server.Dns.ResolveAsync(host).ConfigureAwait(false)).Select(IPAddress.Parse);
        // Genel bir ad yerel ağa çözülürse aktarım yapılmaz.
        var result = resolved.Where(a => anyHost || !AddressPolicy.IsNonPublic(a)).ToArray();
        server.Log.Info($"#{_id} DoH {host} -> {string.Join<IPAddress>(",", result)}");
        return result;
    }

    private async Task<Socket?> ConnectAsync(IPAddress[] addresses, int port)
    {
        foreach (var address in addresses)
        {
            var started = Stopwatch.GetTimestamp();
            var socket = new Socket(address.AddressFamily, SocketType.Stream, ProtocolType.Tcp) { NoDelay = true };
            try
            {
                using var timeout = new CancellationTokenSource(ConnectTimeout);
                await socket.ConnectAsync(new IPEndPoint(address, port), timeout.Token).ConfigureAwait(false);
                server.Log.Info($"#{_id} bağlandı {address}:{port} {(long)Stopwatch.GetElapsedTime(started).TotalMilliseconds} ms");
                return socket;
            }
            catch (Exception e) when (e is SocketException or OperationCanceledException)
            {
                socket.Dispose();
                var reason = e is SocketException s ? s.SocketErrorCode.ToString() : "zaman aşımı";
                server.Log.Info($"#{_id} bağlanamadı {address}:{port} {(long)Stopwatch.GetElapsedTime(started).TotalMilliseconds} ms durum={reason}");
            }
        }
        return null;
    }

    /// <summary>
    /// İlk TLS kaydını tam olarak toplar, yöntemi bir kez uygular, sonra aradan çekilir. Kayıt 2 saniyede
    /// tamamlanmazsa eldeki veri olduğu gibi iletilir.
    /// </summary>
    private async Task FirstFlightThenPumpAsync(byte[] initial, Strategy strategy)
    {
        var pending = new List<byte>(initial);
        var deadline = Task.Delay(FirstRecordTimeout);
        var chunk = new byte[32 * 1024];
        while (true)
        {
            var bytes = pending.ToArray();
            var (state, length) = TlsClientHello.Inspect(bytes);
            if (state == HelloState.Complete)
            {
                await SendSplitAsync(bytes[..length], bytes[length..], strategy).ConfigureAwait(false);
                break;
            }
            if (state == HelloState.NotTls) { await SendUpAsync(bytes).ConfigureAwait(false); break; }

            // Okuma iptal edilmez: süre dolarsa bekleyen okuma olağan aktarımın parçası olarak tamamlanır.
            var read = client.ReceiveAsync(chunk.AsMemory(), SocketFlags.None).AsTask();
            if (await Task.WhenAny(read, deadline).ConfigureAwait(false) != read)
            {
                await SendUpAsync(bytes).ConfigureAwait(false);
                var late = await read.ConfigureAwait(false);
                if (late == 0) { FinishDirection(_upstream!, "istemci"); return; }
                await SendUpAsync(chunk[..late]).ConfigureAwait(false);
                break;
            }
            var n = await read.ConfigureAwait(false);
            if (n == 0)
            {
                Note("istemci ilk kayıttan önce kapattı");
                await SendUpAsync(bytes).ConfigureAwait(false);
                FinishDirection(_upstream!, "istemci");
                return;
            }
            pending.AddRange(chunk.AsSpan(0, n));
        }
        await PumpAsync(client, _upstream!, isUp: true).ConfigureAwait(false);
    }

    private async Task SendSplitAsync(byte[] record, byte[] tail, Strategy strategy)
    {
        if (TlsClientHello.SplitOffset(strategy, record) is not { } offset
            || TlsClientHello.SplitRecord(record, offset) is not var (first, second))
        {
            await SendUpAsync([.. record, .. tail]).ConfigureAwait(false);
            return;
        }
        server.Stats.Desynced();
        if (strategy == Strategy.TlsRecordSniTcp)
        {
            await SendUpAsync(first).ConfigureAwait(false);
            await Task.Delay(10).ConfigureAwait(false);
            await SendUpAsync([.. second, .. tail]).ConfigureAwait(false);
        }
        else await SendUpAsync([.. first, .. second, .. tail]).ConfigureAwait(false);
    }

    private async Task ForwardThenPumpAsync(byte[] initial)
    {
        await SendUpAsync(initial).ConfigureAwait(false);
        await PumpAsync(client, _upstream!, isUp: true).ConfigureAwait(false);
    }

    private async Task SendUpAsync(byte[] bytes)
    {
        if (bytes.Length == 0) return;
        await SendAsync(_upstream!, bytes).ConfigureAwait(false);
        Count(bytes.Length, isUp: true);
    }

    private static async Task SendAsync(Socket socket, ReadOnlyMemory<byte> bytes)
    {
        while (!bytes.IsEmpty) bytes = bytes[await socket.SendAsync(bytes, SocketFlags.None).ConfigureAwait(false)..];
    }

    /// <summary>Tek yönlü aktarım; bir sonraki okuma ancak yazma bitince yapılır.</summary>
    private async Task PumpAsync(Socket from, Socket to, bool isUp)
    {
        var buffer = new byte[64 * 1024];
        while (true)
        {
            var n = await from.ReceiveAsync(buffer.AsMemory(), SocketFlags.None).ConfigureAwait(false);
            if (n == 0) { FinishDirection(to, isUp ? "istemci" : "sunucu"); return; }
            if (!isUp && _firstDownMs < 0) _firstDownMs = ElapsedMs;
            await SendAsync(to, buffer.AsMemory(0, n)).ConfigureAwait(false);
            Count(n, isUp);
        }
    }

    private void Count(int n, bool isUp)
    {
        if (isUp) { _up += n; server.Stats.Up(n); }
        else { _down += n; server.Stats.Down(n); }
    }

    private void FinishDirection(Socket to, string side)
    {
        Note($"{side} kapattı");
        to.Shutdown(SocketShutdown.Send);
    }

    /// <summary>Bir yön hata verirse ikisi de kapanır; düzgün kapanırsa diğerine 60 sn tanınır.</summary>
    private async Task RelayAsync(Task up, Task down)
    {
        var first = await Task.WhenAny(up, down).ConfigureAwait(false);
        var second = first == up ? down : up;
        if (first.IsCompletedSuccessfully && await Task.WhenAny(second, Task.Delay(HalfCloseTimeout)).ConfigureAwait(false) != second)
            Note("yarı kapalı zaman aşımı");
        client.Dispose();
        _upstream!.Dispose();
        try { await Task.WhenAll(first, second).ConfigureAwait(false); }
        catch (Exception e) when (e is SocketException or IOException or ObjectDisposedException) { Note($"bağlantı koptu: {e.Message}"); }
    }
}
