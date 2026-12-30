using System.Globalization;
using System.Text;

namespace Gecit.App;

/// <summary>
/// Yerel tanılama günlüğü: durum değişiklikleri, kontrol sonuçları ve hatalar. İleti içeriği ya da
/// hesap verisi yazılmaz; bilgisayardan dışarı gönderilmez.
/// </summary>
public sealed class AppLog(string directory)
{
    private const long MaxBytes = 512 * 1024;
    private readonly Lock _gate = new();

    public string Folder => directory;
    public string FilePath { get; } = Path.Combine(directory, "gecit.log");
    public string EnginePath { get; } = Path.Combine(directory, "motor.log");

    public void Write(string message)
    {
        var line = DateTime.Now.ToString("yyyy-MM-ddTHH:mm:sszzz", CultureInfo.InvariantCulture) + " " + message.ReplaceLineEndings(" ") + "\n";
        lock (_gate)
        {
            try
            {
                Directory.CreateDirectory(directory);
                if (new FileInfo(FilePath) is { Exists: true, Length: > MaxBytes }) File.Move(FilePath, FilePath + ".1", overwrite: true);
                File.AppendAllText(FilePath, line, Encoding.UTF8);
            }
            catch (Exception e) when (e is IOException or UnauthorizedAccessException) { /* günlük yazılamazsa uygulama çalışmaya devam eder */ }
        }
    }
}
