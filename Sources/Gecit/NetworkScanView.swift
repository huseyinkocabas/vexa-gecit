import SwiftUI
import GecitAppCore
import GecitCore

/// "Ağımı Tara": Ayarlar'dan açılır. Ağın Discord ve Roblox'u nasıl engellediğini, genel ağ
/// durumunu ve hangi profilin çalıştığını gösterir. Sistem ayarlarına dokunmaz.
struct NetworkScanScreen: View {
    @EnvironmentObject private var model: AppModel
    let back: () -> Void
    /// Menü çubuğu panelinde pencere başlık alanı yoktur; başlık daha kısa çizilir.
    var inPanel = false

    var body: some View {
        VStack(spacing: 0) {
            if inPanel {
                PanelSubHeader(title: "Ağımı Tara", back: back)
            } else {
                ScreenHeader(title: "Ağımı Tara", back: back)
            }
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    if model.scanning {
                        progress
                    } else if let report = model.scanReport {
                        results(report)
                    } else {
                        intro
                    }
                }
                .padding(.horizontal, inPanel ? 16 : 20)
                .padding(.top, 6)
                .padding(.bottom, 16)
            }
            .scrollIndicators(.never)
        }
    }

    // MARK: Başlangıç ve ilerleme

    private var intro: some View {
        VStack(alignment: .leading, spacing: 14) {
            GroupSection(title: "NE YAPAR") {
                infoRow("antenna.radiowaves.left.and.right", "Ağ sağlığı", "İnternet, gecikme, DNS")
                infoRow("shield.lefthalf.filled", "Engel türü", "DNS ve DPI")
                infoRow("slider.horizontal.3", "Çalışan profil", "Vexa Geçit profilleri tek tek", last: true)
            }
            Text("Profiller geçici, ayrı bir motorla denenir. Sistem ayarlarına ve açık bağlantına dokunulmaz. Birkaç saniye sürer.")
                .font(.system(size: 11))
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.horizontal, 4)
            scanButton(title: "Taramayı başlat", prominent: true)
        }
    }

    private var progress: some View {
        VStack(alignment: .leading, spacing: 12) {
            GroupSection(title: "TARANIYOR") {
                VStack(alignment: .leading, spacing: 8) {
                    ProgressView(value: model.scanProgress)
                        .progressViewStyle(.linear)
                        .tint(Palette.green)
                    Text(model.scanStep)
                        .font(.system(size: 12))
                        .foregroundStyle(.secondary)
                }
                .padding(12)
            }
            Button("Durdur") { model.cancelScan() }
                .buttonStyle(PillStyle(prominent: false))
                .frame(maxWidth: .infinity)
        }
    }

    // MARK: Sonuçlar

    @ViewBuilder private func results(_ report: NetworkScanReport) -> some View {
        summary(report)
        recommendation(report)
        health(report.health)
        ForEach(report.services, id: \.service) { service($0) }
        if let error = report.engineError {
            Label("Profiller denenemedi: \(error)", systemImage: "exclamationmark.triangle")
                .font(.system(size: 11))
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.horizontal, 4)
        }
        scanButton(title: "Yeniden tara", prominent: false)
        Text("Son tarama \(report.date.formatted(date: .omitted, time: .shortened))")
            .font(.system(size: 11))
            .foregroundStyle(.tertiary)
            .frame(maxWidth: .infinity)
    }

    private func summary(_ report: NetworkScanReport) -> some View {
        GroupSection(title: "SONUÇ") {
            ForEach(Array(report.services.enumerated()), id: \.element.service) { index, s in
                HStack(alignment: .top, spacing: 10) {
                    verdictIcon(s)
                    Text(s.summary)
                        .font(.system(size: 12))
                        .fixedSize(horizontal: false, vertical: true)
                    Spacer(minLength: 0)
                }
                .padding(.horizontal, 12)
                .padding(.vertical, 9)
                if index < report.services.count - 1 { Divider().padding(.leading, 12) }
            }
        }
    }

    @ViewBuilder private func recommendation(_ report: NetworkScanReport) -> some View {
        if let s = model.scanRecommendation {
            let current = model.currentProfileForNetwork
            let applied = model.scanApplied == s
            GroupSection(title: "ÖNERİLEN PROFİL", footnote: recommendationFootnote(s, current: current, report: report)) {
                GroupRow(last: true) {
                    Text(s.title)
                } trailing: {
                    if applied || (current == s && model.scanApplied == nil) {
                        Label(applied ? "Uygulandı" : "Kullanılıyor", systemImage: "checkmark")
                            .font(.system(size: 12, weight: .medium))
                            .foregroundStyle(Palette.green)
                    } else {
                        Button("Uygula") { model.applyScanRecommendation() }
                            .buttonStyle(PillStyle(prominent: true, compact: true))
                            .disabled(model.state.isBusy)
                    }
                }
            }
        } else if report.service(.discord) == nil, let roblox = report.service(.roblox)?.recommended {
            GroupSection(title: "ROBLOX PROFİLİ",
                         footnote: "Roblox profili her Başlat'ta kendiliğinden seçilir; ayrıca uygulamaya gerek yok.") {
                GroupRow(last: true) {
                    Text(roblox.title)
                } trailing: {
                    Image(systemName: "checkmark").foregroundStyle(Palette.green)
                }
            }
        }
    }

    private func recommendationFootnote(_ s: Strategy, current: Strategy?, report: NetworkScanReport) -> String {
        var text = "Tüm Discord kontrollerini geçen en az müdahaleli profil."
        if let current, current != s,
           report.service(.discord)?.profiles.first(where: { $0.strategy == current })?.fullyPassed == true {
            text += " Şu anki profilin (\(current.title)) de çalışıyor; değiştirmek zorunda değilsin."
        }
        if model.scanApplied == s {
            text += model.state.isActive ? " Bağlantı bu profille yeniden doğrulandı." : " Bu ağda bir sonraki Başlat'ta kullanılır."
        }
        return text
    }

    private func health(_ h: HealthScan) -> some View {
        GroupSection(title: "AĞ SAĞLIĞI") {
            valueRow("İnternet", h.internet.isConnected ? "Var" : h.internet.title, good: h.internet.isConnected)
            valueRow("Gecikme", h.latencyMs.map { "\($0) ms" } ?? "Ölçülemedi", good: h.latencyMs.map { $0 < 100 })
            valueRow("Sistem DNS yanıtı", h.systemDNSMs.map { "\($0) ms" } ?? "Yanıt yok", good: h.systemDNSMs != nil)
            valueRow("Şifreli DNS (\(h.provider == .cloudflare ? "Cloudflare" : "Google"))",
                     h.encryptedDNS.milliseconds.map { "\($0) ms" } ?? h.encryptedDNS.title, good: h.encryptedDNS.isConnected)
            valueRow("IPv6", h.hasIPv6 ? "Var" : "Yok", good: nil, last: true)
        }
    }

    private func service(_ s: ServiceScan) -> some View {
        GroupSection(title: s.service == .discord ? "DISCORD" : "ROBLOX",
                     footnote: "Denenen ad: \(s.service.probeHost). " + profileFootnote(s)) {
            valueRow("DNS", s.dns.title, good: s.dns == .correct ? true : (s.dns.isBlocking ? false : nil),
                     help: dnsHelp(s))
            valueRow("Doğrudan bağlantı", s.direct.title, good: s.direct == .open ? true : (s.direct.isBlocking ? false : nil),
                     help: s.directDetail)
            ForEach(Array(s.profiles.enumerated()), id: \.element.strategy) { index, p in
                GroupRow(last: index == s.profiles.count - 1) {
                    HStack(spacing: 10) {
                        Image(systemName: p.fullyPassed ? "checkmark" : "xmark")
                            .font(.system(size: 11, weight: .bold))
                            .foregroundStyle(p.fullyPassed ? Palette.green : Palette.red)
                            .frame(width: 14)
                        Text(p.strategy.title)
                    }
                } trailing: {
                    Text("\(p.passed)/\(p.total)" + (p.latency.map { " · \($0) ms" } ?? ""))
                        .font(.system(size: 12).monospacedDigit())
                        .foregroundStyle(p.fullyPassed ? Palette.green : .secondary)
                }
                .help(p.strategy.detail)
            }
            if s.profiles.isEmpty {
                valueRow("Vexa Geçit profilleri", "Denenmedi", good: nil, last: true)
            }
        }
    }

    private func profileFootnote(_ s: ServiceScan) -> String {
        s.service == .discord
            ? "Profil sütunu: geçen kontrol sayısı (web, API, Gateway, CDN) ve ortanca süre."
            : "Profil sütunu: geçen HTTPS kontrolü sayısı. Oyun içi UDP bu taramayla ölçülemez."
    }

    private func dnsHelp(_ s: ServiceScan) -> String {
        let system = s.systemAddresses.isEmpty ? "yanıt yok" : s.systemAddresses.prefix(2).joined(separator: ", ")
        let encrypted = s.encryptedAddresses.isEmpty ? "yanıt yok" : s.encryptedAddresses.prefix(2).joined(separator: ", ")
        return "Sistem DNS: \(system)\nŞifreli DNS: \(encrypted)"
    }

    // MARK: Parçalar

    private func scanButton(title: String, prominent: Bool) -> some View {
        Button { model.startScan() } label: {
            HStack(spacing: 6) {
                Image(systemName: "dot.radiowaves.left.and.right")
                Text(title)
            }
            .frame(maxWidth: .infinity)
        }
        .buttonStyle(PillStyle(prominent: prominent))
        .disabled(!model.canScan)
        .help(model.hasService ? (model.state.isBusy ? "Bağlantı kurulurken tarama yapılamaz." : "Ağı tarar.") : "En az bir hizmet seçin.")
    }

    @ViewBuilder private func verdictIcon(_ s: ServiceScan) -> some View {
        let clear = s.dns == .correct && s.direct == .open
        let image = clear ? "checkmark.circle.fill" : (s.recommended != nil ? "shield.lefthalf.filled" : "exclamationmark.triangle.fill")
        let color = clear || s.recommended != nil ? Palette.green : Palette.amber
        Image(systemName: image)
            .font(.system(size: 14))
            .foregroundStyle(color)
            .frame(width: 16)
    }

    private func infoRow(_ icon: String, _ title: String, _ value: String, last: Bool = false) -> some View {
        GroupRow(last: last) {
            Label {
                Text(title)
            } icon: {
                Image(systemName: icon).foregroundStyle(.secondary).frame(width: 16)
            }
        } trailing: {
            Text(value).font(.system(size: 12)).foregroundStyle(.secondary)
        }
    }

    /// good: true yeşil, false kırmızı, nil nötr.
    private func valueRow(_ title: String, _ value: String, good: Bool?, help: String? = nil, last: Bool = false) -> some View {
        GroupRow(last: last) {
            Text(title)
        } trailing: {
            Text(value)
                .font(.system(size: 12).monospacedDigit())
                .foregroundStyle(good == true ? Palette.green : (good == false ? Palette.red : .secondary))
                .multilineTextAlignment(.trailing)
        }
        .help(help ?? "")
    }
}

/// Menü çubuğu panelinde alt ekran başlığı: solda "‹ Geri", ortada ad.
struct PanelSubHeader: View {
    let title: String
    let back: () -> Void

    var body: some View {
        ZStack {
            Text(title).font(.system(size: 14, weight: .semibold))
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
                Spacer()
            }
            .font(.system(size: 13))
        }
        .padding(.horizontal, 16)
        .frame(height: 28)
        .padding(.bottom, 4)
    }
}
