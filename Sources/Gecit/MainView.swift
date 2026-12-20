import SwiftUI
import GecitAppCore
import GecitCore

/// Pencerenin katmanları: ana ekran, Tanılama ve Ayarlar. Ana ekran kaydırılmaz.
enum Screen { case home, diagnostics, settings }

struct MainView: View {
    @EnvironmentObject private var model: AppModel
    @State private var screen: Screen

    init(initialScreen: Screen = .home) {
        _screen = State(initialValue: initialScreen)
    }

    /// Pencere toplam 360 × 560 pt. Gizli başlık çubuğu (28 pt) güvenli alan olarak eklendiği için
    /// boyutu belirleyen taban görünüm 532 pt'dir; içerik başlık alanına da uzanır.
    static let titleBarHeight: CGFloat = 28

    var body: some View {
        Color.clear
            .frame(width: 360, height: 560 - Self.titleBarHeight)
            .overlay(alignment: .top) {
                content
                    .frame(width: 360, height: 560)
                    .ignoresSafeArea()
            }
    }

    private var content: some View {
        ZStack {
            Palette.window
            switch screen {
            case .home:
                HomeScreen(open: go)
                    .transition(.move(edge: .leading).combined(with: .opacity))
            case .diagnostics:
                DiagnosticsScreen(back: { go(.home) })
                    .transition(.move(edge: .trailing).combined(with: .opacity))
            case .settings:
                SettingsScreen(back: { go(.home) })
                    .transition(.move(edge: .trailing).combined(with: .opacity))
            }
        }
    }

    private func go(_ next: Screen) {
        withAnimation(.easeInOut(duration: 0.22)) { screen = next }
    }
}

// MARK: Ana ekran

struct HomeScreen: View {
    @EnvironmentObject private var model: AppModel
    let open: (Screen) -> Void
    @State private var confirmDiscordRestart = false

    var body: some View {
        VStack(spacing: 0) {
            TitleBar { open(.settings) }

            // Tasarımdaki yerleşim: halka üstte sabit; hata durumunda düğmelere yer açmak için yukarı kayar.
            Color.clear.frame(height: model.phase == .failed ? 48 : 70)

            StatusRing(phase: model.phase) { ringTapped() }
                .disabled(model.recovering || model.phase == .stopping || (model.phase == .off && !model.hasService))
                .padding(.bottom, 22)

            VStack(spacing: 6) {
                Text(model.statusTitle)
                    .font(.system(size: 23, weight: .semibold))
                    .foregroundStyle(model.phase == .off || model.phase == .stopping ? Color.primary : model.phase.tint)
                TimelineView(.periodic(from: .now, by: 30)) { context in
                    Text(model.statusDetail(now: context.date))
                        .font(.system(size: 13))
                        .foregroundStyle(.secondary)
                        .multilineTextAlignment(.center)
                        .lineLimit(3)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            .padding(.horizontal, 28)
            .animation(.easeInOut(duration: 0.2), value: model.phase)

            if model.phase == .failed {
                HStack(spacing: 8) {
                    Button { model.start() } label: { Label("Tekrar dene", systemImage: "arrow.clockwise") }
                        .buttonStyle(PillStyle(prominent: true))
                        .disabled(model.recovering || !model.hasService)
                    Button("Tanılamayı aç") { open(.diagnostics) }
                        .buttonStyle(PillStyle(prominent: false))
                }
                .padding(.top, 16)
            }

            ServicesCard(confirmDiscordRestart: $confirmDiscordRestart)
                .padding(.horizontal, 20)
                .padding(.top, 24)

            Spacer(minLength: 0)

            // Not yalnızca varken yer kaplar; altında 24 pt logo için nefes payı bırakılır.
            // Yeni sürüm şeridi aynı yeri kullanır; not varken (geçici bilgi) not öncelikli.
            if model.note != nil {
                noteLine
                    .frame(height: 34)
                    .padding(.horizontal, 22)
                    .padding(.bottom, 14)
            } else if model.showUpdateBanner {
                UpdateBanner()
                    .padding(.horizontal, 20)
                    .padding(.bottom, 12)
            }

            HStack {
                Button { open(.diagnostics) } label: {
                    HStack(spacing: 3) {
                        Text("Tanılama")
                        Image(systemName: "chevron.right").font(.system(size: 9, weight: .semibold))
                    }
                }
                .buttonStyle(.plain)
                .foregroundStyle(.secondary)
                .frame(maxWidth: .infinity, alignment: .leading)
                VexaLogo()
                VersionLabel()
                    .frame(maxWidth: .infinity, alignment: .trailing)
            }
            .font(.system(size: 12))
            .padding(.horizontal, 22)
            .padding(.bottom, 16)
        }
        .alert("Discord yeniden başlatılsın mı?", isPresented: $confirmDiscordRestart) {
            Button("Yeniden başlat") { model.openDiscord() }
            Button("Vazgeç", role: .cancel) {}
        } message: {
            Text("Sesli görüşmelerin çalışması için Discord'un Vexa Geçit ile açılması gerekir. Açık olan Discord kapatılıp yeniden açılacak.")
        }
    }

    @ViewBuilder private var noteLine: some View {
        if let note = model.note {
            HStack(alignment: .top, spacing: 6) {
                Image(systemName: "info.circle")
                Text(note).lineLimit(2)
            }
            .font(.system(size: 11))
            .foregroundStyle(.secondary)
            .frame(maxWidth: .infinity, alignment: .leading)
            .help(note)
        } else {
            Color.clear
        }
    }

    private func ringTapped() {
        switch model.phase {
        case .failed: model.dismissFailure()
        case .stopping: break
        default: model.toggle()
        }
    }
}

/// Pencere başlığı: trafik ışıkları sistemden gelir, ortada ad, sağda ayarlar.
struct TitleBar: View {
    let settings: () -> Void

    var body: some View {
        ZStack {
            Text("Vexa Geçit")
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(.secondary)
            HStack {
                Spacer()
                Button(action: settings) {
                    Image(systemName: "gearshape")
                        .font(.system(size: 14))
                        .foregroundStyle(.secondary)
                        .frame(width: 26, height: 26)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .help("Ayarlar")
                .accessibilityLabel("Ayarlar")
            }
            .padding(.trailing, 12)
        }
        .frame(height: 28)
    }
}

// MARK: Durum halkası

struct StatusRing: View {
    let phase: Phase
    let action: () -> Void

    private let outer: CGFloat = 144
    private let inner: CGFloat = 122

    var body: some View {
        Button(action: action) {
            ZStack {
                switch phase {
                case .connecting:
                    Circle().stroke(Palette.ringIdle.opacity(0.6), lineWidth: 3)
                    SpinningArc(color: phase.tint)
                case .off, .stopping:
                    Circle().stroke(Palette.ringIdle, lineWidth: 3)
                default:
                    Circle().stroke(phase.tint, lineWidth: 3.5)
                        .shadow(color: phase.tint.opacity(0.35), radius: 10)
                }
                Circle()
                    .fill(Palette.ringFill)
                    .overlay(Circle().fill(phase == .off || phase == .stopping ? Color.clear : phase.tint.opacity(0.16)))
                    .frame(width: inner, height: inner)
                VStack(spacing: 7) {
                    Image(systemName: "power")
                        .font(.system(size: 30, weight: .medium))
                        .foregroundStyle(phase == .off || phase == .stopping ? Color.primary : phase.tint)
                    Text(phase.actionTitle)
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(.primary)
                }
            }
            .frame(width: outer, height: outer)
            .contentShape(Circle())
            .animation(.easeInOut(duration: 0.25), value: phase)
        }
        .buttonStyle(PressStyle())
        .keyboardShortcut(.space, modifiers: [])
        .accessibilityLabel(phase.actionTitle)
    }
}

/// Bağlanırken halkanın üzerinde dönen yay.
struct SpinningArc: View {
    let color: Color
    @State private var spinning = false

    var body: some View {
        Circle()
            .trim(from: 0, to: 0.3)
            .stroke(color, style: StrokeStyle(lineWidth: 3.5, lineCap: .round))
            .rotationEffect(.degrees(spinning ? 360 : 0))
            .animation(.linear(duration: 1.3).repeatForever(autoreverses: false), value: spinning)
            .onAppear { spinning = true }
    }
}

// MARK: Hizmetler

struct ServicesCard: View {
    @EnvironmentObject private var model: AppModel
    @Binding var confirmDiscordRestart: Bool

    var body: some View {
        VStack(spacing: 0) {
            ServiceRow(icon: "ellipsis.bubble", title: "Discord", status: model.discordRow,
                       isOn: $model.discordEnabled, openTitle: canOpenDiscord ? "Aç" : nil,
                       openHelp: "Discord'u Vexa Geçit ile aç (sesli görüşme için gerekli)") {
                if AppModel.discordRunning { confirmDiscordRestart = true } else { model.openDiscord() }
            }
            Divider().padding(.leading, 58)
            ServiceRow(icon: "gamecontroller", title: "Roblox", status: model.robloxRow,
                       isOn: $model.robloxEnabled, openTitle: canOpenRoblox ? "Aç" : nil,
                       openHelp: "Roblox'u Vexa Geçit ile aç") {
                model.openRoblox()
            }
        }
        .disabled(model.recovering || model.phase == .stopping)
        .background(Palette.card, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(Palette.cardStroke))
    }

    private var connected: Bool { model.phase == .connected || model.phase == .partial }
    private var canOpenDiscord: Bool { connected && model.discordEnabled && AppModel.discordInstalled && !model.launchingDiscord }
    private var canOpenRoblox: Bool { connected && model.robloxEnabled && model.robloxInstalled }
}

struct ServiceRow: View {
    let icon: String
    let title: String
    let status: RowStatus
    @Binding var isOn: Bool
    var openTitle: String?
    var openHelp: String
    var open: () -> Void

    var body: some View {
        HStack(spacing: 12) {
            Image(systemName: icon)
                .font(.system(size: 13))
                .foregroundStyle(.secondary)
                .frame(width: 30, height: 30)
                .background(Palette.iconTile, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(.system(size: 14, weight: .medium))
                Text(status.text)
                    .font(.system(size: 11.5))
                    .foregroundStyle(status.color)
                    .lineLimit(1)
            }
            .help(status.help ?? "")
            Spacer(minLength: 8)
            if let openTitle {
                Button(openTitle, action: open)
                    .buttonStyle(PillStyle(prominent: false, compact: true))
                    .help(openHelp)
            }
            Toggle(title, isOn: $isOn)
                .toggleStyle(GreenSwitchStyle())
        }
        .padding(.horizontal, 14)
        .frame(height: 58)
        .accessibilityElement(children: .contain)
    }
}

// MARK: Ortak parçalar

/// Tasarımdaki yeşil anahtar; pencere etkin olmasa da aynı görünür. Erişilebilirlikte anahtar olarak okunur.
struct GreenSwitchStyle: ToggleStyle {
    var width: CGFloat = 38
    var height: CGFloat = 22
    @Environment(\.isEnabled) private var isEnabled

    func makeBody(configuration: Configuration) -> some View {
        Button { configuration.isOn.toggle() } label: {
            ZStack(alignment: configuration.isOn ? .trailing : .leading) {
                Capsule()
                    .fill(configuration.isOn ? AnyShapeStyle(Palette.green) : AnyShapeStyle(Palette.ringIdle))
                Circle()
                    .fill(.white)
                    .shadow(color: .black.opacity(0.25), radius: 1, y: 0.5)
                    .padding(2)
            }
            .frame(width: width, height: height)
            .animation(.easeInOut(duration: 0.16), value: configuration.isOn)
        }
        .buttonStyle(.plain)
        .opacity(isEnabled ? 1 : 0.5)
        .accessibilityRepresentation { Toggle(isOn: configuration.$isOn) { configuration.label } }
    }
}

/// Tasarımdaki hap biçimli düğmeler: "Tekrar dene" (beyaz) ve "Tanılamayı aç" (gri).
struct PillStyle: ButtonStyle {
    var prominent: Bool
    var compact = false
    @Environment(\.isEnabled) private var isEnabled

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.system(size: compact ? 12 : 13, weight: .medium))
            .padding(.horizontal, compact ? 10 : 14)
            .frame(height: compact ? 24 : 32)
            .foregroundStyle(prominent ? Color(nsColor: .windowBackgroundColor) : Color.primary)
            .background(prominent ? AnyShapeStyle(Color.primary) : AnyShapeStyle(Palette.iconTile),
                        in: RoundedRectangle(cornerRadius: compact ? 7 : 8, style: .continuous))
            .opacity(isEnabled ? (configuration.isPressed ? 0.75 : 1) : 0.45)
    }
}

/// Basınca hafifçe küçülme.
struct PressStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .scaleEffect(configuration.isPressed ? 0.97 : 1)
            .animation(.easeOut(duration: 0.12), value: configuration.isPressed)
    }
}

/// İkinci katman ekranlarının başlığı: solda "‹ Geri", ortada ad.
struct ScreenHeader: View {
    let title: String
    let back: () -> Void

    var body: some View {
        VStack(spacing: 0) {
            Text("Vexa Geçit")
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(.secondary)
                .frame(height: 28)
            ZStack {
                Text(title).font(.system(size: 15, weight: .semibold))
                HStack {
                    Button(action: back) {
                        HStack(spacing: 3) {
                            Image(systemName: "chevron.left").font(.system(size: 12, weight: .semibold))
                            Text("Geri")
                        }
                        .foregroundStyle(Color.accentColor)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .keyboardShortcut(.cancelAction)
                    Spacer()
                }
                .font(.system(size: 14))
            }
            .padding(.horizontal, 20)
            .frame(height: 32)
        }
    }
}

/// Gruplanmış liste bölümü: büyük harfli başlık, kart içinde satırlar, altta açıklama.
struct GroupSection<Content: View>: View {
    let title: String
    var footnote: String?
    @ViewBuilder var content: Content

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(title)
                .font(.system(size: 11, weight: .semibold))
                .foregroundStyle(.secondary)
                // Başlıklar elle büyük yazılır: Türkçe yerelde otomatik büyütme "Discord"u "DİSCORD" yapar.
                .padding(.leading, 4)
            VStack(spacing: 0) { content }
                .background(Palette.card, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).strokeBorder(Palette.cardStroke))
            if let footnote {
                Text(footnote)
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.horizontal, 4)
            }
        }
    }
}

/// Grup içindeki tek satır; son satır dışındakilerin altında ince çizgi.
struct GroupRow<Leading: View, Trailing: View>: View {
    var last = false
    @ViewBuilder var leading: Leading
    @ViewBuilder var trailing: Trailing

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 10) {
                leading
                Spacer(minLength: 8)
                trailing
            }
            .font(.system(size: 13))
            .padding(.horizontal, 12)
            .frame(minHeight: 32)
            if !last { Divider().padding(.leading, 12) }
        }
    }
}
