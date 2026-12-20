import SwiftUI
import GecitAppCore
import GecitCore

/// İkinci katman: ölçümler, kapsam ve sorun giderme. Ana ekrandaki teknik ayrıntılar burada.
struct DiagnosticsScreen: View {
    @EnvironmentObject private var model: AppModel
    let back: () -> Void
    @State private var confirmRepair = false

    var body: some View {
        VStack(spacing: 0) {
            ScreenHeader(title: "Tanılama", back: back)
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    if model.discordEnabled {
                        GroupSection(title: "DISCORD ERİŞİMİ", footnote: discordFootnote) {
                            checkRows(CheckID.discordChecks)
                        }
                    }
                    if model.robloxEnabled {
                        GroupSection(title: "ROBLOX ERİŞİMİ",
                                     footnote: "Giriş, oyuna katılma ve UDP oyun bağlantısı bu testle doğrulanamaz; gerçek uygulamada denenmeli.") {
                            checkRows(CheckID.robloxHTTPChecks)
                        }
                        RobloxAppSection(runtime: model.nativeRoblox)
                    }

                    Button { model.testNow() } label: {
                        HStack(spacing: 6) {
                            if model.state == .verifying {
                                ProgressView().controlSize(.small)
                            } else {
                                Image(systemName: "arrow.clockwise")
                            }
                            Text("Testi yeniden çalıştır")
                        }
                        .frame(maxWidth: .infinity)
                    }
                    .buttonStyle(PillStyle(prominent: false))
                    .disabled(!canTest)
                    .help(canTest ? "Etkin hizmetlerin erişimini yeniden ölçer." : "Test için önce bağlantıyı başlatın.")

                    GroupSection(title: "KAPSAM") {
                        coverageRow("globe", "Tarayıcı", model.hasService ? "Yönlendirilir" : "Kapalı")
                        coverageRow("desktopcomputer", "Discord masaüstü", model.discordEnabled ? "Sistem proxy'si" : "Kapalı",
                                    help: "Sesli görüşme için Discord'u ana ekrandaki 'Aç' düğmesiyle başlatın.")
                        coverageRow("mic", "Ses ve görüntü", model.discordEnabled ? "UDP doğrudan" : "Kapalı",
                                    help: "Ses sunucusunun adresi motor üzerinden alınır; ses akışı (UDP) doğrudan gider.")
                        if model.robloxEnabled {
                            coverageRow("gamecontroller", "Roblox uygulaması", "Vexa Geçit ile açılınca")
                        }
                        coverageRow("arrow.left.arrow.right", "Diğer siteler", "Doğrudan", last: true)
                    }

                    GroupSection(title: "SORUN GİDERME", footnote: "Bağlantı bozulursa kullan. Uygulamadan önce onay ister.") {
                        Button { confirmRepair = true } label: {
                            GroupRow(last: true) {
                                Label("Ağ ayarlarını onar", systemImage: "wrench.and.screwdriver")
                                    .foregroundStyle(Palette.red)
                            } trailing: {
                                Image(systemName: "chevron.right")
                                    .font(.system(size: 11, weight: .semibold))
                                    .foregroundStyle(.tertiary)
                            }
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .disabled(model.recovering || model.state.isBusy)
                    }

                    if let note = model.note {
                        Label(note, systemImage: "info.circle")
                            .font(.system(size: 11))
                            .foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                            .padding(.horizontal, 4)
                    }
                }
                .padding(.horizontal, 20)
                .padding(.top, 6)
                .padding(.bottom, 16)
            }
            .scrollIndicators(.never)
        }
        .alert("Ağ ayarları onarılsın mı?", isPresented: $confirmRepair) {
            Button("Onar", role: .destructive) { model.repair() }
            Button("Vazgeç", role: .cancel) {}
        } message: {
            Text(model.state.isActive
                 ? "Önce bağlantı kapatılır ve Vexa Geçit'in proxy ayarı geri alınır."
                 : "Vexa Geçit'ten kalmış proxy ayarları geri alınır ve sahipsiz motor süreçleri durdurulur. Başka ayarlara dokunulmaz.")
        }
    }

    private var canTest: Bool {
        model.state == .verified || model.state == .partial || model.state == .engineRunning
    }

    private var discordFootnote: String {
        var text = "Uygulama oturumu ve sesli görüşme ayrıca denenmeli."
        if let report = model.report {
            text = "Son test \(report.date.formatted(date: .omitted, time: .shortened)). " + text
        }
        return text
    }

    @ViewBuilder private func checkRows(_ ids: [CheckID]) -> some View {
        ForEach(Array(ids.enumerated()), id: \.element) { index, id in
            let result = model.report?.result(id)
            GroupRow(last: index == ids.count - 1) {
                HStack(spacing: 10) {
                    checkIcon(result)
                    Text(Self.shortTitle(id))
                }
            } trailing: {
                if let result, result.ok {
                    Text(result.milliseconds.map { "\($0) ms" } ?? "")
                        .font(.system(size: 12).monospacedDigit())
                        .foregroundStyle(.secondary)
                } else if let result {
                    Text("Geçmedi").font(.system(size: 12)).foregroundStyle(Palette.red)
                } else {
                    Text("—").foregroundStyle(.tertiary)
                }
            }
            .help(result.map { $0.ok ? id.title : "\(id.title): \($0.detail)" } ?? "\(id.title): henüz test edilmedi")
        }
    }

    @ViewBuilder private func checkIcon(_ result: CheckResult?) -> some View {
        Group {
            if let result {
                Image(systemName: result.ok ? "checkmark" : "xmark")
                    .foregroundStyle(result.ok ? Palette.green : Palette.red)
            } else {
                Image(systemName: "minus").foregroundStyle(.tertiary)
            }
        }
        .font(.system(size: 11, weight: .bold))
        .frame(width: 14)
    }

    private func coverageRow(_ icon: String, _ title: String, _ value: String, help: String? = nil, last: Bool = false) -> some View {
        GroupRow(last: last) {
            Label {
                Text(title)
            } icon: {
                Image(systemName: icon).foregroundStyle(.secondary).frame(width: 16)
            }
        } trailing: {
            Text(value).font(.system(size: 12)).foregroundStyle(.secondary)
        }
        .help(help ?? "")
    }

    static func shortTitle(_ id: CheckID) -> String {
        switch id {
        case .web: "Web"
        case .api: "API"
        case .gateway: "Gateway"
        case .cdn: "CDN"
        case .robloxWeb: "Web"
        case .robloxBootstrap: "Başlangıç ayarları"
        case .robloxAuth: "Giriş servisi"
        case .robloxGames: "Oyun API"
        case .robloxCDN: "İndirme sunucusu"
        default: id.title
        }
    }
}

/// Roblox uygulamasının köprü durumu ve son hata.
struct RobloxAppSection: View {
    @ObservedObject var runtime: RobloxNativeController

    var body: some View {
        GroupSection(title: "ROBLOX UYGULAMASI", footnote: footnote) {
            GroupRow(last: true) {
                Text("Durum")
            } trailing: {
                Text(runtime.state.title).font(.system(size: 12)).foregroundStyle(.secondary)
            }
        }
    }

    private var footnote: String {
        var parts: [String] = []
        if let message = runtime.message { parts.append(message) }
        if let error = runtime.diagnostics.last(where: \.isFailure) {
            var line = "\(runtime.historical ? "Önceki günlük" : "Uygulama günlüğü"): \(error.stage.title). \(error.cause.explanation)"
            if let code = error.code { line += " (kod \(code))" }
            parts.append(line)
        }
        parts.append("Durdur veya çıkış Roblox'u kapatmaz; yeni bağlantılar normal ağ yoluna döner.")
        return parts.joined(separator: "\n")
    }
}
