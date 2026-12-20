import AppKit
import SwiftUI
import GecitAppCore
import GecitCore

/// Ayarlar: pencerede dişli simgesiyle, menü çubuğu panelinde "Ayarlar" sekmesiyle açılır.
/// `back` verilmezse (panel) üst başlık çizilmez. Profil ve DNS bağlantı açıkken değiştirilemez.
struct SettingsScreen: View {
    @EnvironmentObject private var model: AppModel
    let back: (() -> Void)?
    @State private var showScan = false

    var body: some View {
        if showScan {
            NetworkScanScreen(back: { withAnimation(.easeInOut(duration: 0.22)) { showScan = false } }, inPanel: back == nil)
                .transition(.move(edge: .trailing).combined(with: .opacity))
        } else {
            settings
                .transition(.move(edge: .leading).combined(with: .opacity))
        }
    }

    private var settings: some View {
        VStack(spacing: 0) {
            if let back { ScreenHeader(title: "Ayarlar", back: back) }
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    startup
                    scan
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
                    updates
                    logging
                    helper
                }
                .padding(.horizontal, back == nil ? 16 : 20)
                .padding(.top, back == nil ? 0 : 6)
                .padding(.bottom, 16)
            }
            .scrollIndicators(.never)
        }
        // Kullanıcı Sistem Ayarları'ndan değiştirmiş olabilir; ekran her açıldığında sistemden okunur.
        .onAppear { model.refreshLaunchAtLogin() }
    }

    private var startupFootnote: String {
        if let error = model.launchAtLoginError { return error }
        return model.launchAtLogin
            ? "Vexa Geçit, Mac açıldığında kendiliğinden açılır. Bağlantı için Başlat'a basman gerekir."
            : "Kapalıyken Vexa Geçit'i kendin açarsın."
    }

    private var startup: some View {
        GroupSection(title: "BAŞLANGIÇ", footnote: startupFootnote) {
            GroupRow(last: true) {
                Text("Mac açılınca başlat")
            } trailing: {
                Toggle("Mac açılınca başlat", isOn: Binding(
                    get: { model.launchAtLogin },
                    set: { model.setLaunchAtLogin($0) }
                ))
                .toggleStyle(GreenSwitchStyle(width: 32, height: 19))
            }
        }
    }

    private var scanFootnote: String {
        if let report = model.scanReport {
            let names = report.services.map { s in
                "\(s.service.title): \(s.dns.isBlocking || s.direct.isBlocking ? "engelli" : (s.dns == .correct && s.direct == .open ? "engel yok" : "belirsiz"))"
            }
            return "Son tarama \(report.date.formatted(date: .omitted, time: .shortened)) · " + names.joined(separator: " · ")
        }
        return "Ağının Discord ve Roblox'u nasıl engellediğini ve hangi profilin çalıştığını ölçer."
    }

    private var scan: some View {
        GroupSection(title: "AĞ TARAMASI", footnote: scanFootnote) {
            Button { withAnimation(.easeInOut(duration: 0.22)) { showScan = true } } label: {
                GroupRow(last: true) {
                    Label {
                        Text("Ağımı Tara")
                    } icon: {
                        Image(systemName: "dot.radiowaves.left.and.right").foregroundStyle(.secondary).frame(width: 16)
                    }
                } trailing: {
                    HStack(spacing: 6) {
                        if model.scanning { ProgressView().controlSize(.small) }
                        Image(systemName: "chevron.right")
                            .font(.system(size: 11, weight: .semibold))
                            .foregroundStyle(.tertiary)
                    }
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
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

    private var updatesFootnote: String {
        guard model.updateCheckConfigured else {
            return "Güncelleme denetimi, uygulama GitHub'da yayınlanınca çalışır."
        }
        var text = "Günde bir kez GitHub'a en son sürüm sorulur; hesap ya da cihaz bilgisi gönderilmez. İndirme ve kurulum sende."
        if let status = model.updateStatus { text = status + " " + text }
        return text
    }

    private var updates: some View {
        GroupSection(title: "GÜNCELLEMELER", footnote: updatesFootnote) {
            GroupRow {
                Text("Güncellemeleri denetle")
            } trailing: {
                Toggle("Güncellemeleri denetle", isOn: $model.checkUpdates)
                    .toggleStyle(GreenSwitchStyle(width: 32, height: 19))
                    .disabled(!model.updateCheckConfigured)
            }
            GroupRow(last: true) {
                Text("Sürüm \(Gecit.appVersion)")
            } trailing: {
                if let update = model.availableUpdate {
                    Button("\(update.version) sürümünü indir") { model.openUpdatePage() }
                        .buttonStyle(PillStyle(prominent: true, compact: true))
                } else {
                    HStack(spacing: 6) {
                        if model.checkingUpdate { ProgressView().controlSize(.small) }
                        Button("Şimdi denetle") { model.checkForUpdates(manual: true) }
                            .buttonStyle(PillStyle(prominent: false, compact: true))
                            .disabled(!model.updateCheckConfigured || model.checkingUpdate)
                    }
                }
            }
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
