using Avalonia;
using Avalonia.Controls;
using Avalonia.Controls.ApplicationLifetimes;
using Avalonia.Platform;
using Avalonia.Styling;
using Avalonia.Themes.Fluent;
using Avalonia.Threading;
using Gecit.App;
using static Gecit.Arayuz.Parca;

namespace Gecit.Arayuz;

/// <summary>Uygulama ömrü: pencere, bildirim alanı simgesi, çıkış ve çökme kaydı.</summary>
internal sealed class Uygulama : Application
{
    private IClassicDesktopStyleApplicationLifetime _desktop = null!;
    private AppModel _model = null!;
    private AnaPencere _window = null!;
    private TrayIcon? _tray;
    private bool _quitting;

    public override void Initialize()
    {
        Name = "Vexa Geçit";
        Styles.Add(new FluentTheme());
        Styles.Add(new Style(x => x.OfType(typeof(Button)).Class(":pointerover")) { Setters = { new Setter(Visual.OpacityProperty, 0.85) } });
        Styles.Add(new Style(x => x.OfType(typeof(Button)).Class(":pressed")) { Setters = { new Setter(Visual.OpacityProperty, 0.7) } });
        Styles.Add(new Style(x => x.Is<Button>().Class(":disabled")) { Setters = { new Setter(Visual.OpacityProperty, 0.45) } });
        ActualThemeVariantChanged += (_, _) => Palet.Apply(ActualThemeVariant == ThemeVariant.Dark);
        Palet.Apply(ActualThemeVariant == ThemeVariant.Dark);
    }

    public override void OnFrameworkInitializationCompleted()
    {
        base.OnFrameworkInitializationCompleted();
        if (ApplicationLifetime is not IClassicDesktopStyleApplicationLifetime desktop) return;
        _desktop = desktop;
        _desktop.ShutdownMode = ShutdownMode.OnExplicitShutdown;
#if DEBUG
        if (Program.PreviewFolder is { } folder)
        {
            Dispatcher.UIThread.Post(async () => { await Onizleme.RenderAsync(this, folder); _desktop.Shutdown(); });
            return;
        }
#endif
        var platform = Program.CreatePlatform();
        _model = new AppModel(platform, Environment.ProcessPath!);
        Dispatcher.UIThread.UnhandledException += (_, e) => { Program.WriteCrash(platform, e.Exception); e.Handled = true; };
        _window = new AnaPencere(_model, Quit);
        // Windows oturumu kapanırken beklenemez: yalnızca proxy ayarı hemen geri alınır.
        _desktop.ShutdownRequested += (_, _) => { if (!_quitting) _model.EmergencyRestore(); };
        CreateTray();
        Program.Instance?.Listen(() => Dispatcher.UIThread.Post(_window.Open));
        _window.Open();
#if DEBUG
        if (Program.DriveFolder is { } target) Dispatcher.UIThread.Post(async () =>
        {
            try { await Onizleme.DriveAsync(_window, _model, target); Console.WriteLine("deneme geçti"); }
            catch (Exception e) { Console.WriteLine($"deneme KALDI: {e}"); }
            Quit();
        });
#endif
    }

    private void CreateTray()
    {
        var open = new NativeMenuItem("Vexa Geçit'i aç");
        var toggle = new NativeMenuItem("Başlat");
        var quit = new NativeMenuItem("Çık");
        open.Click += (_, _) => _window.Open();
        toggle.Click += (_, _) => _model.Toggle();
        quit.Click += (_, _) => Quit();
        _tray = new TrayIcon { Menu = new NativeMenu { Items = { open, toggle, new NativeMenuItemSeparator(), quit } } };
        _tray.Clicked += (_, _) => _window.Open();
        TrayIcon.SetIcons(this, [_tray]);

        string? shown = null;
        void Update()
        {
            var phase = _model.Phase;
            toggle.Header = _model.State.IsActive ? "Durdur" : "Başlat";
            toggle.IsEnabled = phase != Phase.Stopping && _model.HasService;
            _tray.ToolTipText = $"Vexa Geçit: {_model.StatusTitle}";
            if (shown == phase.TrayIcon()) return;
            shown = phase.TrayIcon();
            _tray.Icon = new WindowIcon(AssetLoader.Open(AssetUri(shown + ".ico")));
        }
        Update();
        _model.Changed += Update;
    }

    private async void Quit()
    {
        if (_quitting) return;
        _quitting = true;
        if (await _model.ShutdownAsync())
        {
            _tray?.Dispose();
            _desktop.Shutdown();
            return;
        }
        // Ağ ayarları geri alınamadıysa çıkılmaz; hata ekranı onarma yolunu gösterir.
        _quitting = false;
        _window.Home();
        _window.Open();
    }
}
