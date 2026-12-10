import SwiftUI
import GecitAppCore

extension ConnectionState {
    var color: Color {
        switch self {
        case .verified: .green
        case .partial: .orange
        case .failed: .red
        case .off: .secondary
        default: .accentColor
        }
    }

    var menuSymbol: String {
        switch self {
        case .verified: "shield.lefthalf.filled"
        case .partial: "shield.lefthalf.filled.trianglebadge.exclamationmark"
        case .failed: "exclamationmark.shield"
        case .off: "shield"
        default: "shield.lefthalf.filled.badge.checkmark"
        }
    }

    /// One plain sentence under the status title. Never claims more than was measured.
    var explanation: String {
        switch self {
        case .off: "Başlat'a basınca Discord ve seçiliyse Roblox'un desteklenen bağlantıları yönlendirilir."
        case .installingHelper: "Bir kerelik yönetici onayı bekleniyor."
        case .starting: "Yerel motor başlatılıyor ve profiller sınanıyor."
        case .engineRunning: "Motor çalışıyor; erişim henüz doğrulanmadı."
        case .verifying: "Etkin hizmetlerin erişimi ayrı ayrı sınanıyor."
        case .partial: "Erişimin bir bölümü doğrulandı. Ayrıntılar hizmetlerin durumunda."
        case .verified: "Web, API, gerçek zamanlı bağlantı ve CDN doğrulandı. Ses/görüntü ayrıca test edilmeli."
        case .stopping: "Ağ ayarları geri alınıyor."
        case .failed(let why): why
        }
    }
}
