using System.Globalization;
using System.Text;

namespace Gecit.Engine;

/// <summary>Ayrıntılı motor kaydı. Varsayılan olarak kapalıdır; ileti içeriği hiçbir zaman yazılmaz.</summary>
public sealed class EngineLog : IDisposable
{
    /// <summary>Dosya bu boyutu geçerse baştan başlanır (tanılama kaydı, arşiv değil).</summary>
    private const long MaxFileBytes = 4 * 1024 * 1024;
    private readonly Lock _gate = new();
    private readonly FileStream? _file;

    public EngineLog(string? path = null)
    {
        if (path is null) return;
        try
        {
            Directory.CreateDirectory(Path.GetDirectoryName(path)!);
            _file = new FileStream(path, FileMode.Append, FileAccess.Write, FileShare.ReadWrite | FileShare.Delete);
        }
        catch (Exception e) when (e is IOException or UnauthorizedAccessException)
        {
            Warn($"kayıt dosyası açılamadı: {e.Message}");
        }
    }

    public bool Enabled => _file is not null;

    public void Info(string message)
    {
        if (_file is null) return;
        var line = Encoding.UTF8.GetBytes(DateTime.Now.ToString("HH:mm:ss.fff", CultureInfo.InvariantCulture) + " [motor] " + message + "\n");
        lock (_gate)
        {
            try
            {
                if (_file.Length > MaxFileBytes) _file.SetLength(0);
                _file.Write(line);
                _file.Flush();
            }
            catch (Exception e) when (e is IOException or ObjectDisposedException) { /* kayıt, bağlantıyı bozmasın */ }
        }
    }

    public static void Warn(string message)
    {
        try { Console.Error.WriteLine("[motor] UYARI: " + message); }
        catch (IOException) { /* sahip süreç kapandıysa boru kopuktur */ }
    }

    public void Dispose() => _file?.Dispose();
}
