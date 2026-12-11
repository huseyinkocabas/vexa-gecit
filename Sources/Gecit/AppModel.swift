import AppKit
import Foundation
import Network
import GecitAppCore
import GecitCore

/// Orchestrates helper, engine, verification and recovery. All UI state lives here.
@MainActor
final class AppModel: ObservableObject {
    @Published private(set) var state: ConnectionState = .off
    @Published private(set) var report: VerificationReport?
    @Published private(set) var activeStrategy: Strategy?
    @Published private(set) var health: EngineHealth?
    @Published private(set) var trials: [ProfileTrial] = []
    @Published private(set) var note: String?
    @Published private(set) var helperInstalled = false
    @Published private(set) var recovering = true
    @Published private(set) var robloxInstalled = false
    @Published private(set) var activeRobloxStrategy: Strategy?
    @Published var robloxEnabled: Bool { didSet { defaults.set(robloxEnabled, forKey: "robloxEnabled") } }
    @Published var showAdvanced = false
    @Published var autoProfile: Bool { didSet { defaults.set(autoProfile, forKey: "autoProfile") } }
    @Published var manualStrategy: Strategy { didSet { defaults.set(manualStrategy.rawValue, forKey: "manualStrategy") } }
    @Published var provider: DoHProvider { didSet { defaults.set(provider.rawValue, forKey: "provider") } }

    private let defaults = UserDefaults.standard
    private let store = ProfileStore()
    private let helper = HelperClient()
    private let engine: EngineController
    let nativeRoblox: RobloxNativeController
    private let helperBinary: URL
    private let engineBinary: URL
    private var network = NetworkIdentity.current()
    private var pathMonitor: NWPathMonitor?
    private var timers: [Timer] = []
    private var crashTimes: [Date] = []
    private var operation: Task<Void, Never>?
    private var quitting = false

    init() {
        let dir = Bundle.main.executableURL!.deletingLastPathComponent()
        engineBinary = dir.appendingPathComponent("gecit-engine")
        engine = EngineController(binaryURL: engineBinary)
        let bridgeBinary = dir.appendingPathComponent("gecit-roblox-bridge")
        nativeRoblox = RobloxNativeController(engineBinary: FileManager.default.isExecutableFile(atPath: bridgeBinary.path) ? bridgeBinary : dir.appendingPathComponent("gecit-engine"))
        helperBinary = dir.appendingPathComponent("gecit-helper")
        autoProfile = defaults.object(forKey: "autoProfile") as? Bool ?? true
        manualStrategy = Strategy(rawValue: defaults.string(forKey: "manualStrategy") ?? "") ?? .tlsRecordSNI
        provider = DoHProvider(rawValue: defaults.string(forKey: "provider") ?? "") ?? .cloudflare
        AppLog.write("Geçit runtimeVersion=\(Gecit.appVersion) pid=\(getpid())")
        robloxEnabled = defaults.object(forKey: "robloxEnabled") as? Bool ?? true
        refreshRobloxInstallation()
        nativeRoblox.onDiagnostic = { AppLog.write($0.safeLogLine) }
        engine.onUnexpectedExit = { [weak self] code in
            Task { @MainActor in self?.engineCrashed(code: code) }
        }
        observeSystem()
        Task {
            await self.recoverLeftovers()
            self.recovering = false
            // Test hook: `open Geçit.app --args -GecitAutoStart YES` (argument domain only).
            if UserDefaults.standard.volatileDomain(forName: UserDefaults.argumentDomain)["GecitAutoStart"] != nil {
                self.start()
            }
        }
    }

    private func send(_ event: StateEvent) {
        let old = state
        state = StateMachine.reduce(state, event)
        if old != state { AppLog.write("durum: \(old.title) -> \(state.title) [\(event)]") }
    }

    // MARK: Start / stop

    func toggle() {
        if state.isActive { stop() } else { start() }
    }

    func start() {
        guard !quitting, !recovering, !state.isActive, operation == nil else { return }
        note = nil
        report = nil
        refreshRobloxInstallation()
        send(.startRequested)
        operation = Task {
            await runStart()
            operation = nil
        }
    }

    private func runStart() async {
        do {
            try await ensureHelper()
            try Task.checkCancellation()
            network = NetworkIdentity.current()
            let initial = autoProfile ? (store.lastGood(network: network.key) ?? Strategy.autoOrder[0]) : manualStrategy
            try await engine.start(strategy: initial, provider: provider, includeIPv6: network.hasGlobalIPv6, robloxEnabled: robloxEnabled, verboseLog: AppLog.engineVerboseEnabled ? AppLog.engineURL : nil)
            try Task.checkCancellation()
            send(.engineReady)
            activeStrategy = initial
            send(.verificationStarted)

            // Prove the engine path works before touching system settings.
            let chosen = try await selectProfile(startingWith: initial)
            activeStrategy = chosen
            if robloxEnabled { try await selectRobloxProfile(startingWith: chosen) }
            try Task.checkCancellation()

            _ = try await runBlocking { [helper, engine] in try helper.send(HelperRequest(op: .enable, port: engine.port)) }
            try Task.checkCancellation()
            AppLog.write("PAC etkin, port \(engine.port), profil \(chosen.rawValue)")
            startTimers()
            await waitForSystemPAC(port: engine.port)
            if robloxEnabled {
                await nativeRoblox.start(strategy: activeRobloxStrategy ?? chosen, provider: provider, includeIPv6: network.hasGlobalIPv6)
                try Task.checkCancellation()
            }
            await verify(attempts: 3)
        } catch is CancellationError {
            // stop() waits for this task before restoring settings and stopping the engine.
        } catch {
            guard !Task.isCancelled else { return }
            AppLog.write("başlatma hatası: \(error)")
            await fail("\(error)")
        }
    }

    /// macOS applies proxy changes asynchronously, and the first request after a PAC change
    /// waits for the PAC to load (measured ~3.5 s here). Wait for the setting to be visible,
    /// then make one warm-up request so verification measures steady state.
    private func waitForSystemPAC(port: UInt16) async {
        let expected = Gecit.pacURL(port: port)
        for _ in 0..<50 {
            if Task.isCancelled { return }
            if let d = CFNetworkCopySystemProxySettings()?.takeRetainedValue() as? [String: Any],
               (d[kCFNetworkProxiesProxyAutoConfigEnable as String] as? NSNumber)?.boolValue == true,
               d[kCFNetworkProxiesProxyAutoConfigURLString as String] as? String == expected { break }
            try? await Task.sleep(nanoseconds: 100_000_000)
        }
        let cfg = URLSessionConfiguration.ephemeral
        cfg.timeoutIntervalForRequest = 10
        let s = URLSession(configuration: cfg)
        defer { s.invalidateAndCancel() }
        let t = Date()
        let ok = (try? await s.data(from: Verifier.apiURL)) != nil
        AppLog.write("sistem PAC ısınma isteği: \(ok ? "ok" : "başarısız") \(Int(Date().timeIntervalSince(t) * 1000)) ms")
    }

    /// Tests profiles one at a time through the engine only. Returns the profile to use.
    private func selectProfile(startingWith initial: Strategy) async throws -> Strategy {
        let verifier = Verifier()
        let first = ProfileTrial(strategy: initial, report: VerificationReport(results: await verifier.discordChecks(route: .engine(port: engine.port))))
        try Task.checkCancellation()
        AppLog.write(first.report, label: "profil \(initial.rawValue) (motor yolu)")
        trials = [first]
        if first.fullyPassed || !autoProfile {
            if first.fullyPassed, autoProfile { store.save(initial, network: network.key) }
            return initial
        }
        for s in ProfileSelector.trialOrder(lastGood: nil) where s != initial {
            try Task.checkCancellation()
            try await engine.setStrategy(s)
            await engine.flushDNS()
            let trial = ProfileTrial(strategy: s, report: VerificationReport(results: await verifier.discordChecks(route: .engine(port: engine.port))))
            try Task.checkCancellation()
            AppLog.write(trial.report, label: "profil \(s.rawValue) (motor yolu)")
            trials.append(trial)
        }
        if let best = ProfileSelector.choose(trials) {
            try await engine.setStrategy(best)
            store.save(best, network: network.key)
            return best
        }
        // Nothing fully worked: keep the best partial one so the user still gets what works.
        if let partial = trials.max(by: { $0.passedCount < $1.passedCount }), partial.passedCount > 0 {
            try await engine.setStrategy(partial.strategy)
            note = "Hiçbir profil tüm kontrolleri geçmedi; en iyi sonuç veren profil kullanılıyor."
            return partial.strategy
        }
        store.forget(network: network.key)
        if robloxEnabled {
            try await engine.setStrategy(initial)
            note = "Discord motor testleri başarısız; Roblox ayrı deneniyor. Sonuçlar erişim kartında gösterilir."
            return initial
        }
        throw AppError.noWorkingProfile
    }

    /// Roblox trials never change Discord's working strategy or its saved profile.
    private func selectRobloxProfile(startingWith initial: Strategy) async throws {
        var best = initial
        var bestCount = -1
        let candidates = autoProfile ? [initial] + Strategy.autoOrder.filter { $0 != initial } : [initial]
        for candidate in candidates {
            try Task.checkCancellation()
            try await engine.setRobloxStrategy(candidate)
            let checks = await Verifier().robloxChecks(route: .engine(port: engine.port))
            try Task.checkCancellation()
            let count = checks.filter(\.ok).count
            AppLog.write(VerificationReport(results: checks), label: "Roblox profil \(candidate.rawValue) (motor yolu)")
            if count > bestCount { best = candidate; bestCount = count }
            if count == CheckID.robloxHTTPChecks.count { break }
        }
        try await engine.setRobloxStrategy(best)
        activeRobloxStrategy = best
    }

    private func refreshRobloxInstallation() {
        robloxInstalled = RobloxNativeController.installedURL != nil
    }

    func openRoblox() {
        guard robloxEnabled, state.isActive, !state.isBusy, operation == nil else { return }
        operation = Task {
            await nativeRoblox.start(strategy: activeRobloxStrategy ?? .tlsRecordSNI, provider: provider, includeIPv6: network.hasGlobalIPv6)
            operation = nil
        }
    }

    func stop() {
        guard state.isActive, state != .stopping else { return }
        let pending = operation
        pending?.cancel()
        send(.stopRequested)
        operation = Task {
            await pending?.value
            let restored = await teardown()
            if restored { send(.stopped) }
            else { state = .failed("Ağ ayarları geri alınamadı. 'Ağ ayarlarını onar'ı kullanın.") }
            operation = nil
        }
    }

    /// Reverts system settings first, then stops the engine.
    @discardableResult
    private func teardown() async -> Bool {
        stopTimers()
        let nativeRestored = await nativeRoblox.disable()
        let response = try? await runBlocking { [helper] in try helper.send(HelperRequest(op: .disable)) }
        // Yardımcıya ulaşılamasa bile sistemde Geçit'e ait PAC kalmadıysa geri alınacak bir şey yoktur.
        let restored = response != nil || !Self.systemPACIsOurs()
        if !restored {
            note = "Sistem proxy ayarı geri alınamadı. 'Ağ ayarlarını onar' düğmesini kullanın."
        }
        if !nativeRestored { note = "Roblox köprüsü geri alınamadı. Roblox'u kapatıp yeniden açın; Discord için sistem PAC geri alma işlemi ayrıca denendi." }
        helper.disconnect()
        engine.stop()
        health = nil
        activeStrategy = nil
        activeRobloxStrategy = nil
        report = nil
        return restored && nativeRestored
    }

    private func fail(_ why: String) async {
        await teardown()
        state = .failed(why)
    }

    /// Wait for in-flight helper mutations before restoring; AppKit keeps us alive.
    func shutdownForQuit() async -> Bool {
        quitting = true
        let pending = operation
        pending?.cancel()
        if state.isActive { send(.stopRequested) }
        await pending?.value
        let restored = await teardown()
        operation = nil
        if !restored {
            quitting = false
            state = .failed("Çıkış durduruldu: ağ ayarları geri alınamadı. 'Ağ ayarlarını onar'ı kullanın.")
            return false
        }
        state = .off
        return true
    }

    // MARK: Verification

    func verify(attempts: Int = 1) async {
        guard !Task.isCancelled, state.isActive, state != .stopping else { return }
        send(.verificationStarted)
        var r = await Verifier().fullReport(includeRoblox: robloxEnabled)
        AppLog.write(r, label: "doğrulama")
        var left = attempts - 1
        while left > 0, (r.discordOutcome != .verified || (robloxEnabled && !r.robloxHTTPPassed)), state == .verifying, !Task.isCancelled {
            // Transient: proxy change still propagating, or a single slow handshake.
            try? await Task.sleep(nanoseconds: 1_500_000_000)
            r = await Verifier().fullReport(includeRoblox: robloxEnabled)
            AppLog.write(r, label: "doğrulama (tekrar)")
            left -= 1
        }
        guard !Task.isCancelled, state == .verifying else { return }
        report = r
        send(.verificationFinished(r.outcome))
        if case .failed = state {
            await teardown()
        }
    }

    func testNow() {
        guard operation == nil, state == .verified || state == .partial || state == .engineRunning else { return }
        operation = Task { await verify(); operation = nil }
    }

    func retryProfiles() {
        guard operation == nil, state.isActive, !state.isBusy else { return }
        store.forget(network: network.key)
        operation = Task {
            send(.verificationStarted)
            do {
                let chosen = try await selectProfile(startingWith: Strategy.autoOrder[0])
                activeStrategy = chosen
                if robloxEnabled { try await selectRobloxProfile(startingWith: chosen) }
                try Task.checkCancellation()
                state = .engineRunning
                await verify()
            } catch {
                if !Task.isCancelled { await fail("\(error)") }
            }
            operation = nil
        }
    }

    // MARK: Helper

    private func ensureHelper() async throws {
        let version = await runBlocking { HelperClient.installedVersion() }
        if version == Gecit.Helper.version {
            helperInstalled = true
            return
        }
        send(.helperInstallStarted)
        try await runBlocking { [helperBinary] in try HelperInstaller.install(helperBinary: helperBinary) }
        helperInstalled = true
    }

    func uninstallHelper() {
        guard !quitting, !recovering, operation == nil, !state.isActive else { return }
        operation = Task {
            defer { operation = nil }
            do {
                try await runBlocking { try HelperInstaller.uninstall() }
                helperInstalled = false
                note = "Yardımcı servis kaldırıldı."
            } catch {
                note = "\(error)"
            }
        }
    }

    /// "Ağ ayarlarını onar": removes only settings that point at this app's PAC URL,
    /// and kills stray engine processes from earlier runs.
    func repair() {
        guard !recovering, operation == nil, !state.isBusy else { return }
        if state.isActive { stop(); return }
        operation = Task {
            defer { operation = nil }
            killStrayEngines()
            if await runBlocking({ HelperClient.installedVersion() }) != nil {
                let r = try? await runBlocking { try HelperClient().send(HelperRequest(op: .repair)) }
                note = r == nil ? "Onarım isteği başarısız oldu." :
                    (r!.services.isEmpty ? "Geçit'e ait kalmış bir ayar bulunamadı; ağ ayarları temiz." : "Geri alındı: \(r!.services.joined(separator: ", "))")
            } else if Self.systemPACIsOurs() {
                note = "Geçit'e ait PAC ayarı duruyor ama yardımcı servis yok. Başlat'a basıp Durdur deyin ya da Sistem Ayarları › Ağ › Proxy'lerden 'Otomatik proxy yapılandırması'nı kapatın."
            } else {
                note = "Geçit'e ait kalmış bir ayar bulunamadı; ağ ayarları temiz."
            }
        }
    }

    static func systemPACIsOurs() -> Bool {
        guard let dict = CFNetworkCopySystemProxySettings()?.takeRetainedValue() as? [String: Any] else { return false }
        let on = (dict[kCFNetworkProxiesProxyAutoConfigEnable as String] as? NSNumber)?.boolValue ?? false
        return on && Gecit.isOwnedPACURL(dict[kCFNetworkProxiesProxyAutoConfigURLString as String] as? String)
    }

    /// Yalnızca bu paketteki motor ikilisinden başlamış, sahipsiz kalmış süreçleri durdurur.
    /// Aynı adı taşıyan başka süreçlere (geliştirme sürümleri, Roblox köprüsü) dokunmaz.
    private func killStrayEngines() {
        let p = Process()
        let out = Pipe()
        p.executableURL = URL(fileURLWithPath: "/usr/bin/pgrep")
        p.arguments = ["-U", String(getuid()), "-x", "gecit-engine"]
        p.standardOutput = out
        p.standardError = FileHandle.nullDevice
        guard (try? p.run()) != nil else { return }
        let text = String(decoding: out.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
        p.waitUntilExit()
        let ownPath = engineBinary.resolvingSymlinksInPath().path
        let running = engine.processIdentifier
        for pid in text.split(whereSeparator: \.isNewline).compactMap({ Int32($0) }) where pid != running {
            var buf = [CChar](repeating: 0, count: 4096)
            guard proc_pidpath(pid, &buf, UInt32(buf.count)) > 0 else { continue }
            let path = URL(fileURLWithPath: String(cString: buf)).resolvingSymlinksInPath().path
            if path == ownPath { kill(pid, SIGTERM) }
        }
    }

    private func recoverLeftovers() async {
        killStrayEngines()
        let status = try? await runBlocking { try HelperClient().send(HelperRequest(op: .status)) }
        helperInstalled = status != nil
        if let status, status.pacActive {
            let repaired = try? await runBlocking { try HelperClient().send(HelperRequest(op: .repair)) }
            note = repaired != nil ? "Önceki çalışmadan kalan proxy ayarı temizlendi." : "Önceki proxy ayarı geri alınamadı; 'Ağ ayarlarını onar'ı kullanın."
        } else if status == nil, Self.systemPACIsOurs() {
            note = "Önceki çalışmadan kalan bir proxy ayarı var. 'Ağ ayarlarını onar'ı deneyin."
        }
    }

    // MARK: Supervision

    private func engineCrashed(code: Int32) {
        guard state.isActive, state != .stopping else { return }
        let pending = operation
        pending?.cancel()
        report = nil
        crashTimes = crashTimes.filter { $0.timeIntervalSinceNow > -60 } + [Date()]
        let restart = crashTimes.count <= 2
        send(.engineExited(restarting: restart))
        operation = Task {
            await pending?.value
            guard !Task.isCancelled, state != .stopping else { return }
            guard restart else {
                await fail("Motor 1 dakika içinde tekrar tekrar kapandı (kod \(code)). \(engine.lastLog)")
                operation = nil
                return
            }
            do {
                let s = activeStrategy ?? Strategy.autoOrder[0]
                try await engine.start(strategy: s, provider: provider, includeIPv6: network.hasGlobalIPv6, robloxEnabled: robloxEnabled, verboseLog: AppLog.engineVerboseEnabled ? AppLog.engineURL : nil)
                try Task.checkCancellation()
                if robloxEnabled { try await engine.setRobloxStrategy(activeRobloxStrategy ?? s) }
                send(.engineReady)
                _ = try await runBlocking { [helper, engine] in try helper.send(HelperRequest(op: .enable, port: engine.port)) }
                try Task.checkCancellation()
                startTimers()
                await waitForSystemPAC(port: engine.port)
                await verify()
            } catch {
                if !Task.isCancelled { await fail("Motor yeniden başlatılamadı: \(error)") }
            }
            operation = nil
        }
    }

    private func startTimers() {
        stopTimers()
        // Cheap local counters only; no network traffic.
        timers.append(Timer.scheduledTimer(withTimeInterval: 3, repeats: true) { [weak self] _ in
            Task { @MainActor in
                guard let self, self.state.isActive else { return }
                self.health = await self.engine.health()
                if self.robloxEnabled { await self.nativeRoblox.refresh() }
            }
        })
        // Lease keep-alive: if the helper restarted, re-apply (it reverted on its own).
        timers.append(Timer.scheduledTimer(withTimeInterval: 15, repeats: true) { [weak self] _ in
            Task { @MainActor in
                guard let self, self.operation == nil, self.state.isActive, !self.state.isBusy else { return }
                self.operation = Task {
                    defer { self.operation = nil }
                    let port = self.engine.port
                    let ok = try? await runBlocking { [helper = self.helper] in try helper.send(HelperRequest(op: .status)) }
                    guard !Task.isCancelled, self.state.isActive, self.state != .stopping else { return }
                    if ok?.pacActive != true {
                        _ = try? await runBlocking { [helper = self.helper] in try helper.send(HelperRequest(op: .enable, port: port)) }
                    }
                }
            }
        })
    }

    private func stopTimers() {
        timers.forEach { $0.invalidate() }
        timers.removeAll()
    }

    private func observeSystem() {
        let nc = NSWorkspace.shared.notificationCenter
        nc.addObserver(forName: NSWorkspace.didWakeNotification, object: nil, queue: .main) { [weak self] _ in
            Task { @MainActor in await self?.networkMayHaveChanged(reason: "uyanma", delay: 4) }
        }
        let monitor = NWPathMonitor()
        monitor.pathUpdateHandler = { [weak self] _ in
            Task { @MainActor in await self?.networkMayHaveChanged(reason: "ağ değişimi", delay: 2) }
        }
        monitor.start(queue: DispatchQueue(label: "gecit.path"))
        pathMonitor = monitor
    }

    private var reevaluating = false

    private func networkMayHaveChanged(reason: String, delay: Double) async {
        guard operation == nil, state == .verified || state == .partial || state == .engineRunning, !reevaluating else { return }
        reevaluating = true
        defer { reevaluating = false }
        try? await Task.sleep(nanoseconds: UInt64(delay * 1e9))
        guard operation == nil, state.isActive, !state.isBusy else { return }
        let now = NetworkIdentity.current()
        let changed = now != network
        if !changed && reason == "ağ değişimi" { return }
        network = now
        // Doğrulama ve başarısızlıkta yapılan teardown, operation üzerinden yürür; böylece
        // bu sırada basılan Başlat yeni motoru eski teardown'a öldürtmez.
        guard operation == nil else { return }
        let check = Task { [weak self] in
            guard let self else { return }
            await self.engine.flushDNS()
            await self.verify()
        }
        operation = check
        await check.value
        operation = nil
        if changed, autoProfile, state != .verified, state.isActive {
            note = "Ağ değişti (\(reason)); profiller yeniden deneniyor."
            retryProfiles()
        }
    }
}

enum AppError: Error, CustomStringConvertible {
    case noWorkingProfile

    var description: String {
        switch self {
        case .noWorkingProfile:
            "Hiçbir profil Discord'a ulaşamadı. Bu ağdaki engelleme, bu uygulamanın yerel yöntemleriyle aşılamıyor olabilir; Gelişmiş bölümündeki deneme sonuçlarına bakın."
        }
    }
}

/// Runs blocking work (sockets, osascript) off the main actor.
func runBlocking<T: Sendable>(_ work: @escaping @Sendable () throws -> T) async throws -> T {
    try await withCheckedThrowingContinuation { cont in
        DispatchQueue.global(qos: .userInitiated).async {
            cont.resume(with: Result { try work() })
        }
    }
}

func runBlocking<T: Sendable>(_ work: @escaping @Sendable () -> T) async -> T {
    await withCheckedContinuation { cont in
        DispatchQueue.global(qos: .userInitiated).async { cont.resume(returning: work()) }
    }
}
