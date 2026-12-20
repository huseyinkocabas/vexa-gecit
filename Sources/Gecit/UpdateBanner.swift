import SwiftUI
import GecitAppCore

/// Ana ekranda ve menü çubuğu panelinde "Yeni sürüm var" şeridi. "İndir" GitHub'daki sürüm
/// sayfasını açar; çarpı bu sürüm için şeridi gizler (Ayarlar'daki düğme kalır).
struct UpdateBanner: View {
    @EnvironmentObject private var model: AppModel

    var body: some View {
        if let update = model.availableUpdate {
            HStack(spacing: 10) {
                Image(systemName: "arrow.down.circle.fill")
                    .font(.system(size: 17))
                    .foregroundStyle(Color.accentColor)
                VStack(alignment: .leading, spacing: 1) {
                    Text("Yeni sürüm: \(update.version)")
                        .font(.system(size: 12, weight: .semibold))
                    Text("Bir kez yönetici onayı istenir.")
                        .font(.system(size: 10.5))
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                        .minimumScaleFactor(0.9)
                }
                Spacer(minLength: 4)
                Button("İndir") { model.openUpdatePage() }
                    .buttonStyle(PillStyle(prominent: true, compact: true))
                    .help("GitHub'daki sürüm sayfasını açar. Yeni Vexa Geçit'i Uygulamalar'daki eskisinin üzerine sürükle; ilk Başlat'ta yardımcı servis için bir kez yönetici onayı istenir.")
                Button { model.dismissUpdate() } label: {
                    Image(systemName: "xmark")
                        .font(.system(size: 10, weight: .bold))
                        .foregroundStyle(.secondary)
                        .frame(width: 18, height: 18)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .help("Bu sürüm için gösterme")
                .accessibilityLabel("Bu sürüm için gösterme")
            }
            .padding(.horizontal, 12)
            .frame(height: 44)
            .background(Palette.card, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).strokeBorder(Palette.cardStroke))
        }
    }
}
