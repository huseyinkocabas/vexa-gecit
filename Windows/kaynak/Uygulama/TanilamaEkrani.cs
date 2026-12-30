using Avalonia.Controls;
using Gecit.App;
using static Gecit.Arayuz.Parca;

namespace Gecit.Arayuz;

/// <summary>Ölçümler, kapsam ve sorun giderme. Ana ekrandaki teknik ayrıntılar burada.</summary>
internal sealed class TanilamaEkrani : Ekran
{
    private readonly AppModel _m;
    private readonly AnaPencere _window;

    public TanilamaEkrani(AppModel model, AnaPencere window)
    {
        (_m, _window) = (model, window);
        bool Discord() => _m.Settings.DiscordEnabled;
        bool Roblox() => _m.Settings.RobloxEnabled;
        string ReportKey() => $"{_m.Report?.Date.Ticks}";

        var test = Pill("Testi yeniden çalıştır", _m.TestNow, icon: Simge.Refresh, stretch: true);
        ToolTip.SetShowOnDisabled(test, true);
        Live(() =>
        {
            test.IsEnabled = _m.State.IsSettled && _m.CurrentOperation is null;
            test.Tip(_m.State.IsActive ? "Etkin hizmetlerin erişimini yeniden ölçer." : "Test için önce bağlantıyı başlat.");
        });

        var repair = LinkRow(IconText(Simge.Wrench, "Ağ ayarlarını onar", Palet.Red), Repair, "Ağ ayarlarını onar");
        Live(() => repair.IsEnabled = _m.CurrentOperation is null && !_m.State.IsBusy);
        var export = LinkRow(IconText(Simge.File, "Tanılama dosyasını kaydet"), () => _ = _m.ExportDiagnosticsAsync(), "Tanılama dosyasını kaydet");
        Live(() => export.IsEnabled = !_m.Exporting);

        Content = Page("Tanılama", () => GoBack(), new StackPanel
        {
            Children =
            {
                Dynamic(() => $"{Discord()}{ReportKey()}", () => !Discord() ? null : Group("DISCORD ERİŞİMİ",
                    (_m.Report is { } r ? $"Son test {r.Date:HH\\:mm}. " : "") + "Uygulama oturumu ve sesli görüşme ayrıca denenmeli.", CheckRows(Checks.Discord))),
                Dynamic(() => $"{Roblox()}{ReportKey()}", () => !Roblox() ? null : Group("ROBLOX ERİŞİMİ",
                    "Giriş, oyuna katılma ve UDP oyun bağlantısı bu testle doğrulanamaz; gerçek uygulamada denenmeli.", CheckRows(Checks.Roblox))),
                Dynamic(() => $"{Roblox()}{_m.Roblox.StateTitle}{RobloxFootnote()}", () => !Roblox() ? null
                    : Group("ROBLOX UYGULAMASI", RobloxFootnote(), ValueRow("Durum", _m.Roblox.StateTitle))),
                test,
                Dynamic(() => $"{Discord()}{Roblox()}", () => Group("KAPSAM", null,
                    ValueRow("Tarayıcı", _m.HasService ? "Yönlendirilir" : "Kapalı", icon: Simge.Globe, help: "Chrome, Edge ve Windows'un proxy ayarını kullanan tarayıcılar. Firefox'ta \"Sistem proxy ayarlarını kullan\" seçili olmalı."),
                    ValueRow("Discord masaüstü", Discord() ? "Sistem proxy'si" : "Kapalı", icon: Simge.Monitor, help: "Sesli görüşme için Discord'u ana ekrandaki \"Aç\" düğmesiyle başlat."),
                    ValueRow("Ses ve görüntü", Discord() ? "UDP doğrudan" : "Kapalı", icon: Simge.Mic, help: "Ses sunucusunun adresi motor üzerinden alınır; ses akışı (UDP) doğrudan gider."),
                    Roblox() ? ValueRow("Roblox uygulaması", "Vexa Geçit ile açılınca", icon: Simge.Gamepad, help: "Tarayıcıdaki \"Oyna\" düğmesi Roblox'u Vexa Geçit olmadan açar.") : null,
                    ValueRow("Diğer siteler", "Doğrudan", icon: Simge.Arrows))),
                Group("SORUN GİDERME", "Tanılama dosyası durum özetini ve günlükleri Masaüstü'ne kaydeder; bir yere gönderilmez. Onarma, uygulamadan önce onay ister.", export, repair),
                Dynamic(() => _m.Note ?? "", () => _m.Note is { } note ? Footnote(note, Simge.Info) : null),
            },
        });
    }

    public override bool GoBack() { _window.Home(); return true; }

    private void Repair() => _window.Confirm("Ağ ayarları onarılsın mı?",
        _m.State.IsActive ? "Önce bağlantı kapatılır ve Vexa Geçit'in proxy ayarı geri alınır."
            : "Vexa Geçit'ten kalmış proxy ayarı geri alınır. Başka ayarlara dokunulmaz.", "Onar", _m.Repair, destructive: true);

    private Control[] CheckRows(CheckId[] ids) => [.. ids.Select(id =>
    {
        var result = _m.Report?.Result(id);
        var icon = result is null ? Simge.Draw(Simge.Minus, 13, Palet.Tertiary, 3)
            : result.Ok ? Simge.Draw(Simge.Check, 13, Palet.Green, 3) : Simge.Draw(Simge.Cross, 13, Palet.Red, 3);
        var leading = new StackPanel { Orientation = Avalonia.Layout.Orientation.Horizontal, Spacing = 10, Children = { icon, Text(id.ShortTitle()) } };
        var trailing = result is null ? Text("—", 12, Palet.Tertiary)
            : result.Ok ? Text(result.Milliseconds is { } ms ? $"{ms} ms" : "", 12, Palet.Secondary) : Text("Geçmedi", 12, Palet.Red);
        return Row(leading, trailing).Tip(result is null ? $"{id.Title()}: henüz test edilmedi" : result.Ok ? id.Title() : $"{id.Title()}: {result.Detail}");
    })];

    private string RobloxFootnote()
    {
        List<string> parts = [];
        if (_m.Roblox.Message is { } message) parts.Add(message);
        if (_m.Roblox.Diagnostics.LastOrDefault(d => d.IsFailure) is { } error)
            parts.Add($"{(_m.Roblox.Historical ? "Önceki günlük" : "Uygulama günlüğü")}: {error.Stage.Title()}. {error.Cause.Explanation()}" + (error.Code is { } c ? $" (kod {c})" : ""));
        parts.Add("Durdur veya çıkış Roblox'u kapatmaz; yeni bağlantılar normal ağ yoluna döner.");
        return string.Join('\n', parts);
    }
}
