import AppKit
import SwiftUI
import GecitAppCore
import GecitCore

/// Menü çubuğu panelinin sekmeleri (tasarım: Öneri C — Hizmet kartları).
enum PanelTab: String, CaseIterable {
    case status = "Durum"
    case diagnostics = "Tanılama"
    case settings = "Ayarlar"
}

/// Menü çubuğu simgesinin açtığı panel: üstte sekmeler, altta seçili sekmenin içeriği. 360 × 560 pt.
struct PanelView: View {
    @EnvironmentObject private var model: AppModel
    @State private var tab: PanelTab

    init(initialTab: PanelTab = .status) {
        _tab = State(initialValue: initialTab)
    }

    var body: some View {
        VStack(spacing: 0) {
            PanelSegments(selection: $tab)
                .padding(.top, 12)
                .padding(.bottom, 18)
            switch tab {
            case .status:
                PanelStatusTab(showDiagnostics: { tab = .diagnostics })
            case .diagnostics:
                PanelDiagnosticsTab()
            case .settings:
                SettingsScreen(back: nil)
            }
        }
        .frame(width: 360, height: 560)
        .background(Palette.window)
    }
}

/// Sistem uyarısıyla onay. Panel kendi uyarısını gösteremediği için uygulama öne alınır.
@MainActor
func confirmAction(_ title: String, _ message: String, _ action: String) -> Bool {
    NSApp.activate()
    let alert = NSAlert()
    alert.messageText = title
    alert.informativeText = message
    alert.addButton(withTitle: action)
    alert.addButton(withTitle: "Vazgeç")
    return alert.runModal() == .alertFirstButtonReturn
}

/// Discord açıksa yeniden başlatma onayı alır, sonra Discord'u Geçit ile açar.
@MainActor
func openDiscordConfirmed(_ model: AppModel) {
    if !AppModel.discordRunning || confirmAction("Discord yeniden başlatılsın mı?",
        "Sesli görüşmelerin çalışması için Discord'un Vexa Geçit ile açılması gerekir. Açık olan Discord kapatılıp yeniden açılacak.",
        "Yeniden başlat") {
        model.openDiscord()
    }
}

// MARK: Sekme denetimi

struct PanelSegments: View {
    @Binding var selection: PanelTab

    var body: some View {
        HStack(spacing: 2) {
            ForEach(PanelTab.allCases, id: \.self) { tab in
                Button { selection = tab } label: {
                    Text(tab.rawValue)
                        .font(.system(size: 13, weight: selection == tab ? .medium : .regular))
                        .foregroundStyle(selection == tab ? Color.primary : Color.secondary)
                        .padding(.horizontal, 12)
                        .frame(height: 24)
                        .background(selection == tab ? AnyShapeStyle(Palette.segmentOn) : AnyShapeStyle(Color.clear),
                                    in: RoundedRectangle(cornerRadius: 6, style: .continuous))
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityAddTraits(selection == tab ? .isSelected : [])
            }
        }
        .padding(2)
        .background(Palette.iconTile, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
    }
}

// MARK: Durum sekmesi

struct PanelStatusTab: View {
    @EnvironmentObject private var model: AppModel
    @Environment(\.openWindow) private var openWindow
    let showDiagnostics: () -> Void

    var body: some View {
        VStack(spacing: 0) {
            PanelStatusCard(showDiagnostics: showDiagnostics)
                .padding(.horizontal, 16)

            Text("Hizmetler")
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(.secondary)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, 20)
                .padding(.top, 22)
                .padding(.bottom, 9)

            HStack(spacing: 12) {
                ServiceCard(icon: "ellipsis.bubble", title: "Discord", status: model.discordRow,
                            latency: model.phase.showsLatency ? model.report?.medianLatency : nil,
                            failed: model.discordEnabled && model.phase == .failed && model.report?.discordHealth == .unreachable,
                            isOn: $model.discordEnabled,
                            canOpen: connected && model.discordEnabled && AppModel.discordInstalled && !model.launchingDiscord,
                            openHelp: "Discord'u Vexa Geçit ile aç (sesli görüşme için gerekli)") {
                    openDiscordConfirmed(model)
                }
                ServiceCard(icon: "gamecontroller", title: "Roblox", status: model.robloxRow,
                            latency: model.phase.showsLatency ? model.report?.robloxMedianLatency : nil,
                            failed: model.robloxEnabled && model.phase == .failed && model.report?.robloxHealth == .unreachable,
                            isOn: $model.robloxEnabled,
                            canOpen: connected && model.robloxEnabled && model.robloxInstalled,
                            openHelp: "Roblox'u Vexa Geçit ile aç") {
                    model.openRoblox()
                }
            }
            .disabled(model.recovering || model.phase == .stopping)
            .padding(.horizontal, 16)

            CheckFooter()
                .padding(.horizontal, 16)
                .padding(.top, 16)

            noteLine
                .padding(.horizontal, 20)
                .padding(.top, 10)

            Spacer(minLength: 0)

            if model.showUpdateBanner {
                UpdateBanner()
                    .padding(.horizontal, 16)
                    .padding(.bottom, 12)
            }

            HStack {
                Button("Pencereyi aç") { MainWindow.open(fallback: openWindow) }
                .frame(maxWidth: .infinity, alignment: .leading)
                VexaLogo()
                Button("Çık") { NSApp.terminate(nil) }
                    .keyboardShortcut("q")
                    .help("Vexa Geçit'ten çık; ağ ayarları geri alınır.")
                    .frame(maxWidth: .infinity, alignment: .trailing)
            }
            .buttonStyle(.plain)
            .foregroundStyle(.secondary)
            .font(.system(size: 12))
            .padding(.horizontal, 20)
            .padding(.bottom, 14)
        }
    }

    private var connected: Bool { model.phase == .connected || model.phase == .partial }

    @ViewBuilder private var noteLine: some View {
        if let note = model.note {
            HStack(alignment: .top, spacing: 6) {
                Image(systemName: "info.circle")
                Text(note).lineLimit(3).fixedSize(horizontal: false, vertical: true)
            }
            .font(.system(size: 11))
            .foregroundStyle(.secondary)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }
}

/// Üstteki durum kartı: rengi, simgesi, başlığı ve düğmeleri duruma göre değişir.
struct PanelStatusCard: View {
    @EnvironmentObject private var model: AppModel
    let showDiagnostics: () -> Void

    var body: some View {
        let phase = model.phase
        VStack(alignment: .leading, spacing: 16) {
            HStack(spacing: 12) {
                Image(systemName: phase.panelSymbol)
                    .font(.system(size: 15, weight: .medium))
                    .foregroundStyle(phase.isNeutral ? Color.secondary : phase.tint)
                    .frame(width: 38, height: 38)
                    .background(phase.isNeutral ? AnyShapeStyle(Palette.iconTile) : AnyShapeStyle(phase.tint.opacity(0.16)), in: Circle())
                VStack(alignment: .leading, spacing: 2) {
                    Text(model.panelTitle)
                        .font(.system(size: 17, weight: .semibold))
                        .foregroundStyle(phase.isNeutral ? Color.primary : phase.tint)
                    TimelineView(.periodic(from: .now, by: 30)) { context in
                        Text(model.panelDetail(now: context.date))
                            .font(.system(size: 12))
                            .foregroundStyle(.secondary)
                            .lineLimit(2)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
                Spacer(minLength: 0)
            }
            actions(phase)
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Palette.card, in: shape)
        .background(phase.isNeutral ? Color.clear : phase.tint.opacity(0.09), in: shape)
        .overlay(shape.strokeBorder(phase.isNeutral ? Palette.cardStroke : phase.tint.opacity(0.32)))
        .animation(.easeInOut(duration: 0.2), value: phase)
    }

    private var shape: RoundedRectangle { RoundedRectangle(cornerRadius: 12, style: .continuous) }

    @ViewBuilder private func actions(_ phase: Phase) -> some View {
        switch phase {
        case .off:
            Button { model.start() } label: {
                Label("Başlat", systemImage: "power").frame(maxWidth: .infinity)
            }
            .buttonStyle(PillStyle(prominent: true))
            .disabled(model.recovering || !model.hasService)
            .keyboardShortcut(.defaultAction)
        case .connecting:
            // Düğmeyle aynı yükseklikte: kart durumlar arasında boy değiştirmez.
            StageBar(progress: model.state.stageProgress, color: phase.tint)
                .frame(height: 4)
                .frame(height: 32)
        case .connected, .partial:
            Button { model.stop() } label: { Text("Durdur").frame(maxWidth: .infinity) }
                .buttonStyle(TintedPillStyle(tint: phase.tint))
        case .failed:
            HStack(spacing: 10) {
                Button { model.start() } label: {
                    Label("Tekrar dene", systemImage: "arrow.clockwise").frame(maxWidth: .infinity)
                }
                .buttonStyle(PillStyle(prominent: true))
                .disabled(model.recovering || !model.hasService)
                Button { showDiagnostics() } label: { Text("Tanılama").frame(maxWidth: .infinity) }
                    .buttonStyle(TintedPillStyle(tint: phase.tint))
            }
        case .stopping:
            Button {} label: { Text("Bekleyin").frame(maxWidth: .infinity) }
                .buttonStyle(PillStyle(prominent: false))
                .disabled(true)
        }
    }
}

/// Bağlanırken hangi aşamada olunduğunu gösteren çubuk (yardımcı → motor → doğrulama).
struct StageBar: View {
    let progress: Double
    let color: Color

    var body: some View {
        GeometryReader { geo in
            ZStack(alignment: .leading) {
                Capsule().fill(Palette.iconTile)
                Capsule().fill(color).frame(width: max(8, geo.size.width * progress))
            }
        }
        .animation(.easeInOut(duration: 0.4), value: progress)
        .accessibilityElement()
        .accessibilityLabel("Bağlantı ilerlemesi")
        .accessibilityValue("Yüzde \(Int(progress * 100))")
    }
}

/// Renkli kartın içindeki ikincil düğme ("Durdur", "Tanılama").
struct TintedPillStyle: ButtonStyle {
    var tint: Color
    @Environment(\.isEnabled) private var isEnabled

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.system(size: 13, weight: .medium))
            .padding(.horizontal, 14)
            .frame(height: 32)
            .foregroundStyle(Color.primary)
            .background(tint.opacity(configuration.isPressed ? 0.28 : 0.18), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
            .opacity(isEnabled ? 1 : 0.45)
    }
}

/// Hizmet kartı: simge, anahtar, ad, renkli durum, gerektiğinde "Aç" ve en altta gecikme.
struct ServiceCard: View {
    let icon: String
    let title: String
    let status: RowStatus
    let latency: Int?
    let failed: Bool
    @Binding var isOn: Bool
    let canOpen: Bool
    let openHelp: String
    let open: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(alignment: .top) {
                Image(systemName: icon)
                    .font(.system(size: 14))
                    .foregroundStyle(.secondary)
                    .frame(width: 34, height: 34)
                    .background(Palette.iconTile, in: RoundedRectangle(cornerRadius: 9, style: .continuous))
                Spacer()
                Toggle(title, isOn: $isOn).toggleStyle(GreenSwitchStyle(width: 36, height: 21))
            }
            Text(title)
                .font(.system(size: 15, weight: .semibold))
                .padding(.top, 14)
            HStack(spacing: 5) {
                Circle().fill(status.color).frame(width: 6, height: 6)
                Text(status.text.components(separatedBy: " · ").first ?? status.text)
                    .font(.system(size: 12))
                    .foregroundStyle(status.color)
                    .lineLimit(1)
            }
            .padding(.top, 3)
            .help(status.help ?? "")

            if canOpen {
                Button("Aç", action: open)
                    .buttonStyle(PillStyle(prominent: false, compact: true))
                    .help(openHelp)
                    .padding(.top, 10)
            }

            Spacer(minLength: 0)

            HStack(alignment: .lastTextBaseline) {
                Text("Gecikme").font(.system(size: 11)).foregroundStyle(.tertiary)
                Spacer()
                if let latency {
                    Text("\(latency) ms").font(.system(size: 18, weight: .semibold).monospacedDigit())
                } else {
                    Text("—").font(.system(size: 13, weight: .semibold)).foregroundStyle(.tertiary)
                }
            }
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .frame(height: 176)
        .background(Palette.card, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous)
            .strokeBorder(failed ? Palette.red.opacity(0.7) : Palette.cardStroke))
        .accessibilityElement(children: .contain)
    }
}

/// Kartların altındaki satır: son kontrolün zamanı ve "Test et" / "İptal".
struct CheckFooter: View {
    @EnvironmentObject private var model: AppModel

    var body: some View {
        HStack(spacing: 7) {
            Image(systemName: "clock").font(.system(size: 12))
            TimelineView(.periodic(from: .now, by: 30)) { context in
                Text(text(now: context.date)).lineLimit(1)
            }
            Spacer()
            if model.phase == .connecting {
                Button("İptal") { model.stop() }
                    .foregroundStyle(Color.accentColor)
                    .help("Bağlantıyı iptal eder ve ağ ayarlarını geri alır.")
            } else {
                Button("Test et") { model.testNow() }
                    .foregroundStyle(canTest ? AnyShapeStyle(Color.accentColor) : AnyShapeStyle(.tertiary))
                    .disabled(!canTest)
                    .help(canTest ? "Etkin hizmetlerin erişimini yeniden ölçer." : "Test için önce bağlantıyı başlatın.")
            }
        }
        .buttonStyle(.plain)
        .font(.system(size: 13))
        .foregroundStyle(.secondary)
        .padding(.horizontal, 14)
        .frame(height: 36)
        .background(Palette.card, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).strokeBorder(Palette.cardStroke))
    }

    private var canTest: Bool {
        model.state == .verified || model.state == .partial || model.state == .engineRunning
    }

    private func text(now: Date) -> String {
        if model.phase == .connecting { return "Kontrol sürüyor" }
        guard let report = model.report else { return "Henüz kontrol edilmedi" }
        let minutes = Int(now.timeIntervalSince(report.date) / 60)
        if minutes < 1 { return "Son kontrol az önce" }
        if minutes < 60 { return "Son kontrol \(minutes) dk önce" }
        return "Son kontrol \(report.date.formatted(date: .omitted, time: .shortened))"
    }
}

// MARK: Tanılama sekmesi

struct PanelDiagnosticsTab: View {
    @EnvironmentObject private var model: AppModel

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 8) {
                sectionTitle("Hizmet kontrolleri")
                if model.discordEnabled { discordCard }
                if model.robloxEnabled { robloxCard }
                if !model.hasService {
                    Text("Hiçbir hizmet seçili değil.")
                        .font(.system(size: 12)).foregroundStyle(.secondary)
                        .padding(.horizontal, 4)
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

                sectionTitle("Kapsam").padding(.top, 4)
                VStack(spacing: 0) {
                    coverageRow("globe", "Tarayıcı", model.hasService ? "Yönlendirilir" : "Kapalı")
                    coverageRow("desktopcomputer", "Discord masaüstü", model.discordEnabled ? "Sistem proxy'si" : "Kapalı",
                                help: "Sesli görüşme için Discord'u Durum sekmesindeki 'Aç' düğmesiyle başlatın.")
                    coverageRow("mic", "Ses ve görüntü", model.discordEnabled ? "UDP doğrudan" : "Kapalı",
                                help: "Ses sunucusunun adresi motor üzerinden alınır; ses akışı (UDP) doğrudan gider.")
                    coverageRow("arrow.left.arrow.right", "Diğer siteler", "Doğrudan", last: true)
                }
                .background(Palette.card, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).strokeBorder(Palette.cardStroke))

                Button {
                    if confirmAction("Ağ ayarları onarılsın mı?",
                                     model.state.isActive
                                        ? "Önce bağlantı kapatılır ve Vexa Geçit'in proxy ayarı geri alınır."
                                        : "Vexa Geçit'ten kalmış proxy ayarları geri alınır ve sahipsiz motor süreçleri durdurulur. Başka ayarlara dokunulmaz.",
                                     "Onar") {
                        model.repair()
                    }
                } label: {
                    HStack(spacing: 10) {
                        Image(systemName: "wrench.and.screwdriver").frame(width: 16)
                        Text("Ağ ayarlarını onar")
                        Spacer()
                        Text("Onay ister").font(.system(size: 12)).foregroundStyle(.secondary)
                        Image(systemName: "chevron.right").font(.system(size: 10, weight: .semibold)).foregroundStyle(.tertiary)
                    }
                    .font(.system(size: 13))
                    .foregroundStyle(Palette.red)
                    .padding(.horizontal, 12)
                    .frame(height: 34)
                    .contentShape(Rectangle())
                    .background(Palette.card, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                    .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).strokeBorder(Palette.cardStroke))
                }
                .buttonStyle(.plain)
                .disabled(model.recovering || model.state.isBusy)
                .padding(.top, 2)
            }
            .padding(.horizontal, 16)
            .padding(.bottom, 12)
        }
        .scrollIndicators(.never)
    }

    private var canTest: Bool {
        model.state == .verified || model.state == .partial || model.state == .engineRunning
    }

    private func sectionTitle(_ text: String) -> some View {
        Text(text)
            .font(.system(size: 12, weight: .semibold))
            .foregroundStyle(.secondary)
            .padding(.horizontal, 4)
    }

    private var discordCard: some View {
        let ids = CheckID.discordChecks
        let results = ids.compactMap { model.report?.result($0) }
        let passed = results.filter(\.ok).count
        return VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 8) {
                Image(systemName: "ellipsis.bubble").foregroundStyle(.secondary)
                Text("Discord").font(.system(size: 14, weight: .semibold))
                Spacer()
                summary(passed: passed, total: ids.count, tested: !results.isEmpty)
            }
            LazyVGrid(columns: [GridItem(.flexible(), spacing: 6), GridItem(.flexible(), spacing: 6)], spacing: 6) {
                ForEach(ids, id: \.self) { id in checkTile(id) }
            }
            Text("Uygulama oturumu ve sesli görüşme ayrıca denenmeli.")
                .font(.system(size: 11))
                .foregroundStyle(.tertiary)
        }
        .padding(12)
        .background(Palette.card, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(Palette.cardStroke))
    }

    private var robloxCard: some View {
        let ids = CheckID.robloxHTTPChecks
        let results = ids.compactMap { model.report?.result($0) }
        let failedNames = ids.filter { model.report?.result($0)?.ok == false }.map(DiagnosticsScreen.shortTitle)
        return VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 8) {
                Image(systemName: "gamecontroller").foregroundStyle(.secondary)
                Text("Roblox").font(.system(size: 14, weight: .semibold))
                Spacer()
                if let report = model.report, report.robloxRequested, report.robloxHealth == .reachable {
                    Text("Erişilebilir" + (report.robloxMedianLatency.map { " · \($0) ms" } ?? ""))
                        .font(.system(size: 12).monospacedDigit())
                        .foregroundStyle(Palette.green)
                } else {
                    summary(passed: results.filter(\.ok).count, total: ids.count, tested: !results.isEmpty)
                }
            }
            if !failedNames.isEmpty {
                Text("Geçmeyen: \(failedNames.joined(separator: ", "))")
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 11)
        .background(Palette.card, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(Palette.cardStroke))
        .help("HTTPS erişimi ölçülür. Giriş, oyuna katılma ve UDP oyun bağlantısı gerçek uygulamada denenmeli.")
    }

    @ViewBuilder private func summary(passed: Int, total: Int, tested: Bool) -> some View {
        if !tested {
            Text("Test edilmedi").font(.system(size: 12)).foregroundStyle(.tertiary)
        } else {
            Text("\(passed) / \(total) erişilebilir")
                .font(.system(size: 12).monospacedDigit())
                .foregroundStyle(passed == total ? Palette.green : passed == 0 ? Palette.red : Palette.amber)
        }
    }

    private func checkTile(_ id: CheckID) -> some View {
        let result = model.report?.result(id)
        return HStack(spacing: 6) {
            Group {
                if let result {
                    Image(systemName: result.ok ? "checkmark" : "xmark")
                        .foregroundStyle(result.ok ? Palette.green : Palette.red)
                } else {
                    Image(systemName: "minus").foregroundStyle(.tertiary)
                }
            }
            .font(.system(size: 10, weight: .bold))
            Text(DiagnosticsScreen.shortTitle(id)).font(.system(size: 13))
            Spacer(minLength: 4)
            if let result, result.ok, let ms = result.milliseconds {
                Text("\(ms) ms").font(.system(size: 12).monospacedDigit()).foregroundStyle(.secondary)
            } else if let result, !result.ok {
                Text("Geçmedi").font(.system(size: 11)).foregroundStyle(Palette.red)
            }
        }
        .padding(.horizontal, 10)
        .frame(height: 28)
        .background(Palette.iconTile, in: RoundedRectangle(cornerRadius: 7, style: .continuous))
        .help(result.map { $0.ok ? id.title : "\(id.title): \($0.detail)" } ?? "\(id.title): henüz test edilmedi")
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
}

// MARK: Panel metinleri

extension Phase {
    /// Gri (renksiz) kart: kapalı ve durduruluyor.
    var isNeutral: Bool { self == .off || self == .stopping }

    /// Gecikme yalnızca ölçülmüş bir bağlantı için gösterilir.
    var showsLatency: Bool { self == .connected || self == .partial || self == .failed }

    var panelSymbol: String {
        switch self {
        case .off, .stopping: "shield"
        case .connecting: "clock"
        case .connected: "checkmark.shield"
        case .partial: "exclamationmark.shield"
        case .failed: "exclamationmark.triangle"
        }
    }
}

extension ConnectionState {
    /// Bağlanma aşamalarının yaklaşık sırası; süre tahmini değildir.
    var stageProgress: Double {
        switch self {
        case .installingHelper: 0.15
        case .starting: 0.35
        case .engineRunning: 0.6
        case .verifying: 0.8
        default: 0
        }
    }
}

@MainActor
extension AppModel {
    var panelTitle: String {
        switch phase {
        case .off: "Vexa Geçit kapalı"
        case .connecting: "Bağlanıyor…"
        case .connected: "Vexa Geçit açık"
        case .partial: "Kısmi erişim"
        case .stopping: "Durduruluyor…"
        case .failed:
            if let report, discordEnabled, report.discordHealth == .unreachable { "Discord'a ulaşılamıyor" }
            else if let report, robloxEnabled, report.robloxHealth == .unreachable { "Roblox'a ulaşılamıyor" }
            else { "Bağlantı kurulamadı" }
        }
    }

    func panelDetail(now: Date) -> String {
        switch phase {
        case .off:
            return hasService ? "Seçili hizmetler başlatınca açılır." : "En az bir hizmet seçin."
        case .connected:
            let count = (discordEnabled ? 1 : 0) + (robloxEnabled ? 1 : 0)
            return "\(count) hizmet erişilebilir" + (connectedSince.map { " · \(Self.duration(from: $0, to: now))" } ?? "")
        case .partial:
            return "Bazı kontroller geçmedi."
        case .failed:
            if let report, report.results.contains(where: { CheckID.discordChecks.contains($0.id) || CheckID.robloxHTTPChecks.contains($0.id) }) {
                return "Sunucu erişimi doğrulanamadı."
            }
            return state.explanation
        default:
            return statusDetail(now: now)
        }
    }
}
