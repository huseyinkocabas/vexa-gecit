using System.ComponentModel;
using System.Text.Json;

namespace Gecit.Platform;

/// <summary>Bir bağlantının Geçit'ten önceki ayarı ve Geçit'in yazdığı adres.</summary>
public sealed record ProxySnapshot(string Connection, bool PacEnabled, bool AutoDetect, string? PacUrl, string AppliedUrl);

/// <summary>
/// Sistem PAC ayarını açar ve tam olarak kendi değişikliğini geri alır. Önceki değerler, sistem ayarı
/// değişmeden önce diske yazılır; uygulama ya da bilgisayar beklenmedik biçimde kapansa da geri alınabilir.
/// </summary>
public sealed class ProxyManager(ISystemProxy system, string journalPath)
{
    private readonly Lock _gate = new();

    public void Apply(int port)
    {
        lock (_gate)
        {
            var url = GecitInfo.PacUrl(port);
            var journal = ReadJournal();
            var connections = system.Connections();
            var pending = new List<string>();
            foreach (var connection in connections)
            {
                if (TryRead(connection) is not { } current) continue;
                var ours = current.PacEnabled && GecitInfo.IsOwnedPacUrl(current.PacUrl);
                // Ayar zaten bizimse ilk yedek korunur. Yedek kaybolmuşsa güvenli "önceki" değer: PAC kapalı.
                journal[connection] = !ours ? new(connection, current.PacEnabled, current.AutoDetect, current.PacUrl, url)
                    : journal.TryGetValue(connection, out var prior) ? prior with { AppliedUrl = url }
                    : new(connection, false, true, null, url);
                if (!ours || current.PacUrl != url || current.AutoDetect) pending.Add(connection);
            }
            WriteJournal(journal);
            // "Ayarları otomatik algıla" açıkken programlar önce ağda WPAD arar ve PAC'i geciktirir ya da
            // hiç kullanmaz; bu yüzden Geçit açıkken kapatılır ve Durdur'da eski hâline döner.
            foreach (var connection in pending) TryWrite(connection, new ProxyState(true, false, url));
            if (pending.Count > 0) system.NotifyChanged();
        }
    }

    /// <summary>Bizim yazdığımız ayarları geri alır; başkasının sonradan değiştirdiklerine dokunmaz.</summary>
    /// <param name="onlyPort">Verilirse yalnızca bu porta ait ayar geri alınır (sahipsiz kalan motor için).</param>
    /// <returns>Geri alınan bağlantı sayısı.</returns>
    public int Restore(int? onlyPort = null)
    {
        lock (_gate)
        {
            var journal = ReadJournal();
            var touched = 0;
            var remaining = false;
            foreach (var connection in system.Connections())
            {
                if (TryRead(connection) is not { } current) continue;
                if (!current.PacEnabled || !GecitInfo.IsOwnedPacUrl(current.PacUrl)) continue;
                if (onlyPort is { } port && current.PacUrl != GecitInfo.PacUrl(port)) { remaining = true; continue; }
                TryWrite(connection, journal.TryGetValue(connection, out var s)
                    ? new ProxyState(s.PacEnabled, s.AutoDetect, s.PacUrl)
                    : new ProxyState(false, true, null));
                touched++;
            }
            if (touched > 0) system.NotifyChanged();
            if (!remaining) File.Delete(journalPath);
            return touched;
        }
    }

    /// <summary>En az bir bağlantı Geçit'in PAC adresini mi gösteriyor?</summary>
    public bool IsActive(int? port = null) => system.Connections().Select(TryRead).OfType<ProxyState>()
        .Any(s => s.PacEnabled && (port is { } p ? s.PacUrl == GecitInfo.PacUrl(p) : GecitInfo.IsOwnedPacUrl(s.PacUrl)));

    // Boş ad yerel ağdır ve hatası gizlenmez. Silinmiş ya da bozuk bir VPN kaydı ise işin geri kalanını durdurmaz.
    private ProxyState? TryRead(string connection)
    {
        try { return system.Read(connection); }
        catch (Win32Exception) when (connection.Length > 0) { return null; }
    }

    private void TryWrite(string connection, ProxyState state)
    {
        try { system.Write(connection, state); }
        catch (Win32Exception) when (connection.Length > 0) { }
    }

    private Dictionary<string, ProxySnapshot> ReadJournal()
    {
        try
        {
            var list = JsonSerializer.Deserialize<List<ProxySnapshot>>(File.ReadAllBytes(journalPath)) ?? [];
            return list.ToDictionary(s => s.Connection);
        }
        catch (Exception e) when (e is IOException or UnauthorizedAccessException or JsonException or ArgumentException) { return []; }
    }

    private void WriteJournal(Dictionary<string, ProxySnapshot> journal)
    {
        Directory.CreateDirectory(Path.GetDirectoryName(journalPath)!);
        AtomicFile.Write(journalPath, JsonSerializer.SerializeToUtf8Bytes(journal.Values.ToList()));
    }
}

public static class AtomicFile
{
    /// <summary>Önce geçici dosyaya yazar, sonra yer değiştirir; yarım dosya kalmaz.</summary>
    public static void Write(string path, byte[] data)
    {
        var temporary = path + ".yeni";
        using (var f = new FileStream(temporary, FileMode.Create, FileAccess.Write))
        {
            f.Write(data);
            f.Flush(flushToDisk: true);
        }
        File.Move(temporary, path, overwrite: true);
    }
}
