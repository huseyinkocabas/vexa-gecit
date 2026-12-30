using Avalonia.Media;
using Gecit.App;

namespace Gecit.Arayuz;

/// <summary>Ana ekranın görünümleri.</summary>
internal enum Phase { Off, Connecting, Connected, Partial, Failed, Stopping }

internal sealed record RowStatus(string Text, IBrush Color, string? Help = null);

/// <summary>Durumun ekrandaki karşılığı: başlık, açıklama ve renkler. Ölçülenden fazlasını iddia etmez.</summary>
internal static class Gorunum
{
    extension(AppModel m)
    {
        public Phase Phase => m.State.Kind switch
        {
            StateKind.Off => Phase.Off,
            StateKind.Stopping => Phase.Stopping,
            StateKind.Failed => Phase.Failed,
            // Yeşil "Bağlı" için her etkin hizmetin kendi kontrolleri geçmiş olmalı.
            StateKind.Verified or StateKind.Partial => m.Report is { } r
                && (!m.Settings.DiscordEnabled || r.DiscordHealth == ServiceHealth.Reachable)
                && (!m.Settings.RobloxEnabled || r.RobloxHealth == ServiceHealth.Reachable) ? Phase.Connected : Phase.Partial,
            _ => Phase.Connecting,
        };

        public string StatusTitle => m.Phase switch
        {
            Phase.Off => "Kapalı",
            Phase.Connecting => "Bağlanıyor…",
            Phase.Connected => "Bağlı",
            Phase.Partial => "Kısmi erişim",
            Phase.Stopping => "Durduruluyor…",
            _ => m.FailureTitle,
        };

        private string FailureTitle =>
            m.Report is { } r && m.Settings.DiscordEnabled && r.DiscordRequested && r.DiscordHealth == ServiceHealth.Unreachable ? "Discord'a ulaşılamadı"
            : m.Report is { } q && m.Settings.RobloxEnabled && q.RobloxRequested && q.RobloxHealth == ServiceHealth.Unreachable ? "Roblox'a ulaşılamadı"
            : "Bağlantı kurulamadı";

        public string StatusDetail
        {
            get
            {
                switch (m.Phase)
                {
                    case Phase.Off: return m.HasService ? "Başlattığında seçili hizmetler açılır." : "En az bir hizmet seç.";
                    case Phase.Connecting: return m.Settings.DiscordEnabled ? "Discord bağlantısı deneniyor." : "Roblox bağlantısı deneniyor.";
                    case Phase.Connected:
                        var names = string.Join(" ve ", new[] { m.Settings.DiscordEnabled ? "Discord" : null, m.Settings.RobloxEnabled ? "Roblox" : null }.OfType<string>());
                        return $"{names} erişilebilir" + (m.ConnectedSince is { } since ? $" · {Duration(DateTime.Now - since)}" : "");
                    case Phase.Partial: return "Bazı kontroller geçmedi. Ayrıntılar Tanılama'da.";
                    case Phase.Stopping: return "Ağ ayarları geri alınıyor.";
                    default: return m.State.Reason ?? "Bilinmeyen hata.";
                }
            }
        }

        public RowStatus DiscordRow => m.Row(m.Settings.DiscordEnabled, false, m.Report is { DiscordRequested: true } r ? r.DiscordHealth : null, m.Report?.DiscordLatency,
            "Web, API, Gateway ve CDN doğrulandı. Sesli görüşme için Discord'u \"Aç\" ile başlat.");

        public RowStatus RobloxRow => m.Row(m.Settings.RobloxEnabled, m.Settings.DiscordEnabled, m.Report is { RobloxRequested: true } r ? r.RobloxHealth : null, m.Report?.RobloxLatency,
            "HTTPS erişimi ölçüldü. Giriş, oyuna katılma ve UDP oyun bağlantısı ayrıca denenmeli.");

        private RowStatus Row(bool enabled, bool second, ServiceHealth? health, int? latency, string help)
        {
            if (!enabled) return new("Kapalı", Palet.Secondary);
            switch (m.Phase)
            {
                case Phase.Off: return new("Başlayınca açılacak", Palet.Secondary);
                case Phase.Connecting: return second ? new("Sırada", Palet.Secondary) : new("Kontrol ediliyor…", Palet.Amber);
                case Phase.Stopping: return new("Kapatılıyor", Palet.Secondary);
            }
            return health switch
            {
                ServiceHealth.Reachable => new("Erişilebilir" + (latency is { } ms ? $" · {ms} ms" : ""), Palet.Green, help),
                ServiceHealth.Partial => new("Kısmi erişim", Palet.Amber, "Bazı kontroller geçmedi; ayrıntılar Tanılama'da."),
                ServiceHealth.Unreachable => new("Ulaşılamıyor", Palet.Red),
                _ => new("Doğrulanamadı", Palet.Red),
            };
        }
    }

    public static IBrush Tint(this Phase p) => p switch
    {
        Phase.Connecting or Phase.Partial => Palet.Amber,
        Phase.Connected => Palet.Green,
        Phase.Failed => Palet.Red,
        _ => Palet.RingIdle,
    };

    public static string ActionTitle(this Phase p) => p switch
    {
        Phase.Off => "Başlat",
        Phase.Connecting => "İptal",
        Phase.Stopping => "Bekle",
        Phase.Failed => "Kapat",
        _ => "Durdur",
    };

    public static string TrayIcon(this Phase p) => p switch
    {
        Phase.Connected => "tepsi-bagli",
        Phase.Partial or Phase.Connecting => "tepsi-kismi",
        Phase.Failed => "tepsi-hata",
        _ => "tepsi-kapali",
    };

    public static string Duration(TimeSpan t)
    {
        var minutes = Math.Max(0, (int)t.TotalMinutes);
        return minutes < 1 ? "az önce" : minutes < 60 ? $"{minutes} dk" : minutes % 60 == 0 ? $"{minutes / 60} sa" : $"{minutes / 60} sa {minutes % 60} dk";
    }

    public static string Bytes(long n) => n < 1000 ? $"{n} B" : n < 1_000_000 ? $"{n / 1000} KB"
        : n < 1_000_000_000 ? $"{n / 1e6:0.0} MB".Replace('.', ',') : $"{n / 1e9:0.00} GB".Replace('.', ',');
}
