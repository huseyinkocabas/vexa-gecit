using Avalonia;
using Avalonia.Animation;
using Avalonia.Automation;
using Avalonia.Controls;
using Avalonia.Controls.Presenters;
using Avalonia.Controls.Primitives;
using Avalonia.Controls.Shapes;
using Avalonia.Controls.Templates;
using Avalonia.Layout;
using Avalonia.Media;
using Avalonia.Media.Imaging;
using Avalonia.Platform;
using Avalonia.Styling;

namespace Gecit.Arayuz;

/// <summary>24x24 çizgi simgeler (bu proje için çizildi).</summary>
internal static class Simge
{
    public const string Gear = "M12 9a3 3 0 1 0 0 6a3 3 0 1 0 0-6 M12 2.8v2.7 M12 18.5v2.7 M2.8 12h2.7 M18.5 12h2.7 M5.5 5.5l1.9 1.9 M16.6 16.6l1.9 1.9 M18.5 5.5l-1.9 1.9 M7.4 16.6l-1.9 1.9 M12 5.5a6.5 6.5 0 1 0 0 13a6.5 6.5 0 1 0 0-13",
        Power = "M12 3v9 M7.2 6.2a8 8 0 1 0 9.6 0",
        Chat = "M4 5h16v11h-9l-4.5 4v-4H4z M8.5 10.5h.01 M12 10.5h.01 M15.5 10.5h.01",
        Gamepad = "M7.5 7h9a5 5 0 0 1 5 5.2l-.3 3.3a2.4 2.4 0 0 1-4.3 1.2L15.3 14.500H8.700l-1.600 2.200a2.400 2.400 0 0 1-4.300-1.200l-.300-3.300A5 5 0 0 1 7.500 7z M8 9.500v3 M6.500 11h3 M15.500 11h.01 M17.500 11h.01",
        Right = "M9 5l7 7l-7 7", Left = "M15 5l-7 7l7 7",
        Refresh = "M19.500 12a7.500 7.500 0 1 1-2.200-5.300L20 9.300 M20 4.500v4.800h-4.800",
        Info = "M12 3a9 9 0 1 0 0 18a9 9 0 1 0 0-18 M12 11v5.500 M12 7.700h.01",
        Globe = "M12 3a9 9 0 1 0 0 18a9 9 0 1 0 0-18 M3 12h18 M12 3c5 5.500 5 12.500 0 18 M12 3c-5 5.500-5 12.500 0 18",
        Monitor = "M3 4.500h18v12H3z M8.500 20.500h7 M12 16.500v4",
        Mic = "M12 3a3 3 0 0 1 3 3v5a3 3 0 0 1-6 0V6a3 3 0 0 1 3-3z M6 11a6 6 0 0 0 12 0 M12 17v4",
        Arrows = "M4 8.500h15 M15.500 5l3.500 3.500L15.500 12 M20 15.500H5 M8.500 12L5 15.500L8.500 19",
        Wrench = "M14.500 6.500a4.500 4.500 0 0 1 5.700-1.300l-3 3l1.600 1.600l3-3a4.500 4.500 0 0 1-6.300 5.700L8.500 19.500a2.100 2.100 0 0 1-3-3l7-7a4.500 4.500 0 0 1 2-3z",
        Check = "M4.500 12.500l5 5l10-11", Cross = "M6 6l12 12 M18 6l-12 12", Minus = "M6 12h12",
        Radar = "M12 12h.01 M8.500 8.500a5 5 0 0 0 0 7 M15.500 8.500a5 5 0 0 1 0 7 M5.500 5.500a9.200 9.200 0 0 0 0 13 M18.500 5.500a9.200 9.200 0 0 1 0 13",
        Shield = "M12 3l7.500 3v5.500c0 4.700-3 8-7.500 9.500c-4.500-1.500-7.500-4.800-7.500-9.500V6z",
        Sliders = "M4 7h9 M17 7h3 M15 4.500v5 M4 12h3 M11 12h9 M9 9.500v5 M4 17h9 M17 17h3 M15 14.500v5",
        Download = "M12 3.500v11 M7.500 10.500l4.500 4.500l4.500-4.500 M4.500 20h15",
        Lock = "M6 11h12v9H6z M8.500 11V8a3.500 3.500 0 0 1 7 0v3",
        Warning = "M12 4L2.800 19.500h18.400z M12 10v4.500 M12 17h.01",
        File = "M6 3h8l4.500 4.500V21H6z M14 3v5h4.500 M9 13h6 M9 16.500h6";

    public static Control Draw(string data, double size, IBrush brush, double thickness = 2) => new Viewbox
    {
        Width = size, Height = size,
        Child = new Canvas
        {
            Width = 24, Height = 24,
            Children =
            {
                new Avalonia.Controls.Shapes.Path
                {
                    Data = Geometry.Parse(data), Stroke = brush, StrokeThickness = thickness,
                    StrokeLineCap = PenLineCap.Round, StrokeJoin = PenLineJoin.Round,
                },
            },
        },
    };
}

/// <summary>Zeminsiz, kendi içeriğini gösteren düğme. Odak çerçevesi ve klavye temadan gelir.</summary>
internal sealed class Dugme : Button
{
    protected override Type StyleKeyOverride => typeof(Button);

    public Dugme()
    {
        Padding = default;
        MinHeight = MinWidth = 0;
        Template = new FuncControlTemplate<Button>((b, _) => new ContentPresenter
        {
            Name = "icerik",
            [!ContentPresenter.ContentProperty] = b[!ContentProperty],
            [!ContentPresenter.PaddingProperty] = b[!PaddingProperty],
            [!ContentPresenter.BackgroundProperty] = b[!BackgroundProperty],
            [!ContentPresenter.CornerRadiusProperty] = b[!CornerRadiusProperty],
            [!ContentPresenter.HorizontalContentAlignmentProperty] = b[!HorizontalContentAlignmentProperty],
            [!ContentPresenter.VerticalContentAlignmentProperty] = b[!VerticalContentAlignmentProperty],
        });
        Background = Brushes.Transparent;
    }
}

/// <summary>Tasarımdaki yeşil anahtar; ekran okuyucuya açma/kapama düğmesi olarak görünür.</summary>
internal sealed class Anahtar : ToggleButton
{
    private readonly Border _track;
    private readonly Ellipse _knob;
    protected override Type StyleKeyOverride => typeof(ToggleButton);

    public Anahtar(string name, double width = 38, double height = 22)
    {
        AutomationProperties.SetName(this, name);
        MinHeight = MinWidth = 0;
        _knob = new Ellipse { Width = height - 4, Height = height - 4, Fill = Brushes.White, Margin = new Thickness(2) };
        _track = new Border { Width = width, Height = height, CornerRadius = new CornerRadius(height / 2), Child = _knob };
        Template = new FuncControlTemplate<ToggleButton>((_, _) => _track);
        VerticalAlignment = VerticalAlignment.Center;
        Refresh();
    }

    protected override void OnPropertyChanged(AvaloniaPropertyChangedEventArgs change)
    {
        base.OnPropertyChanged(change);
        if (change.Property == IsCheckedProperty && _track is not null) Refresh();
    }

    private void Refresh()
    {
        _track.Background = IsChecked == true ? Palet.Green : Palet.RingIdle;
        _knob.HorizontalAlignment = IsChecked == true ? HorizontalAlignment.Right : HorizontalAlignment.Left;
    }
}

/// <summary>Bağlanırken halkanın üzerinde dönen yay.</summary>
internal sealed class DonenYay : Panel
{
    private CancellationTokenSource? _animation;

    public DonenYay(double size, IBrush brush, double thickness)
    {
        Width = Height = size;
        Children.Add(new Arc { StartAngle = 0, SweepAngle = 108, Stroke = brush, StrokeThickness = thickness, StrokeLineCap = PenLineCap.Round });
        RenderTransform = new RotateTransform();
    }

    protected override void OnAttachedToVisualTree(VisualTreeAttachmentEventArgs e)
    {
        base.OnAttachedToVisualTree(e);
        _animation = new CancellationTokenSource();
        var spin = new Animation
        {
            Duration = TimeSpan.FromSeconds(1.3), IterationCount = IterationCount.Infinite,
            Children =
            {
                new KeyFrame { Cue = new Cue(0), Setters = { new Setter(RotateTransform.AngleProperty, 0d) } },
                new KeyFrame { Cue = new Cue(1), Setters = { new Setter(RotateTransform.AngleProperty, 360d) } },
            },
        };
        _ = spin.RunAsync(this, _animation.Token);
    }

    protected override void OnDetachedFromVisualTree(VisualTreeAttachmentEventArgs e)
    {
        _animation?.Cancel();
        base.OnDetachedFromVisualTree(e);
    }
}

/// <summary>Durum değiştikçe kendini yenileyen ekran.</summary>
internal abstract class Ekran : UserControl
{
    private readonly List<Action> _updates = [];

    /// <summary>Hemen çalışır, sonra her durum değişiminde yeniden çalışır.</summary>
    protected void Live(Action update)
    {
        _updates.Add(update);
        update();
    }

    /// <summary>İçerik yalnızca gösterdiği değerler (key) değişince yeniden kurulur; odak ve kaydırma korunur.</summary>
    protected Control Dynamic(Func<string> key, Func<Control?> build)
    {
        var host = new Decorator();
        string? last = null;
        Live(() =>
        {
            var now = key();
            if (now == last) return;
            last = now;
            host.Child = build();
            host.IsVisible = host.Child is not null;
        });
        return host;
    }

    public void Refresh() { foreach (var update in _updates.ToArray()) update(); }

    /// <summary>Esc tuşu.</summary>
    public virtual bool GoBack() => false;
}

/// <summary>Ekranların ortak yapı taşları.</summary>
internal static class Parca
{
    public static TextBlock Text(string text, double size = 13, IBrush? color = null, FontWeight weight = FontWeight.Normal, bool wrap = false) => new()
    {
        Text = text, FontSize = size, Foreground = color ?? Palet.Primary, FontWeight = weight,
        // Sabit satır yüksekliği: yerleşim yazı tipine göre oynamaz, "İ"nin noktası kesilmez.
        LineHeight = Math.Ceiling(size * 1.36),
        TextWrapping = wrap ? TextWrapping.Wrap : TextWrapping.NoWrap,
        TextTrimming = wrap ? TextTrimming.None : TextTrimming.CharacterEllipsis,
        VerticalAlignment = VerticalAlignment.Center,
    };

    public static T Tip<T>(this T control, string? help) where T : Control
    {
        ToolTip.SetTip(control, string.IsNullOrEmpty(help) ? null : help);
        return control;
    }

    /// <summary>Hap biçimli düğme.</summary>
    public static Dugme Pill(string title, Action click, bool prominent = false, bool compact = false, string? icon = null, bool stretch = false)
    {
        var color = prominent ? Palet.Inverse : Palet.Primary;
        var row = new StackPanel { Orientation = Orientation.Horizontal, Spacing = 6 };
        if (icon is not null) row.Children.Add(Simge.Draw(icon, 14, color));
        row.Children.Add(Text(title, compact ? 12 : 13, color, FontWeight.SemiBold));
        var button = new Dugme
        {
            Content = row, Height = compact ? 26 : 32, Padding = new Thickness(compact ? 10 : 14, 0), CornerRadius = new CornerRadius(compact ? 7 : 8),
            Background = prominent ? Palet.Primary : Palet.IconTile, VerticalAlignment = VerticalAlignment.Center,
            HorizontalAlignment = stretch ? HorizontalAlignment.Stretch : HorizontalAlignment.Center,
            HorizontalContentAlignment = HorizontalAlignment.Center, VerticalContentAlignment = VerticalAlignment.Center,
        };
        AutomationProperties.SetName(button, title);
        button.Click += (_, _) => click();
        return button;
    }

    public static TextBlock Centered(TextBlock t) { t.HorizontalAlignment = HorizontalAlignment.Center; return t; }

    private static TextBlock Heading(string title)
    {
        var t = Text(title, 11, Palet.Secondary, FontWeight.SemiBold);
        t.Margin = new Thickness(4, 0);
        return t;
    }

    public static Control Header(string title, Action back)
    {
        var button = new Dugme
        {
            Content = new StackPanel
            {
                Orientation = Orientation.Horizontal, Spacing = 3,
                Children = { Simge.Draw(Simge.Left, 14, Palet.Accent, 2.5), Text("Geri", 14, Palet.Accent) },
            },
            Padding = new Thickness(6, 4), HorizontalAlignment = HorizontalAlignment.Left, VerticalAlignment = VerticalAlignment.Center,
        };
        AutomationProperties.SetName(button, "Geri");
        button.Click += (_, _) => back();
        return new Panel
        {
            Height = 48, Margin = new Thickness(14, 0),
            Children = { Centered(Text(title, 15, weight: FontWeight.SemiBold)), button },
        };
    }

    /// <summary>İkinci katman ekranı: başlık ve kaydırılan içerik.</summary>
    public static Control Page(string title, Action back, StackPanel content)
    {
        content.Spacing = 14;
        content.Margin = new Thickness(20, 2, 20, 16);
        var header = Header(title, back);
        DockPanel.SetDock(header, Dock.Top);
        return new DockPanel { Children = { header, new ScrollViewer { Content = content, HorizontalScrollBarVisibility = ScrollBarVisibility.Disabled } } };
    }

    public static Border Card(Control content, double radius = 10) => new()
    {
        Child = content, Background = Palet.Card, BorderBrush = Palet.CardStroke, BorderThickness = new Thickness(1), CornerRadius = new CornerRadius(radius), ClipToBounds = true,
    };

    /// <summary>Başlıklar elle büyük yazılır: otomatik büyütme "Discord"u "DİSCORD" yapabilir.</summary>
    public static StackPanel Group(string title, string? footnote, params Control?[] rows)
    {
        var list = new StackPanel();
        foreach (var row in rows.OfType<Control>())
        {
            if (list.Children.Count > 0) list.Children.Add(Divider(12));
            list.Children.Add(row);
        }
        var panel = new StackPanel { Spacing = 6, Children = { Heading(title), Card(list) } };
        if (footnote is not null) panel.Children.Add(Footnote(footnote));
        return panel;
    }

    public static Control Divider(double left) => new Border { Height = 1, Background = Palet.CardStroke, Margin = new Thickness(left, 0, 0, 0) };

    public static Control Footnote(string text, string? icon = null)
    {
        var block = Text(text, 11, Palet.Secondary, wrap: true);
        if (icon is null) { block.Margin = new Thickness(4, 0); return block; }
        var picture = Simge.Draw(icon, 13, Palet.Secondary);
        picture.VerticalAlignment = VerticalAlignment.Top;
        picture.Margin = new Thickness(0, 1, 6, 0);
        DockPanel.SetDock(picture, Dock.Left);
        return new DockPanel { Margin = new Thickness(4, 0), Children = { picture, block } };
    }

    public static Control Row(Control leading, Control? trailing = null)
    {
        var panel = new DockPanel { MinHeight = 34, Margin = new Thickness(12, 0), Background = Brushes.Transparent };
        if (trailing is not null)
        {
            trailing.Margin = new Thickness(8, 4, 0, 4);
            DockPanel.SetDock(trailing, Dock.Right);
            panel.Children.Add(trailing);
        }
        leading.VerticalAlignment = VerticalAlignment.Center;
        panel.Children.Add(leading);
        return panel;
    }

    /// <summary>good: true yeşil, false kırmızı, null nötr.</summary>
    public static Control ValueRow(string title, string value, bool? good = null, string? help = null, string? icon = null) => Row(
        icon is null ? Text(title) : IconText(icon, title),
        Text(value, 12, good switch { true => Palet.Green, false => Palet.Red, _ => Palet.Secondary })).Tip(help);

    public static Control IconText(string icon, string title, IBrush? color = null, IBrush? iconColor = null) => new StackPanel
    {
        Orientation = Orientation.Horizontal, Spacing = 10,
        Children = { Simge.Draw(icon, 15, iconColor ?? color ?? Palet.Secondary), Text(title, 13, color) },
    };

    /// <summary>Tamamı tıklanan satır; sağında ok vardır.</summary>
    public static Dugme LinkRow(Control leading, Action click, string name)
    {
        var button = new Dugme { Content = Row(leading, Simge.Draw(Simge.Right, 12, Palet.Tertiary, 2.5)), HorizontalAlignment = HorizontalAlignment.Stretch, HorizontalContentAlignment = HorizontalAlignment.Stretch };
        AutomationProperties.SetName(button, name);
        button.Click += (_, _) => click();
        return button;
    }

    public static Control SwitchRow(string title, Anahtar toggle) => Row(Text(title), toggle);

    public static ComboBox Picker(string name, IReadOnlyList<string> titles, int selected, Action<int> changed)
    {
        var box = new ComboBox { ItemsSource = titles, SelectedIndex = selected, FontSize = 12, MinHeight = 26, Padding = new Thickness(8, 2), VerticalAlignment = VerticalAlignment.Center,
            Background = Palet.IconTile, BorderThickness = default, CornerRadius = new CornerRadius(7), Foreground = Palet.Primary };
        AutomationProperties.SetName(box, name);
        box.SelectionChanged += (_, _) => { if (box.SelectedIndex >= 0) changed(box.SelectedIndex); };
        return box;
    }

    public static Bitmap Asset(string name) => new(AssetLoader.Open(AssetUri(name)));
    public static Uri AssetUri(string name) => new($"avares://VexaGecit/Varliklar/{name}");
}
