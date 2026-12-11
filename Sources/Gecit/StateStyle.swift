import AppKit
import SwiftUI
import GecitAppCore

// MARK: Renkler

/// Tasarımın renkleri. Koyu mod tasarımdaki değerlerdir; açık mod aynı tonların okunur karşılığıdır.
enum Palette {
    static let window = adaptive(light: 0xF2F2F5, dark: 0x1C1C1F)
    static let card = adaptive(light: 0xFFFFFF, dark: 0x26262A)
    static let cardStroke = adaptive(light: 0x000000, dark: 0xFFFFFF, lightAlpha: 0.08, darkAlpha: 0.07)
    static let iconTile = adaptive(light: 0x000000, dark: 0xFFFFFF, lightAlpha: 0.06, darkAlpha: 0.08)
    /// Panel sekme denetiminde seçili sekmenin zemini.
    static let segmentOn = adaptive(light: 0xFFFFFF, dark: 0xFFFFFF, lightAlpha: 1, darkAlpha: 0.14)
    static let ringIdle = adaptive(light: 0xC7C7CC, dark: 0x4A4A4F)
    static let ringFill = adaptive(light: 0xE9E9EE, dark: 0x2C2C30)
    static let green = adaptive(light: 0x1F9D45, dark: 0x32D35A)
    static let amber = adaptive(light: 0xB86E00, dark: 0xFFB23F)
    static let red = adaptive(light: 0xD93025, dark: 0xFF5A52)

    private static func adaptive(light: UInt32, dark: UInt32, lightAlpha: CGFloat = 1, darkAlpha: CGFloat = 1) -> Color {
        Color(nsColor: NSColor(name: nil) { appearance in
            let isDark = appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
            return rgb(isDark ? dark : light, alpha: isDark ? darkAlpha : lightAlpha)
        })
    }

    private static func rgb(_ hex: UInt32, alpha: CGFloat) -> NSColor {
        NSColor(srgbRed: CGFloat((hex >> 16) & 0xFF) / 255, green: CGFloat((hex >> 8) & 0xFF) / 255,
                blue: CGFloat(hex & 0xFF) / 255, alpha: alpha)
    }
}

// MARK: Ana ekranın durumu

/// Ana ekranın beş görünümü (tasarım: Kapalı, Bağlanıyor, Bağlı, Hata) ve iki ara durum.
enum Phase: Equatable {
    case off, connecting, connected, partial, failed, stopping

    var tint: Color {
        switch self {
        case .off, .stopping: Palette.ringIdle
        case .connecting, .partial: Palette.amber
        case .connected: Palette.green
        case .failed: Palette.red
        }
    }

    /// Halkanın içindeki düğme yazısı.
    var actionTitle: String {
        switch self {
        case .off: "Başlat"
        case .connecting: "İptal"
        case .connected, .partial, .failed: "Durdur"
        case .stopping: "Bekleyin"
        }
    }
}

/// Bir hizmet satırının alt yazısı ve rengi.
struct RowStatus: Equatable {
    var text: String
    var color: Color
    var help: String? = nil
}

@MainActor
extension AppModel {
    var phase: Phase {
        switch state {
        case .off: .off
        case .installingHelper, .starting, .engineRunning, .verifying: .connecting
        case .stopping: .stopping
        case .failed: .failed
        case .verified, .partial: allServicesReachable ? .connected : .partial
        }
    }

    /// Yeşil "Bağlı" için her etkin hizmetin kendi kontrolleri geçmiş olmalı.
    var allServicesReachable: Bool {
        guard let report else { return false }
        return (!discordEnabled || report.discordHealth == .reachable)
            && (!robloxEnabled || report.robloxHealth == .reachable)
    }

    var statusTitle: String {
        switch phase {
        case .off: "Kapalı"
        case .connecting: "Bağlanıyor…"
        case .connected: "Bağlı"
        case .partial: "Kısmi erişim"
        case .stopping: "Durduruluyor…"
        case .failed: failureTitle
        }
    }

    private var failureTitle: String {
        guard let report else { return "Bağlantı kurulamadı" }
        if discordEnabled, report.discordHealth == .unreachable { return "Discord'a ulaşılamadı" }
        if robloxEnabled, report.robloxHealth == .unreachable { return "Roblox'a ulaşılamadı" }
        return "Bağlantı kurulamadı"
    }

    /// Başlığın altındaki tek cümle. Ölçülenden fazlasını iddia etmez.
    func statusDetail(now: Date) -> String {
        switch phase {
        case .off:
            return hasService ? "Başlattığında seçili hizmetler açılır." : "En az bir hizmet seçin."
        case .connecting:
            if state == .installingHelper { return "Bir kerelik yönetici onayı bekleniyor." }
            return discordEnabled ? "Discord bağlantısı deneniyor." : "Roblox bağlantısı deneniyor."
        case .connected:
            let names = [discordEnabled ? "Discord" : nil, robloxEnabled ? "Roblox" : nil].compactMap { $0 }
            return "\(names.joined(separator: " ve ")) erişilebilir" + (connectedSince.map { " · \(Self.duration(from: $0, to: now))" } ?? "")
        case .partial:
            return "Bazı kontroller geçmedi. Ayrıntılar Tanılama'da."
        case .stopping:
            return "Ağ ayarları geri alınıyor."
        case .failed:
            if let report, report.results.contains(where: { CheckID.discordChecks.contains($0.id) || CheckID.robloxHTTPChecks.contains($0.id) }) {
                let service = failureTitle.hasPrefix("Roblox") ? "Roblox" : "Discord"
                return "\(service) sunucularına erişim doğrulanamadı."
            }
            return state.explanation
        }
    }

    static func duration(from start: Date, to now: Date) -> String {
        let minutes = max(0, Int(now.timeIntervalSince(start) / 60))
        if minutes < 1 { return "az önce" }
        if minutes < 60 { return "\(minutes) dk" }
        return minutes % 60 == 0 ? "\(minutes / 60) sa" : "\(minutes / 60) sa \(minutes % 60) dk"
    }

    var discordRow: RowStatus {
        guard discordEnabled else { return RowStatus(text: "Kapalı", color: .secondary) }
        switch phase {
        case .off: return RowStatus(text: "Başlayınca açılacak", color: .secondary)
        case .connecting: return RowStatus(text: "Kontrol ediliyor…", color: Palette.amber)
        case .stopping: return RowStatus(text: "Kapatılıyor", color: .secondary)
        case .connected, .partial, .failed:
            guard let report, report.discordRequested else { return RowStatus(text: "Doğrulanamadı", color: Palette.red) }
            switch report.discordHealth {
            case .reachable:
                return RowStatus(text: "Erişilebilir" + (report.medianLatency.map { " · \($0) ms" } ?? ""), color: Palette.green,
                                 help: "Web, API, Gateway ve CDN doğrulandı. Sesli görüşme için Discord'u 'Aç' ile başlatın.")
            case .partial: return RowStatus(text: "Kısmi erişim", color: Palette.amber, help: "Bazı Discord kontrolleri geçmedi; Tanılama'ya bakın.")
            case .unreachable: return RowStatus(text: "Ulaşılamıyor", color: Palette.red)
            }
        }
    }

    var robloxRow: RowStatus {
        guard robloxEnabled else { return RowStatus(text: "Kapalı", color: .secondary) }
        switch phase {
        case .off: return RowStatus(text: "Başlayınca açılacak", color: .secondary)
        case .connecting: return discordEnabled ? RowStatus(text: "Sırada", color: .secondary) : RowStatus(text: "Kontrol ediliyor…", color: Palette.amber)
        case .stopping: return RowStatus(text: "Kapatılıyor", color: .secondary)
        case .connected, .partial, .failed:
            guard let report, report.robloxRequested else { return RowStatus(text: "Doğrulanamadı", color: Palette.red) }
            let help = "HTTPS erişimi ölçüldü. Giriş, oyuna katılma ve UDP oyun bağlantısı ayrıca denenmeli."
            switch report.robloxHealth {
            case .reachable:
                return RowStatus(text: "Erişilebilir" + (report.robloxMedianLatency.map { " · \($0) ms" } ?? ""), color: Palette.green, help: help)
            case .partial: return RowStatus(text: "Kısmi erişim", color: Palette.amber, help: help)
            case .unreachable: return RowStatus(text: "Ulaşılamıyor", color: Palette.red)
            }
        }
    }
}

// MARK: Menü çubuğu

extension ConnectionState {
    var menuSymbol: String {
        switch self {
        case .verified: "shield.lefthalf.filled"
        case .partial: "shield.lefthalf.filled.trianglebadge.exclamationmark"
        case .failed: "exclamationmark.shield"
        case .off: "shield"
        default: "shield.lefthalf.filled.badge.checkmark"
        }
    }

    /// Hata ayrıntısı için tek cümle.
    var explanation: String {
        switch self {
        case .off: "Başlat'a basınca seçili hizmetlerin bağlantıları yönlendirilir."
        case .installingHelper: "Bir kerelik yönetici onayı bekleniyor."
        case .starting: "Yerel motor başlatılıyor ve profiller sınanıyor."
        case .engineRunning: "Motor çalışıyor; erişim henüz doğrulanmadı."
        case .verifying: "Etkin hizmetlerin erişimi ayrı ayrı sınanıyor."
        case .partial: "Erişimin bir bölümü doğrulandı."
        case .verified: "Erişim doğrulandı. Ses ve görüntü ayrıca denenmeli."
        case .stopping: "Ağ ayarları geri alınıyor."
        case .failed(let why): why
        }
    }
}
