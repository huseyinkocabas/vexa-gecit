import SwiftUI
import GecitAppCore
import GecitCore

struct AdvancedSection: View {
    @EnvironmentObject private var model: AppModel
    @Binding var expanded: Bool

    var body: some View {
        DisclosureGroup(isExpanded: $expanded) {
            VStack(alignment: .leading, spacing: 14) {
                profile
                Divider()
                dns
                if !model.trials.isEmpty {
                    Divider()
                    trials
                }
                if let h = model.health {
                    Divider()
                    stats(h)
                }
                Divider()
                helper
            }
            .padding(.top, 10)
        } label: {
            Text("Gelişmiş")
                .font(.callout.weight(.medium))
        }
        .padding(14)
        .background(.quinary, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
    }

    private var profile: some View {
        VStack(alignment: .leading, spacing: 6) {
            Toggle("Profili otomatik seç", isOn: $model.autoProfile)
                .disabled(model.state.isActive)
            if !model.autoProfile {
                Picker("Profil", selection: $model.manualStrategy) {
                    ForEach(Strategy.allCases, id: \.self) { Text($0.title).tag($0) }
                }
                .disabled(model.state.isActive)
                Text(model.manualStrategy.detail).font(.caption).foregroundStyle(.secondary)
            } else {
                Text("Profiller sırayla ve süre sınırıyla denenir; tüm Discord kontrollerini geçen en az müdahaleli profil seçilir ve bu ağ için hatırlanır.")
                    .font(.caption).foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            if model.state.isActive, model.autoProfile {
                Button("Profilleri yeniden dene") { model.retryProfiles() }
                    .disabled(model.state.isBusy)
            }
        }
    }

    private var dns: some View {
        VStack(alignment: .leading, spacing: 6) {
            Picker("Şifreli DNS", selection: $model.provider) {
                ForEach(DoHProvider.allCases, id: \.self) { Text($0.title).tag($0) }
            }
            .disabled(model.state.isActive)
            Text("Motor üzerinden geçen Discord ve seçiliyse Roblox adları bu sağlayıcıya sorulur (DNS-over-HTTPS). Sistem DNS ayarınız değiştirilmez.")
                .font(.caption).foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    private var trials: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text("Profil denemeleri").font(.caption.weight(.semibold)).foregroundStyle(.secondary)
            ForEach(model.trials, id: \.strategy) { t in
                HStack {
                    Text(t.strategy.title).font(.caption)
                    Spacer()
                    Text("\(t.passedCount)/\(CheckID.discordChecks.count)" + (t.report.medianLatency.map { " · \($0) ms" } ?? ""))
                        .font(.caption.monospacedDigit())
                        .foregroundStyle(t.fullyPassed ? .green : .secondary)
                }
            }
        }
    }

    private func stats(_ h: EngineHealth) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text("Motor (gerçek sayaçlar)").font(.caption.weight(.semibold)).foregroundStyle(.secondary)
            Grid(alignment: .leading, horizontalSpacing: 16, verticalSpacing: 2) {
                GridRow { Text("Açık bağlantı"); Text("\(h.active)") }
                GridRow { Text("Toplam / hatalı"); Text("\(h.total) / \(h.failed)") }
                GridRow { Text("Bölünen el sıkışma"); Text("\(h.desynced)") }
                GridRow { Text("Aktarılan"); Text("↑ \(bytes(h.bytesUp))  ↓ \(bytes(h.bytesDown))") }
                GridRow { Text("DNS (başarılı / hatalı)"); Text("\(h.dnsOK) / \(h.dnsFail)") }
            }
            .font(.caption.monospacedDigit())
        }
    }

    private var helper: some View {
        HStack {
            VStack(alignment: .leading, spacing: 2) {
                Text("Yardımcı servis").font(.caption.weight(.semibold)).foregroundStyle(.secondary)
                Text(model.helperInstalled ? "Kurulu. Seçili hizmetler için PAC ayarını açar/kapatır." : "Kurulu değil. İlk Başlat'ta bir kez onay istenir.")
                    .font(.caption).foregroundStyle(.secondary)
            }
            Spacer()
            if model.helperInstalled {
                Button("Kaldır") { model.uninstallHelper() }
                    .disabled(model.state.isActive)
            }
        }
    }

    private func bytes(_ n: UInt64) -> String {
        ByteCountFormatter.string(fromByteCount: Int64(n), countStyle: .file)
    }
}

struct MenuContent: View {
    @EnvironmentObject private var model: AppModel
    @Environment(\.openWindow) private var openWindow

    var body: some View {
        Text("Geçit: \(model.state.title)")
        Text("Discord ve Roblox ayrıntıları ana pencerede gösterilir.")
        Button(model.state.isActive ? "Durdur" : "Başlat") { model.toggle() }
            .disabled(model.state == .stopping || model.recovering)
        Button("Bağlantıyı test et") { model.testNow() }
            .disabled(!(model.state == .verified || model.state == .partial))
        Divider()
        Button("Pencereyi aç") {
            openWindow(id: "main")
            NSApp.activate()
        }
        Button("Ağ ayarlarını onar") { model.repair() }
        Divider()
        Button("Geçit'ten çık (ayarları geri al)") { NSApp.terminate(nil) }
            .keyboardShortcut("q")
    }
}
