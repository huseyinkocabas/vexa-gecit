import AppKit
import SwiftUI
import GecitAppCore
import GecitCore

/// Dişli simgesinin açtığı ayarlar (eski "Gelişmiş" bölümü). Bağlantı açıkken değiştirilemez.
struct SettingsScreen: View {
    @EnvironmentObject private var model: AppModel
    let back: () -> Void

    var body: some View {
        VStack(spacing: 0) {
            ScreenHeader(title: "Ayarlar", back: back)
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    if model.state.isActive {
                        Label("Profil ve DNS ayarları bağlantı kapalıyken değiştirilebilir.", systemImage: "lock")
                            .font(.system(size: 11))
                            .foregroundStyle(.secondary)
                            .padding(.horizontal, 4)
                    }
                    profile
                    dns
                    if !model.trials.isEmpty { trials }
                    if let health = model.health { stats(health) }
                    logging
                    helper
                }
                .padding(.horizontal, 20)
                .padding(.top, 6)
                .padding(.bottom, 16)
            }
            .scrollIndicators(.never)
        }
    }

    private var profile: some View {
        GroupSection(title: "PROFİL", footnote: model.autoProfile
                     ? "Profiller sırayla ve süre sınırıyla denenir; tüm Discord kontrollerini geçen en az müdahaleli profil seçilir ve bu ağ için hatırlanır."
                     : model.manualStrategy.detail) {
            GroupRow(last: model.autoProfile && !(model.state.isActive && model.discordEnabled)) {
                Text("Profili otomatik seç")
            } trailing: {
                Toggle("Profili otomatik seç", isOn: $model.autoProfile).toggleStyle(GreenSwitchStyle(width: 32, height: 19))
                    .disabled(model.state.isActive)
            }
            if !model.autoProfile {
                GroupRow(last: true) {
                    Text("Profil")
                } trailing: {
                    Picker("Profil", selection: $model.manualStrategy) {
                        ForEach(Strategy.allCases, id: \.self) { Text($0.title).tag($0) }
                    }
                    .labelsHidden()
                    .fixedSize()
                    .disabled(model.state.isActive)
                }
            } else if model.state.isActive, model.discordEnabled {
                GroupRow(last: true) {
                    Text(model.activeStrategy.map { "Etkin: \($0.title)" } ?? "Etkin profil yok")
                        .foregroundStyle(.secondary)
                } trailing: {
                    Button("Yeniden dene") { model.retryProfiles() }
                        .buttonStyle(PillStyle(prominent: false, compact: true))
                        .disabled(model.state.isBusy)
                }
            }
        }
    }

    private var dns: some View {
        GroupSection(title: "ŞİFRELİ DNS",
                     footnote: "Motor üzerinden geçen adlar bu sağlayıcıya sorulur (DNS-over-HTTPS). Sistem DNS ayarınız değiştirilmez.") {
            GroupRow(last: true) {
                Text("Sağlayıcı")
            } trailing: {
                Picker("Sağlayıcı", selection: $model.provider) {
                    ForEach(DoHProvider.allCases, id: \.self) { Text($0.title).tag($0) }
                }
                .labelsHidden()
                .fixedSize()
                .disabled(model.state.isActive)
            }
        }
    }

    private var trials: some View {
        GroupSection(title: "PROFİL DENEMELERİ") {
            ForEach(Array(model.trials.enumerated()), id: \.element.strategy) { index, t in
                GroupRow(last: index == model.trials.count - 1) {
                    Text(t.strategy.title)
                } trailing: {
                    Text("\(t.passedCount)/\(CheckID.discordChecks.count)" + (t.report.medianLatency.map { " · \($0) ms" } ?? ""))
                        .font(.system(size: 12).monospacedDigit())
                        .foregroundStyle(t.fullyPassed ? Palette.green : .secondary)
                }
            }
        }
    }

    private func stats(_ h: EngineHealth) -> some View {
        GroupSection(title: "MOTOR (GERÇEK SAYAÇLAR)") {
            statRow("Açık bağlantı", "\(h.active)")
            statRow("Toplam / hatalı", "\(h.total) / \(h.failed)")
            statRow("Bölünen el sıkışma", "\(h.desynced)")
            statRow("Aktarılan", "↑ \(bytes(h.bytesUp))  ↓ \(bytes(h.bytesDown))")
            statRow("DNS (başarılı / hatalı)", "\(h.dnsOK) / \(h.dnsFail)", last: true)
        }
    }

    private func statRow(_ title: String, _ value: String, last: Bool = false) -> some View {
        GroupRow(last: last) {
            Text(title)
        } trailing: {
            Text(value).font(.system(size: 12).monospacedDigit()).foregroundStyle(.secondary)
        }
    }

    private var logging: some View {
        GroupSection(title: "TANILAMA KAYDI",
                     footnote: "Her bağlantının hedef adı, süresi ve kapanış nedeni motor.log dosyasına yazılır; ileti içeriği yazılmaz. Bir sonraki Başlat'ta geçerli olur.") {
            GroupRow {
                Text("Ayrıntılı motor kaydı")
            } trailing: {
                Toggle("Ayrıntılı motor kaydı", isOn: $model.verboseEngineLog).toggleStyle(GreenSwitchStyle(width: 32, height: 19))
            }
            GroupRow(last: true) {
                Text("Kayıt klasörü")
            } trailing: {
                Button("Göster") {
                    let dir = AppLog.url.deletingLastPathComponent()
                    try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
                    NSWorkspace.shared.activateFileViewerSelecting([dir])
                }
                .buttonStyle(PillStyle(prominent: false, compact: true))
            }
        }
    }

    private var helper: some View {
        GroupSection(title: "YARDIMCI SERVİS",
                     footnote: model.helperInstalled ? "Seçili hizmetler için sistem PAC ayarını açar ve kapatır." : "İlk Başlat'ta bir kez yönetici onayı istenir.") {
            GroupRow(last: true) {
                Text(model.helperInstalled ? "Kurulu" : "Kurulu değil")
            } trailing: {
                if model.helperInstalled {
                    Button("Kaldır") { model.uninstallHelper() }
                        .buttonStyle(PillStyle(prominent: false, compact: true))
                        .disabled(model.state.isActive)
                }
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
        Text("Geçit: \(model.statusTitle)")
        Button(model.state.isActive ? "Durdur" : "Başlat") { model.toggle() }
            .disabled(model.state == .stopping || model.recovering || (!model.state.isActive && !model.hasService))
        Button("Bağlantıyı test et") { model.testNow() }
            .disabled(!(model.state == .verified || model.state == .partial))
        Button("Discord'u Geçit ile aç") {
            if !AppModel.discordRunning || confirm("Discord yeniden başlatılsın mı?",
                "Sesli görüşmelerin çalışması için Discord'un Geçit ile açılması gerekir. Açık olan Discord kapatılıp yeniden açılacak.", "Yeniden başlat") {
                model.openDiscord()
            }
        }
        .disabled(!(model.state == .verified || model.state == .partial) || !model.discordEnabled || !AppModel.discordInstalled)
        Divider()
        Button("Pencereyi aç") {
            openWindow(id: "main")
            NSApp.activate()
        }
        Button("Ağ ayarlarını onar…") {
            if confirm("Ağ ayarları onarılsın mı?",
                       "Geçit'ten kalmış proxy ayarları geri alınır ve sahipsiz motor süreçleri durdurulur. Bağlantı açıksa önce kapatılır.", "Onar") {
                model.repair()
            }
        }
        .disabled(model.recovering || model.state.isBusy)
        Divider()
        Button("Geçit'ten çık (ayarları geri al)") { NSApp.terminate(nil) }
            .keyboardShortcut("q")
    }

    /// Menü çubuğundan yapılan, onay isteyen işlemler için sistem uyarısı.
    private func confirm(_ title: String, _ message: String, _ action: String) -> Bool {
        NSApp.activate()
        let alert = NSAlert()
        alert.messageText = title
        alert.informativeText = message
        alert.addButton(withTitle: action)
        alert.addButton(withTitle: "Vazgeç")
        return alert.runModal() == .alertFirstButtonReturn
    }
}
