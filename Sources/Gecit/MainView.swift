import SwiftUI
import GecitAppCore
import GecitCore

struct MainView: View {
    @EnvironmentObject private var model: AppModel

    var body: some View {
        ScrollView {
            VStack(spacing: 0) {
                header
                    .padding(.top, 28)
                    .padding(.bottom, 22)

                PowerButton(state: model.state) { model.toggle() }
                    .disabled(model.recovering)
                    .padding(.bottom, 18)

                status
                    .padding(.horizontal, 32)
                    .padding(.bottom, 22)

                VStack(spacing: 12) {
                    Toggle("Roblox desteği", isOn: $model.robloxEnabled)
                        .disabled(model.state.isActive || model.recovering)
                        .padding(.horizontal, 4)
                    ServiceAccessCard(report: model.report, state: model.state, robloxEnabled: model.robloxEnabled,
                                      robloxInstalled: model.robloxInstalled)
                    if model.robloxEnabled {
                        NativeRobloxCard(runtime: model.nativeRoblox, canOpen: model.state.isActive && !model.state.isBusy) { model.openRoblox() }
                    }
                    CoverageCard(report: model.report, state: model.state)
                    if let report = model.report {
                        ChecksCard(report: report)
                    }
                    actions
                    if let note = model.note {
                        Label(note, systemImage: "info.circle")
                            .font(.callout)
                            .foregroundStyle(.secondary)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    AdvancedSection(expanded: $model.showAdvanced)
                }
                .padding(.horizontal, 20)

                footer
                    .padding(.vertical, 16)
            }
            .background(.background)
        }
    }

    private var header: some View {
        VStack(spacing: 4) {
            Text("Geçit")
                .font(.system(size: 22, weight: .semibold, design: .rounded))
            Text("Discord ve Roblox için yerel DPI aşma · \(Gecit.appVersion)")
                .font(.subheadline)
                .foregroundStyle(.secondary)
        }
    }

    private var status: some View {
        VStack(spacing: 6) {
            HStack(spacing: 8) {
                Circle().fill(model.state.color).frame(width: 8, height: 8)
                Text(model.state.title)
                    .font(.title3.weight(.semibold))
            }
            Text(model.state.explanation)
                .font(.callout)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
            if let s = model.activeStrategy, model.state.isActive {
                Text("Discord profili: \(s.title)\(model.autoProfile ? " · otomatik" : "")")
                    .font(.caption)
                    .foregroundStyle(.tertiary)
                    .padding(.top, 2)
            }
            if let s = model.activeRobloxStrategy, model.state.isActive {
                Text("Roblox HTTPS profili: \(s.title)")
                    .font(.caption).foregroundStyle(.tertiary)
            }
        }
    }

    private var actions: some View {
        HStack(spacing: 10) {
            Button {
                model.testNow()
            } label: {
                Label("Bağlantıyı test et", systemImage: "checkmark.arrow.trianglehead.counterclockwise")
                    .frame(maxWidth: .infinity)
            }
            .disabled(!(model.state == .verified || model.state == .partial || model.state == .engineRunning))

            Button {
                model.repair()
            } label: {
                Label("Ağ ayarlarını onar", systemImage: "wrench.and.screwdriver")
                    .frame(maxWidth: .infinity)
            }
            .disabled(model.state.isBusy || model.recovering)
        }
        .controlSize(.large)
    }

    private var footer: some View {
        Text("Pencereyi kapatmak bağlantıyı kesmez; Geçit menü çubuğunda çalışmaya devam eder.\nTamamen çıkmak için ⌘Q — çıkışta ağ ayarları geri alınır.")
            .font(.caption2)
            .foregroundStyle(.tertiary)
            .multilineTextAlignment(.center)
            .padding(.horizontal, 24)
    }
}

struct PowerButton: View {
    let state: ConnectionState
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            ZStack {
                Circle()
                    .fill(state.isActive ? AnyShapeStyle(state.color.gradient) : AnyShapeStyle(.quaternary))
                    .frame(width: 132, height: 132)
                    .shadow(color: state.isActive ? state.color.opacity(0.28) : .clear, radius: 18, y: 6)
                if state.isBusy {
                    VStack(spacing: 8) {
                        ProgressView()
                            .controlSize(.large)
                            .tint(.white)
                        Text(state == .stopping ? "Durduruluyor" : "Durdur")
                            .font(.headline).foregroundStyle(.white)
                    }
                } else {
                    VStack(spacing: 6) {
                        Image(systemName: "power")
                            .font(.system(size: 34, weight: .semibold))
                        Text(state.isActive ? "Durdur" : "Başlat")
                            .font(.headline)
                    }
                    .foregroundStyle(state.isActive ? .white : .primary)
                }
            }
            .animation(.easeInOut(duration: 0.25), value: state)
        }
        .buttonStyle(PressStyle())
        .disabled(state == .stopping)
        .keyboardShortcut(.space, modifiers: [])
        .accessibilityLabel(state.isActive ? "Durdur" : "Başlat")
    }
}

struct Card<Content: View>: View {
    let title: String
    @ViewBuilder var content: Content

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(title)
                .font(.caption.weight(.semibold))
                .foregroundStyle(.secondary)
                .textCase(.uppercase)
            content
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(.quinary, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
    }
}

struct CoverageCard: View {
    let report: VerificationReport?
    let state: ConnectionState

    var body: some View {
        Card(title: "Kapsam") {
            row("globe", "Tarayıcı (Chrome, Safari)", browser)
            row("macwindow", "Discord masaüstü", "Sistem proxy ayarını kullanır; kurulduktan sonra test edilmeli.")
            row("waveform", "Ses ve görüntü", "Doğrudan bağlanır, müdahale edilmez. Henüz test edilmedi.")
            row("arrow.left.arrow.right", "Diğer siteler", "Doğrudan bağlantı; motor üzerinden geçmez.")
        }
    }

    private var browser: String {
        guard state.isActive else { return "Etkin hizmetlerin adresleri yerel motora yönlendirilir." }
        guard let sys = report?.result(.systemPath) else { return "Doğrulanmadı." }
        return sys.ok ? "Sistem ayarlarıyla Discord HTTPS erişimi doğrulandı." : "Sistem yolu doğrulanamadı: \(sys.detail)"
    }

    private func row(_ icon: String, _ title: String, _ detail: String) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 10) {
            Image(systemName: icon)
                .foregroundStyle(.secondary)
                .frame(width: 18)
            VStack(alignment: .leading, spacing: 1) {
                Text(title).font(.callout.weight(.medium))
                Text(detail).font(.caption).foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }
}

struct ServiceAccessCard: View {
    let report: VerificationReport?
    let state: ConnectionState
    let robloxEnabled: Bool
    let robloxInstalled: Bool

    var body: some View {
        Card(title: "Hizmetlerin durumu") {
            Label("Discord: \(discordStatus)", systemImage: "bubble.left.and.bubble.right")
                .font(.callout.weight(.medium))
            Text("Bu kontroller web, API, Gateway ve CDN erişimini ölçer; uygulama oturumu ve sesli görüşme ayrıca denenmeli.")
                .font(.caption).foregroundStyle(.secondary)
            Divider()
            Label("Roblox: \(robloxStatus)", systemImage: "gamecontroller")
                .font(.callout.weight(.medium))
            if robloxEnabled {
                Text("Giriş ve oyuna katılma gerçek uygulamada ayrıca denenmeli. Roblox uygulamasının proxy kullanımı aşağıda izlenir. UDP oyun bağlantısı doğrudan gider; bu yöntem UDP engelini aşmaz.")
                    .font(.caption).foregroundStyle(.secondary)
                Text(robloxInstalled ? "Roblox kurulu. Uygulamayı açıp giriş ve oyuna katılmayı test edin." : "Roblox kurulu bulunamadı. Uygulama testi için Roblox Player'ı yükleyin; Discord desteği devam eder.")
                    .font(.caption).foregroundStyle(.secondary)
            }
        }
        .fixedSize(horizontal: false, vertical: true)
    }

    private var discordStatus: String {
        guard state.isActive else { return "Kapalı · güncel erişim doğrulanmadı" }
        if state.isBusy { return "Güncel erişim henüz doğrulanmadı" }
        guard let report else { return "Erişim henüz doğrulanmadı" }
        switch report.discordOutcome {
        case .verified: return "Web / API / Gateway / CDN doğrulandı"
        case .partial: return "Kısmi erişim"
        case .failed: return "Erişim doğrulanamadı"
        }
    }

    private var robloxStatus: String {
        guard robloxEnabled else { return "Destek kapalı" }
        guard state.isActive else { return "Kapalı · güncel erişim doğrulanmadı" }
        if state.isBusy { return "Güncel erişim henüz doğrulanmadı" }
        guard let report, report.robloxRequested else { return "Erişim henüz doğrulanmadı" }
        if report.robloxHTTPPassed { return "HTTPS doğrulandı · oyun doğrulanmadı" }
        if CheckID.robloxHTTPChecks.contains(where: { report.result($0)?.ok == true }) { return "Kısmi HTTPS erişimi · oyun doğrulanmadı" }
        return "Erişim doğrulanamadı"
    }
}

struct NativeRobloxCard: View {
    @ObservedObject var runtime: RobloxNativeController
    let canOpen: Bool
    let open: () -> Void

    var body: some View {
        Card(title: "Roblox uygulaması") {
            Text(runtime.state.title).font(.callout.weight(.medium))
            if let message = runtime.message {
                Text(message).font(.caption).foregroundStyle(.secondary)
            }
            if let error = runtime.diagnostics.last(where: \.isFailure) {
                Text("\(runtime.historical ? "Önceki günlük" : "Uygulama günlüğü"): \(error.stage.title)")
                    .font(.caption.weight(.semibold))
                Text(error.cause.explanation).font(.caption).foregroundStyle(.secondary)
                if error.service == .regionalAPI { Text("Hizmet: Roblox bölgesel API").font(.caption) }
                if let code = error.code { Text("Hata kodu: \(code)").font(.caption.monospacedDigit()) }
            }
            Text("Oturum açılması ve oyun sunucusuna katılma henüz doğrulanmadı. Durdur veya çıkış Roblox'u kapatmaz; yeni bağlantıları normal ağ yoluna döner.")
                .font(.caption).foregroundStyle(.secondary)
            Button("Roblox'u Geçit ile aç", action: open).disabled(!canOpen)
        }
        .fixedSize(horizontal: false, vertical: true)
    }
}

struct ChecksCard: View {
    let report: VerificationReport

    var body: some View {
        Card(title: "Son doğrulama · \(report.date.formatted(date: .omitted, time: .shortened))") {
            ForEach(report.results) { r in
                HStack(spacing: 8) {
                    Image(systemName: r.unverified ? "questionmark.circle" : (r.ok ? "checkmark.circle.fill" : "xmark.circle.fill"))
                        .foregroundStyle(r.unverified ? .orange : (r.ok ? .green : .red))
                    VStack(alignment: .leading, spacing: 2) {
                        Text(r.id.title).font(.callout)
                        if !r.ok {
                            Text(r.detail).font(.caption).foregroundStyle(.secondary)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                    }
                    Spacer(minLength: 8)
                    if r.ok {
                        Text(r.milliseconds.map { "\($0) ms" } ?? "")
                            .font(.caption.monospacedDigit()).foregroundStyle(.secondary)
                    }
                }
            }
        }
    }
}

/// Subtle press feedback without view-local state.
struct PressStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .scaleEffect(configuration.isPressed ? 0.97 : 1)
            .animation(.easeOut(duration: 0.12), value: configuration.isPressed)
    }
}
