using Avalonia.Media;

namespace Gecit.Arayuz;

/// <summary>Tasarımın renkleri. Fırçalar ortaktır; tema değişince yalnızca renkleri güncellenir.</summary>
internal static class Palet
{
    public static readonly SolidColorBrush Window = new(), Card = new(), CardStroke = new(), IconTile = new(), RingIdle = new(), RingFill = new(),
        Green = new(), Amber = new(), Red = new(), Primary = new(), Secondary = new(), Tertiary = new(), Accent = new(), Inverse = new();

    public static bool IsDark { get; private set; }
    public static event Action? Changed;

    public static void Apply(bool dark)
    {
        IsDark = dark;
        void Set(SolidColorBrush b, uint light, uint darkColor) => b.Color = Color.FromUInt32(dark ? darkColor : light);
        Set(Window, 0xFFF2F2F5, 0xFF1C1C1F);
        Set(Card, 0xFFFFFFFF, 0xFF26262A);
        Set(CardStroke, 0x14000000, 0x12FFFFFF);
        Set(IconTile, 0x0F000000, 0x14FFFFFF);
        Set(RingIdle, 0xFFC7C7CC, 0xFF4A4A4F);
        Set(RingFill, 0xFFE9E9EE, 0xFF2C2C30);
        // Açık temada yeşil, kart ve pencere zemininde 4,5:1 karşıtlığı tutacak kadar koyudur.
        Set(Green, 0xFF187A36, 0xFF32D35A);
        Set(Amber, 0xFF9A5B00, 0xFFFFB23F);
        Set(Red, 0xFFC92A20, 0xFFFF6A62);
        Set(Primary, 0xFF1D1D1F, 0xFFF2F2F5);
        Set(Secondary, 0xFF5F5F66, 0xFFA5A5AD);
        Set(Tertiary, 0xFF8A8A92, 0xFF77777F);
        Set(Accent, 0xFF0A62C9, 0xFF5AA9FF);
        Set(Inverse, 0xFFF2F2F5, 0xFF1C1C1F);
        Changed?.Invoke();
    }
}
