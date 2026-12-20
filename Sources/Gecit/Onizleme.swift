#if DEBUG
import AppKit
import SwiftUI
import GecitAppCore
import GecitCore

/// Geliştirme önizlemesi: `Gecit -GecitOnizleme <klasör>` her ekranı sahte verilerle
/// PNG olarak çizer ve çıkar. Ağa, yardımcıya ve sistem ayarlarına dokunmaz.
/// Sürüm (release) derlemesinde yoktur.
@MainActor
enum Onizleme {
    static var outputDir: String? {
        UserDefaults.standard.volatileDomain(forName: UserDefaults.argumentDomain)["GecitOnizleme"] as? String
    }

    private struct Scenario {
        var name: String
        var screen: Screen = .home
        /// Verilirse pencere yerine menü çubuğu paneli çizilir.
        var panel: PanelTab? = nil
        var discord = true
        var roblox = true
        /// Verilirse Ayarlar yerine doğrudan "Ağımı Tara" ekranı çizilir (yükseklik pt).
        var scanHeight: CGFloat? = nil
        var configure: (AppModel) -> Void
    }

    static func run(dir: String) {
        let url = URL(fileURLWithPath: dir)
        try? FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        let started = Date().addingTimeInterval(-12 * 60)
        let scenarios: [Scenario] = [
            Scenario(name: "01-kapali", roblox: false) { $0.setPreviewState(.off, report: nil) },
            Scenario(name: "02-baglaniyor") { $0.setPreviewState(.verifying, report: nil) },
            Scenario(name: "03-bagli") { $0.setPreviewState(.partial, report: report(discordOK: true, roblox: true), connectedSince: started) },
            Scenario(name: "04-hata") {
                $0.setPreviewState(.failed("Discord sunucularına ulaşılamadı."), report: report(discordOK: false, roblox: true))
            },
            Scenario(name: "05-tanilama", screen: .diagnostics, roblox: false) {
                $0.setPreviewState(.partial, report: report(discordOK: true, roblox: false), connectedSince: started)
            },
            Scenario(name: "06-ayarlar", screen: .settings, roblox: false) {
                $0.setPreviewState(.verified, report: report(discordOK: true, roblox: false), connectedSince: started,
                                   health: health, trials: [ProfileTrial(strategy: .tlsRecordSNI, report: report(discordOK: true, roblox: false))],
                                   activeStrategy: .tlsRecordSNI)
            },
            Scenario(name: "07-kismi") { $0.setPreviewState(.partial, report: report(discordOK: true, roblox: true, robloxPartial: true), connectedSince: started) },
            Scenario(name: "08-hizmet-yok", discord: false, roblox: false) { $0.setPreviewState(.off, report: nil) },
            Scenario(name: "09-yardimci-hatasi") {
                $0.setPreviewState(.failed("Yönetici onayı verilmedi; yardımcı servis kurulamadı."), report: nil)
            },
            Scenario(name: "11-tanilama-roblox", screen: .diagnostics) {
                $0.setPreviewState(.partial, report: report(discordOK: true, roblox: true, robloxPartial: true), connectedSince: started)
            },
            Scenario(name: "10-not", roblox: false) {
                $0.setPreviewState(.verified, report: report(discordOK: true, roblox: false), connectedSince: started,
                                   note: "Discord Vexa Geçit ile açıldı. Vexa Geçit'i durdurursan Discord doğrudan bağlantıya döner.")
            },
            Scenario(name: "p01-kapali", panel: .status, roblox: false) { $0.setPreviewState(.off, report: nil) },
            Scenario(name: "p02-baglaniyor", panel: .status) { $0.setPreviewState(.verifying, report: nil) },
            Scenario(name: "p03-acik", panel: .status) {
                $0.setPreviewState(.partial, report: report(discordOK: true, roblox: true, date: Date().addingTimeInterval(-120)), connectedSince: started)
            },
            Scenario(name: "p04-hata", panel: .status) {
                $0.setPreviewState(.failed("Discord sunucularına ulaşılamadı."), report: report(discordOK: false, roblox: true))
            },
            Scenario(name: "p05-tanilama", panel: .diagnostics) {
                $0.setPreviewState(.partial, report: report(discordOK: true, roblox: true), connectedSince: started)
            },
            Scenario(name: "p06-ayarlar", panel: .settings, roblox: false) {
                $0.setPreviewState(.verified, report: report(discordOK: true, roblox: false), connectedSince: started,
                                   health: health, trials: [ProfileTrial(strategy: .tlsRecordSNI, report: report(discordOK: true, roblox: false))],
                                   activeStrategy: .tlsRecordSNI)
            },
            Scenario(name: "p07-kismi-not", panel: .status) {
                $0.setPreviewState(.partial, report: report(discordOK: true, roblox: true, robloxPartial: true), connectedSince: started,
                                   note: "Discord Vexa Geçit ile açıldı. Vexa Geçit'i durdurursan Discord doğrudan bağlantıya döner.")
            },
            Scenario(name: "p08-tanilama-kismi", panel: .diagnostics) {
                $0.setPreviewState(.partial, report: report(discordOK: true, roblox: true, robloxPartial: true), connectedSince: started)
            },
            Scenario(name: "t01-tarama-giris", scanHeight: 560) { $0.setPreviewState(.off, report: nil) },
            Scenario(name: "t02-taraniyor", scanHeight: 560) {
                $0.setPreviewState(.off, report: nil)
                $0.setPreviewScan(nil, scanning: true, step: "Profil deneniyor: TLS kayıt bölme (baş)", progress: 0.46)
            },
            Scenario(name: "t03-sonuc", scanHeight: 560) {
                $0.setPreviewState(.off, report: nil)
                $0.setPreviewScan(scanReport)
            },
            Scenario(name: "t04-sonuc-tamami", scanHeight: 1500) {
                $0.setPreviewState(.off, report: nil)
                $0.setPreviewScan(scanReport)
            },
            Scenario(name: "t05-sonuc-panel", panel: .settings, scanHeight: 560) {
                $0.setPreviewState(.off, report: nil)
                $0.setPreviewScan(scanReport)
            },
            Scenario(name: "u01-yeni-surum", roblox: false) {
                $0.setPreviewState(.off, report: nil)
                $0.setPreviewUpdate(update, status: "Yeni sürüm var: 0.3.2")
            },
            Scenario(name: "u02-yeni-surum-panel", panel: .status, roblox: false) {
                $0.setPreviewState(.verified, report: report(discordOK: true, roblox: false), connectedSince: started)
                $0.setPreviewUpdate(update, status: "Yeni sürüm var: 0.3.2")
            },
            Scenario(name: "u03-ayarlar-guncelleme", screen: .settings, roblox: false) {
                $0.setPreviewState(.off, report: nil)
                $0.setPreviewUpdate(update, status: "Yeni sürüm var: 0.3.2")
            },
            Scenario(name: "t06-ayarlar-satiri", screen: .settings) {
                $0.setPreviewState(.off, report: nil)
                $0.setPreviewScan(scanReport)
            },
        ]
        for dark in [true, false] {
            for scenario in scenarios {
                let model = AppModel(sideEffects: false)
                model.discordEnabled = scenario.discord
                model.robloxEnabled = scenario.roblox
                scenario.configure(model)
                let file = url.appendingPathComponent("\(scenario.name)-\(dark ? "koyu" : "acik").png")
                if let height = scenario.scanHeight {
                    let inPanel = scenario.panel != nil
                    let view = ZStack(alignment: .top) {
                        Palette.window
                        NetworkScanScreen(back: {}, inPanel: inPanel).padding(.top, inPanel ? 12 : 0)
                    }
                    .frame(width: 360, height: height)
                    .ignoresSafeArea()
                    render(view.environmentObject(model), dark: dark, panel: inPanel, height: height, to: file)
                } else if let tab = scenario.panel {
                    render(PanelView(initialTab: tab).environmentObject(model), dark: dark, panel: true, to: file)
                } else {
                    render(MainView(initialScreen: scenario.screen).environmentObject(model), dark: dark, to: file)
                }
            }
        }
        print("önizleme yazıldı: \(url.path)")
        exit(0)
    }

    private static func render<V: View>(_ view: V, dark: Bool, panel: Bool = false, height: CGFloat = 560, to file: URL) {
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 360, height: height),
                              styleMask: panel ? [.borderless] : [.titled, .closable, .miniaturizable, .fullSizeContentView],
                              backing: .buffered, defer: false)
        window.titlebarAppearsTransparent = true
        window.titleVisibility = .hidden
        window.isReleasedWhenClosed = false
        window.appearance = NSAppearance(named: dark ? .darkAqua : .aqua)
        window.contentView = NSHostingView(rootView: view)
        // Gerçek pencerede olduğu gibi başlık alanı içeriğin parçasıdır: çerçeve tam 360 × 560.
        window.setFrame(NSRect(x: -4000, y: -4000, width: 360, height: height), display: true)
        window.orderFrontRegardless()
        RunLoop.main.run(until: Date().addingTimeInterval(0.6))
        guard let frame = panel ? window.contentView : window.contentView?.superview,
              let rep = frame.bitmapImageRepForCachingDisplay(in: frame.bounds) else { return }
        frame.cacheDisplay(in: frame.bounds, to: rep)
        try? rep.representation(using: .png, properties: [:])?.write(to: file)
        window.orderOut(nil)
    }

    private static let update = ReleaseInfo(version: "0.3.2", name: "Vexa Geçit 0.3.2",
                                            pageURL: URL(string: "https://github.com/ornek/gecit/releases/tag/v0.3.2")!)

    /// 20 Aralık 2026'daki gerçek taramanın değerleri (adresler örnek).
    private static var scanReport: NetworkScanReport {
        let block = ["195.175.254.2"]
        func profiles(_ total: Int, _ ms: [Int?], dnsOnly: Int) -> [StrategyResult] {
            [StrategyResult(strategy: .tlsRecordSNI, passed: total, total: total, latency: ms[0]),
             StrategyResult(strategy: .tlsRecordFirst, passed: total, total: total, latency: ms[1]),
             StrategyResult(strategy: .tlsRecordSNITCP, passed: total, total: total, latency: ms[2]),
             StrategyResult(strategy: .dnsOnly, passed: dnsOnly, total: total, latency: dnsOnly > 0 ? ms[3] : nil)]
        }
        let discord = ServiceScan(service: .discord, systemAddresses: block, encryptedAddresses: ["162.159.138.232"],
                                  dns: .wrongAddress, direct: .dpi, directDetail: "TCP: bağlandı (13 ms) · TLS: bağlantı kesildi",
                                  profiles: profiles(4, [141, 93, 102, nil], dnsOnly: 0), recommended: .tlsRecordFirst)
        let roblox = ServiceScan(service: .roblox, systemAddresses: block, encryptedAddresses: ["128.116.13.3"],
                                 dns: .wrongAddress, direct: .dpi, directDetail: "TCP: bağlandı (65 ms) · TLS: bağlantı kesildi",
                                 profiles: profiles(5, [389, 338, 310, 323], dnsOnly: 1), recommended: .tlsRecordFirst)
        let health = HealthScan(interface: "en0", hasIPv6: false, internet: .connected(ms: 129), latencyMs: 14,
                                systemDNSMs: 34, provider: .cloudflare, encryptedDNS: .connected(ms: 67))
        return NetworkScanReport(date: Date(), networkKey: "onizleme", health: health, services: [discord, roblox], engineError: nil)
    }

    private static var health: EngineHealth? {
        let json = #"{"pid":1,"strategy":"tlsrec-sni","uptime":720,"active":9,"total":581,"failed":0,"desynced":40,"bytesUp":1527520,"bytesDown":679539812,"dnsOK":17,"dnsFail":0}"#
        return try? JSONDecoder().decode(EngineHealth.self, from: Data(json.utf8))
    }

    private static func report(discordOK: Bool, roblox: Bool, robloxPartial: Bool = false, date: Date = Date()) -> VerificationReport {
        let fail = "zaman aşımı (8 sn)"
        var results = [
            CheckResult(id: .web, ok: discordOK, detail: discordOK ? "HTTP 200" : fail, milliseconds: 38),
            CheckResult(id: .api, ok: discordOK, detail: discordOK ? "HTTP 200" : fail, milliseconds: 44),
            CheckResult(id: .gateway, ok: discordOK, detail: discordOK ? "hello alındı" : fail, milliseconds: 51),
            CheckResult(id: .cdn, ok: discordOK, detail: discordOK ? "HTTP 200" : fail, milliseconds: 40),
        ]
        if roblox {
            results += [
                CheckResult(id: .robloxWeb, ok: true, detail: "HTTP 200", milliseconds: 58),
                CheckResult(id: .robloxBootstrap, ok: true, detail: "HTTP 200", milliseconds: 61),
                CheckResult(id: .robloxAuth, ok: !robloxPartial, detail: robloxPartial ? fail : "HTTP 200", milliseconds: 63),
                CheckResult(id: .robloxGames, ok: true, detail: "HTTP 200", milliseconds: 66),
                CheckResult(id: .robloxCDN, ok: true, detail: "HTTP 200", milliseconds: 70),
            ]
        }
        results.append(CheckResult(id: .systemPath, ok: discordOK, detail: "", milliseconds: 38))
        return VerificationReport(results: results, date: date, robloxRequested: roblox)
    }
}
#endif
