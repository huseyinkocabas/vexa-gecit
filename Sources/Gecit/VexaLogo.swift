import AppKit
import SwiftUI
import GecitCore

/// Vexa Media imzası: koyu temada beyaz, açık temada siyah logo. Dosyalar paketin
/// Resources klasöründedir (`vexa-logo-beyaz`, `vexa-logo-siyah`; pdf, svg veya png).
/// Dosya bulunamazsa hiçbir şey çizilmez.
struct VexaLogo: View {
    /// Hüseyin'in düzenleyicide kaydettiği değerler (12 Aralık 2026): 24 pt, %75.
    var height: CGFloat = 24
    var opacity: Double = 0.75
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        if let image = Self.image(dark: scheme == .dark) {
            Image(nsImage: image)
                .resizable()
                .interpolation(.high)
                .aspectRatio(contentMode: .fit)
                .frame(height: height)
                .opacity(opacity)
                .accessibilityLabel("Vexa Media")
                .help("Geçit \(Gecit.appVersion) · Vexa Media")
        }
    }

    @MainActor private static var cache: [Bool: NSImage] = [:]

    @MainActor static func image(dark: Bool) -> NSImage? {
        if let cached = cache[dark] { return cached }
        let name = dark ? "vexa-logo-beyaz" : "vexa-logo-siyah"
        for ext in ["pdf", "svg", "png"] {
            if let url = url(name, ext), let image = NSImage(contentsOf: url) {
                cache[dark] = image
                return image
            }
        }
        return nil
    }

    private static func url(_ name: String, _ ext: String) -> URL? {
        if let url = Bundle.main.url(forResource: name, withExtension: ext) { return url }
        #if DEBUG
        // Geliştirme derlemesi paket dışında çalışır: dosyayı depodan oku.
        let repo = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        let file = repo.appendingPathComponent("Packaging/Marka/\(name).\(ext)")
        if FileManager.default.fileExists(atPath: file.path) { return file }
        #endif
        return nil
    }
}

/// Sağ alt köşedeki küçük sürüm yazısı (ana pencere).
struct VersionLabel: View {
    var body: some View {
        Text("v\(Gecit.appVersion)")
            .font(.system(size: 10.5))
            .foregroundStyle(.tertiary)
    }
}
