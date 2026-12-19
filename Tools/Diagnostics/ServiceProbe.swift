import Foundation
import AppKit
import GecitAppCore
import GecitCore

/// Account-free checks through a disposable engine. Never installs the helper or
/// changes system proxies, DNS, routes or firewall rules.
@main
struct ServiceProbe {
    @MainActor static func main() async {
        let arguments = CommandLine.arguments
        if arguments.dropFirst() == ["--native-smoke"] {
            await nativeSmoke()
            return
        }
        if arguments.dropFirst() == ["--scan"] {
            await scan()
            return
        }
        if arguments.count == 3, arguments[1] == "--update-check" {
            // Yalnızca okuma: GitHub'dan en son sürümü sorar, hiçbir şey indirmez.
            do {
                let info = try await UpdateChecker(repository: arguments[2]).latest()
                print("en son sürüm: \(info.version) (\(info.name))\nsayfa: \(info.pageURL.absoluteString)\nbu sürümden yeni mi (\(Gecit.appVersion)): \(UpdateChecker.isNewer(info.version, than: Gecit.appVersion))")
            } catch {
                print("denetlenemedi: \(error)")
                exit(1)
            }
            return
        }
        if arguments.dropFirst() == ["--tls-check"] {
            await tlsCheck()
            return
        }
        if arguments.dropFirst() == ["--roblox-logs"] {
            do {
                let events = RobloxLogReader().latestSnapshot()
                let encoder = JSONEncoder()
                encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
                encoder.dateEncodingStrategy = .iso8601
                print(String(decoding: try encoder.encode(events), as: UTF8.self))
            } catch { print("Roblox tanılama özeti oluşturulamadı."); exit(1) }
            return
        }
        let strategy: Strategy
        if arguments.count == 3, arguments[1] == "--strategy", let selected = Strategy(rawValue: arguments[2]) {
            strategy = selected
        } else if arguments.count == 1 {
            strategy = .tlsRecordSNI
        } else {
            print("Kullanım: gecit-probe [--scan | --tls-check | --roblox-logs | --native-smoke | --strategy \(Strategy.allCases.map(\.rawValue).joined(separator: "|"))]")
            exit(2)
        }
        let binary = URL(fileURLWithPath: arguments[0]).standardizedFileURL
            .deletingLastPathComponent().appendingPathComponent("gecit-engine")
        let engine = EngineController(binaryURL: binary)
        var passed = false
        do {
            try await engine.start(strategy: strategy, provider: .cloudflare, includeIPv6: false, robloxEnabled: true)
            let verifier = Verifier()
            async let discord = verifier.discordChecks(route: .engine(port: engine.port))
            async let roblox = verifier.robloxChecks(route: .engine(port: engine.port))
            let results = await discord + roblox
            passed = results.allSatisfy(\.ok)
            let output: [String: Any] = [
                "date": ISO8601DateFormatter().string(from: Date()),
                "route": "explicit_engine", "strategy": strategy.rawValue,
                "results": results.map { result -> [String: Any] in
                    ["id": result.id.rawValue, "ok": result.ok, "detail": result.detail,
                     "milliseconds": result.milliseconds.map { $0 as Any } ?? NSNull()]
                },
                "nativeLogin": "not_tested", "gameLaunch": "not_tested", "gameUDP": "not_tested",
                "systemPAC": "not_tested", "systemSettingsChanged": false,
            ]
            let data = try JSONSerialization.data(withJSONObject: output, options: [.prettyPrinted, .sortedKeys])
            print(String(decoding: data, as: UTF8.self))
        } catch {
            print("Erişim testi çalıştırılamadı: \(error)")
        }
        engine.stop()
        exit(passed ? 0 : 1)
    }

    /// "Ağımı Tara" ile aynı ölçümler; sistem ayarlarına dokunmaz. Adresler ekrana yazılır, dosyaya yazılmaz.
    @MainActor private static func scan() async {
        let binary = URL(fileURLWithPath: CommandLine.arguments[0]).standardizedFileURL
            .deletingLastPathComponent().appendingPathComponent("gecit-engine")
        let started = Date()
        let report = await NetworkScanner(engineBinary: binary, provider: .cloudflare).run(services: [.discord, .roblox]) { step, fraction in
            print(String(format: "[%3.0f%%] %@", fraction * 100, step))
        }
        let h = report.health
        print("--- ağ sağlığı (\(Int(Date().timeIntervalSince(started))) sn) ---")
        print("arayüz: \(h.interface ?? "-")  ipv6: \(h.hasIPv6)")
        print("internet: \(h.internet.title)  gecikme: \(h.latencyMs.map { "\($0) ms" } ?? "-")  sistem dns: \(h.systemDNSMs.map { "\($0) ms" } ?? "yanıt yok")  şifreli dns: \(h.encryptedDNS.title)")
        for s in report.services {
            print("--- \(s.service.title) ---")
            print("sistem dns: \(s.systemAddresses)  şifreli dns: \(s.encryptedAddresses)")
            print("dns: \(s.dns.title)  doğrudan: \(s.direct.title)  (\(s.directDetail))")
            for r in s.profiles { print("  \(r.strategy.rawValue): \(r.passed)/\(r.total) \(r.latency.map { "\($0) ms" } ?? "")") }
            print("öneri: \(s.recommended?.title ?? "-")")
            print("özet: \(s.summary)")
        }
        if let e = report.engineError { print("motor hatası: \(e)") }
        print("günlük satırı: \(report.logLine)")
    }

    /// Bağlantı sınıflandırmasının kendisini dener: doğru ad, yanlış ad ve kapalı port.
    @MainActor private static func tlsCheck() async {
        let ip = NetworkScanner.getaddrinfoV4("www.apple.com").0?.first ?? "17.253.144.10"
        let good = await NetworkScanner.connect(ip: ip, port: 443, tlsName: "www.apple.com", timeout: 5)
        let wrong = await NetworkScanner.connect(ip: ip, port: 443, tlsName: "example.org", timeout: 5)
        let closed = await NetworkScanner.connect(ip: "127.0.0.1", port: 9, tlsName: nil, timeout: 3)
        let blackhole = await NetworkScanner.connect(ip: "10.255.255.1", port: 443, tlsName: nil, timeout: 3)
        print("doğru ad: \(good)\nyanlış ad: \(wrong)\nkapalı port: \(closed)\nyanıtsız adres: \(blackhole)")
    }

    /// Explicit diagnostic action: briefly launches a fresh Player, observes only
    /// sanitized networking evidence, then closes only that newly launched process.
    @MainActor private static func nativeSmoke() async {
        guard NSRunningApplication.runningApplications(withBundleIdentifier: "com.roblox.RobloxPlayer").isEmpty else {
            print(#"{"status":"skipped","reason":"Roblox zaten açık; yeni uygulama başlatılmadı","nativeLogin":"not_tested","gameUDP":"not_tested"}"#)
            exit(2)
        }
        let directory = URL(fileURLWithPath: CommandLine.arguments[0]).standardizedFileURL.deletingLastPathComponent()
        let discord = EngineController(binaryURL: directory.appendingPathComponent("gecit-engine"))
        let bridgeBinary = directory.appendingPathComponent("gecit-roblox-bridge")
        let native = RobloxNativeController(engineBinary: FileManager.default.isExecutableFile(atPath: bridgeBinary.path) ? bridgeBinary : directory.appendingPathComponent("gecit-engine"))
        var passed = false
        do {
            try await discord.start(strategy: .tlsRecordSNI, provider: .cloudflare, includeIPv6: false)
            async let checks = Verifier().discordChecks(route: .engine(port: discord.port))
            await native.start(strategy: .tlsRecordSNI, provider: .cloudflare, includeIPv6: false)
            // Some regional backend requests start ~35 seconds after bootstrap.
            try await Task.sleep(nanoseconds: 45_000_000_000)
            await native.refresh()
            let status = native.state
            let stages = native.stages
            let errors = native.diagnostics.filter(\.isFailure)
            let results = await checks
            let restored = await native.disable()
            let output: [String: Any] = [
                "nativeState": status.rawValue, "nativeStageRequests": stages,
                "nativeFailures": errors.map { ["stage": $0.stage.rawValue, "transport": $0.transport.rawValue, "cause": $0.cause.rawValue,
                                                 "service": $0.service?.rawValue ?? "unknown"] },
                "discord": results.map { ["check": $0.id.rawValue, "ok": $0.ok] as [String: Any] },
                "bypassAcknowledged": restored,
                "nativeLogin": "not_tested", "gameLaunch": "not_tested", "gameUDP": "not_tested",
                "systemPAC": "not_tested", "systemSettingsChanged": false,
            ]
            print(String(decoding: try JSONSerialization.data(withJSONObject: output, options: [.prettyPrinted, .sortedKeys]), as: UTF8.self))
            passed = status == .proxyObserved && results.allSatisfy(\.ok) && restored
                && !errors.contains { $0.cause == .tlsVerificationFailed || $0.cause == .tlsHandshakeFailed }
        } catch {
            print("Native tanılama tamamlanamadı; oturum ve oyun sonucu yok.")
        }
        if let pid = native.managedProcessID { NSRunningApplication(processIdentifier: pid)?.terminate() }
        _ = await native.disable()
        discord.stop()
        exit(passed ? 0 : 1)
    }
}
