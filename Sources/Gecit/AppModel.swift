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
    @Published var robloxEnabled: Bool {
        didSet {
            defaults.set(robloxEnabled, forKey: "robloxEnabled")
            if oldValue != robloxEnabled { servicesChanged() }
        }
    }
    /// Discord kapatılırsa adları PAC'e girmez ve motor tarafından taşınmaz.
    @Published var discordEnabled: Bool {
        didSet {
            defaults.set(discordEnabled, forKey: "discordEnabled")
            if oldValue != discordEnabled { servicesChanged() }
        }
    }
    /// Bağlantının ilk doğrulandığı an; arayüzdeki "· 12 dk" süresi buradan hesaplanır.
    @Published private(set) var connectedSince: Date?
    @Published private(set) var launchingDiscord = false
    /// Ayrıntılı motor kaydı (~/Library/Logs/Gecit/motor.log); bir sonraki Başlat'ta geçerli olur.
    @Published var verboseEngineLog: Bool { didSet { defaults.set(verboseEngineLog, forKey: "AyrintiliMotorKaydi") } }
    @Published var autoProfile: Bool { didSet { defaults.set(autoProfile, forKey: "autoProfile") } }
    @Published var manualStrategy: Strategy { didSet { defaults.set(manualStrategy.rawValue, forKey: "manualStrategy") } }
    @Published var provider: DoHProvider { didSet { defaults.set(provider.rawValue, forKey: "provider") } }
    /// Mac açılınca Geçit'i aç: ~/Library/LaunchAgents içindeki tanım dosyasının varlığından okunur.
    @Published private(set) var launchAtLogin = false
    @Published private(set) var launchAtLoginError: String?

    /// "Ağımı Tara": son sonuç yalnızca bellekte tutulur.
    @Published private(set) var scanReport: NetworkScanReport?
    @Published private(set) var scanning = false
    @Published private(set) var scanStep = ""
    @Published private(set) var scanProgress = 0.0
    /// "Uygula" ile kaydedilen profil; yeni taramada sıfırlanır.
    @Published private(set) var scanApplied: Strategy?
    private var scanTask: Task<Void, Never>?

    /// Güncelleme denetimi: günde bir kez GitHub'a en son sürüm sorulur. Kapatılabilir.
    @Published var checkUpdates: Bool {
        didSet {
            defaults.set(checkUpdates, forKey: "GuncellemeDenetle")
            if checkUpdates { checkForUpdatesIfDue() } else { availableUpdate = nil }
        }
    }
    @Published private(set) var availableUpdate: ReleaseInfo?
    @Published private(set) var updateStatus: String?
    @Published private(set) var checkingUpdate = false
    private let updateChecker = UpdateChecker()
    var updateCheckConfigured: Bool { updateChecker.isConfigured }

    private let defaults = UserDefaults.standard
    private let store = ProfileStore()
    private let loginLauncher = LoginLauncher()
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

    convenience init() { self.init(sideEffects: true) }

    /// sideEffects: false yalnızca geliştirme önizlemesi içindir: günlük, ağ izleme,
    /// yardımcı ve motor temizliği çalışmaz; sistem ayarlarına dokunulmaz.
    init(sideEffects: Bool) {
        let dir = Bundle.main.executableURL!.deletingLastPathComponent()
        engineBinary = dir.appendingPathComponent("gecit-engine")
        engine = EngineController(binaryURL: engineBinary)
        let bridgeBinary = dir.appendingPathComponent("gecit-roblox-bridge")
        nativeRoblox = RobloxNativeController(engineBinary: FileManager.default.isExecutableFile(atPath: bridgeBinary.path) ? bridgeBinary : dir.appendingPathComponent("gecit-engine"))
        helperBinary = dir.appendingPathComponent("gecit-helper")
        autoProfile = defaults.object(forKey: "autoProfile") as? Bool ?? true
        manualStrategy = Strategy(rawValue: defaults.string(forKey: "manualStrategy") ?? "") ?? .tlsRecordSNI
        provider = DoHProvider(rawValue: defaults.string(forKey: "provider") ?? "") ?? .cloudflare
        robloxEnabled = defaults.object(forKey: "robloxEnabled") as? Bool ?? true
        discordEnabled = defaults.object(forKey: "discordEnabled") as? Bool ?? true
        verboseEngineLog = defaults.bool(forKey: "AyrintiliMotorKaydi")
        checkUpdates = defaults.object(forKey: "GuncellemeDenetle") as? Bool ?? true
        guard sideEffects else { return }
        AppLog.write("Geçit runtimeVersion=\(Gecit.appVersion) pid=\(getpid())")
        keepLoginLauncherPathCurrent()
        refreshRobloxInstallation()
        nativeRoblox.onDiagnostic = { AppLog.write($0.safeLogLine) }
        engine.onUnexpectedExit = { [weak self] code in
            Task { @MainActor in self?.engineCrashed(code: code) }
        }
        observeSystem()
        Task {
            await self.recoverLeftovers()
            self.recovering = false
            // Test hook: `open 'Vexa Geçit.app' --args -GecitAutoStart YES` (argument domain only).
            if UserDefaults.standard.volatileDomain(forName: UserDefaults.argumentDomain)["GecitAutoStart"] != nil {
                self.start()
            }
        }
        // Açılıştan biraz sonra, sonra her 6 saatte bir: süresi geldiyse denetle (en fazla günde bir).
        Task { [weak self] in
            try? await Task.sleep(nanoseconds: 8_000_000_000)
            while !Task.isCancelled {
                self?.checkForUpdatesIfDue()
                try? await Task.sleep(nanoseconds: 6 * 3600 * 1_000_000_000)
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
        guard hasService else {
            note = "En az bir hizmet seçin."
            return
        }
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
            try await engine.start(strategy: initial, provider: provider, includeIPv6: network.hasGlobalIPv6, discordEnabled: discordEnabled, robloxEnabled: robloxEnabled, verboseLog: engineLogURL)
            try Task.checkCancellation()
            send(.engineReady)
            activeStrategy = initial
            send(.verificationStarted)

            // Prove the engine path works before touching system settings.
            // Discord kapalıysa Discord profil denemesi yapılmaz; Roblox kendi profilini seçer.
            let chosen = discordEnabled ? try await selectProfile(startingWith: initial) : initial
            activeStrategy = discordEnabled ? chosen : nil
            if !discordEnabled { trials = [] }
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
        let ok = (try? await s.data(from: discordEnabled ? Verifier.apiURL : Verifier.robloxWebURL)) != nil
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

    // MARK: Mac açılınca başlat

    func refreshLaunchAtLogin() {
        launchAtLogin = loginLauncher.isEnabled
    }

    func setLaunchAtLogin(_ on: Bool) {
        launchAtLoginError = nil
        do {
            if on {
                try loginLauncher.enable(appPath: Bundle.main.bundlePath)
            } else {
                try loginLauncher.disable()
            }
            AppLog.write("Mac açılınca başlat: \(on ? "açık" : "kapalı")")
        } catch {
            launchAtLoginError = on ? "Açılış kaydı eklenemedi: \(error.localizedDescription)"
                                    : "Açılış kaydı kaldırılamadı: \(error.localizedDescription)"
            AppLog.write("Mac açılınca başlat değiştirilemedi: \(error.localizedDescription)")
        }
        refreshLaunchAtLogin()
    }

    /// Geçit başka bir klasöre taşındıysa açılış kaydını yeni yola günceller.
    private func keepLoginLauncherPathCurrent() {
        do {
            if try loginLauncher.updatePathIfMoved(currentAppPath: Bundle.main.bundlePath) {
                AppLog.write("Mac açılınca başlat: uygulama yolu güncellendi")
            }
        } catch {
            AppLog.write("Mac açılınca başlat: yol güncellenemedi: \(error.localizedDescription)")
        }
        refreshLaunchAtLogin()
    }

    func openRoblox() {
        guard robloxEnabled, state.isActive, !state.isBusy, operation == nil else { return }
        operation = Task {
            await nativeRoblox.start(strategy: activeRobloxStrategy ?? .tlsRecordSNI, provider: provider, includeIPv6: network.hasGlobalIPv6)
            operation = nil
        }
    }

    var hasService: Bool { discordEnabled || robloxEnabled }

    private var engineLogURL: URL? { verboseEngineLog ? AppLog.engineURL : nil }

    /// Bağlantı açıkken hizmet seçimi değişirse PAC ve motor kapsamı yeniden kurulur.
    private func servicesChanged() {
        guard !quitting, state.isActive, state != .stopping else { return }
        stop()
        let stopping = operation
        Task {
            await stopping?.value
            if hasService, state == .off { start() }
        }
    }

    /// Hata ekranındaki halka: ayarlar zaten geri alındı, yalnızca kapalı duruma döner.
    func dismissFailure() {
        guard case .failed = state, operation == nil else { return }
        state = .off
    }

    static var discordInstalled: Bool {
        NSWorkspace.shared.urlForApplication(withBundleIdentifier: DiscordLaunch.bundleID) != nil
    }

    static var discordRunning: Bool {
        !NSRunningApplication.runningApplications(withBundleIdentifier: DiscordLaunch.bundleID).isEmpty
    }

    /// Discord'u bu motora yönlendirilmiş olarak açar; açıksa önce kapatır (onay arayüzde alınır).
    func openDiscord() {
        guard discordEnabled, state.isActive, !state.isBusy, !launchingDiscord,
              let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: DiscordLaunch.bundleID) else { return }
        let port = engine.port
        launchingDiscord = true
        Task {
            defer { launchingDiscord = false }
            let running = NSRunningApplication.runningApplications(withBundleIdentifier: DiscordLaunch.bundleID)
            running.forEach { $0.terminate() }
            for _ in 0..<80 where running.contains(where: { !$0.isTerminated }) {
                try? await Task.sleep(nanoseconds: 100_000_000)
            }
            guard running.allSatisfy(\.isTerminated) else {
                note = "Discord kapanmadı. Discord'dan tamamen çıkıp (⌘Q) yeniden deneyin."
                return
            }
            let configuration = NSWorkspace.OpenConfiguration()
            configuration.arguments = DiscordLaunch.arguments(port: port)
            configuration.environment = DiscordLaunch.environment(port: port)
            configuration.activates = true
            do {
                _ = try await NSWorkspace.shared.openApplication(at: url, configuration: configuration)
                AppLog.write("Discord Geçit ile açıldı, port \(port)")
                note = "Discord Vexa Geçit ile açıldı. Vexa Geçit'i durdurursan Discord doğrudan bağlantıya döner."
            } catch {
                note = "Discord açılamadı: \(error.localizedDescription)"
            }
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
        connectedSince = nil
        return restored && nativeRestored
    }

    private func fail(_ why: String) async {
        await teardown()
        state = .failed(why)
    }

    /// Wait for in-flight helper mutations before restoring; AppKit keeps us alive.
    func shutdownForQuit() async -> Bool {
        quitting = true
        cancelScan()
        await scanTask?.value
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
        var r = await Verifier().fullReport(includeDiscord: discordEnabled, includeRoblox: robloxEnabled)
        AppLog.write(r, label: "doğrulama")
        var left = attempts - 1
        while left > 0, ((discordEnabled && r.discordOutcome != .verified) || (robloxEnabled && !r.robloxHTTPPassed)), state == .verifying, !Task.isCancelled {
            // Transient: proxy change still propagating, or a single slow handshake.
            try? await Task.sleep(nanoseconds: 1_500_000_000)
            r = await Verifier().fullReport(includeDiscord: discordEnabled, includeRoblox: robloxEnabled)
            AppLog.write(r, label: "doğrulama (tekrar)")
            left -= 1
        }
        guard !Task.isCancelled, state == .verifying else { return }
        report = r
        send(.verificationFinished(r.outcome))
        if case .failed = state {
            await teardown()
            // Hata ekranı ve Tanılama hangi kontrolün geçmediğini göstermeye devam etsin.
            report = r
        } else if connectedSince == nil {
            connectedSince = Date()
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
                let chosen = discordEnabled ? try await selectProfile(startingWith: Strategy.autoOrder[0]) : Strategy.autoOrder[0]
                activeStrategy = discordEnabled ? chosen : nil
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

    // MARK: Ağımı Tara

    var canScan: Bool { !scanning && !recovering && !quitting && hasService && !state.isBusy }

    func startScan() {
        guard canScan else { return }
        let services: [ScanService] = (discordEnabled ? [.discord] : []) + (robloxEnabled ? [.roblox] : [])
        let scanner = NetworkScanner(engineBinary: engineBinary, provider: provider)
        scanning = true
        scanApplied = nil
        scanProgress = 0
        scanStep = "Hazırlanıyor"
        AppLog.write("ağ taraması başladı: \(services.map(\.rawValue).joined(separator: ","))")
        scanTask = Task {
            let report = await scanner.run(services: services) { [weak self] step, fraction in
                self?.scanStep = step
                self?.scanProgress = fraction
            }
            if Task.isCancelled {
                AppLog.write("ağ taraması durduruldu")
            } else {
                scanReport = report
                AppLog.write("ağ taraması: \(report.logLine)")
            }
            scanning = false
            scanTask = nil
        }
    }

    func cancelScan() {
        scanTask?.cancel()
    }

    /// Taramanın önerdiği Discord profili; Roblox profili her başlatmada kendiliğinden seçilir.
    var scanRecommendation: Strategy? { scanReport?.service(.discord)?.recommended }

    /// Bu ağ için şu an kullanılan ya da kayıtlı Discord profili.
    var currentProfileForNetwork: Strategy? {
        if state.isActive, discordEnabled, let activeStrategy { return activeStrategy }
        if !autoProfile { return manualStrategy }
        return store.lastGood(network: NetworkIdentity.current().key)
    }

    /// Önerilen profili bu ağ için kaydeder; elle seçim açıksa onu da değiştirir. Geçit açıksa
    /// çalışan motor hemen bu profile geçer ve bağlantı yeniden doğrulanır.
    func applyScanRecommendation() {
        guard let report = scanReport, let s = scanRecommendation else { return }
        store.save(s, network: report.networkKey)
        if !autoProfile { manualStrategy = s }
        scanApplied = s
        AppLog.write("ağ taraması önerisi uygulandı: \(s.rawValue)")
        guard state.isActive, discordEnabled, activeStrategy != s, operation == nil, !state.isBusy else { return }
        operation = Task {
            do {
                try await engine.setStrategy(s)
                await engine.flushDNS()
                activeStrategy = s
                await verify()
            } catch {
                if !Task.isCancelled { await fail("\(error)") }
            }
            operation = nil
        }
    }

    // MARK: Güncelleme

    private var lastUpdateCheck: Date? { defaults.object(forKey: "SonGuncellemeDenetimi") as? Date }

    func checkForUpdatesIfDue() {
        guard checkUpdates, updateChecker.isConfigured, UpdateChecker.isDue(lastCheck: lastUpdateCheck) else { return }
        checkForUpdates(manual: false)
    }

    /// manual: Ayarlar'daki "Şimdi denetle"; sonuç her durumda kullanıcıya yazılır.
    func checkForUpdates(manual: Bool) {
        guard !checkingUpdate, updateChecker.isConfigured, manual || checkUpdates else { return }
        checkingUpdate = true
        if manual { updateStatus = nil }
        let checker = updateChecker
        Task {
            defer { checkingUpdate = false }
            do {
                let info = try await checker.latest()
                defaults.set(Date(), forKey: "SonGuncellemeDenetimi")
                if UpdateChecker.isNewer(info.version, than: Gecit.appVersion) {
                    if availableUpdate?.version != info.version { AppLog.write("yeni sürüm var: \(info.version)") }
                    availableUpdate = info
                    updateStatus = "Yeni sürüm var: \(info.version)"
                } else {
                    availableUpdate = nil
                    updateStatus = "Güncelsin (\(Gecit.appVersion))."
                }
            } catch {
                // Otomatik denetimde sessiz kalınır; ağ yoksa ertesi denemede tekrar sorulur.
                if manual { updateStatus = "Denetlenemedi: \(error is UpdateChecker.Failure ? "\(error)" : error.localizedDescription)" }
                AppLog.write("güncelleme denetlenemedi: \(error)")
            }
        }
    }

    /// Ana ekrandaki şeridin "Sonra"sı: bu sürüm için şerit bir daha gösterilmez (Ayarlar'da kalır).
    func dismissUpdate() {
        guard let v = availableUpdate?.version else { return }
        defaults.set(v, forKey: "GecilenSurum")
        objectWillChange.send()
    }

    var showUpdateBanner: Bool {
        guard let v = availableUpdate?.version else { return false }
        return defaults.string(forKey: "GecilenSurum") != v
    }

    func openUpdatePage() {
        guard let url = availableUpdate?.pageURL else { return }
        NSWorkspace.shared.open(url)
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
        // Onarım sahipsiz motorları durdurur; taramanın geçici motoru da bunlardan sayılırdı.
        guard !recovering, operation == nil, !state.isBusy, !scanning else { return }
        if state.isActive { stop(); return }
        operation = Task {
            defer { operation = nil }
            killStrayEngines()
            if await runBlocking({ HelperClient.installedVersion() }) != nil {
                let r = try? await runBlocking { try HelperClient().send(HelperRequest(op: .repair)) }
                note = r == nil ? "Onarım isteği başarısız oldu." :
                    (r!.services.isEmpty ? "Vexa Geçit'e ait kalmış bir ayar bulunamadı; ağ ayarları temiz." : "Geri alındı: \(r!.services.joined(separator: ", "))")
            } else if Self.systemPACIsOurs() {
                note = "Vexa Geçit'e ait PAC ayarı duruyor ama yardımcı servis yok. Başlat'a basıp Durdur deyin ya da Sistem Ayarları › Ağ › Proxy'lerden 'Otomatik proxy yapılandırması'nı kapatın."
            } else {
                note = "Vexa Geçit'e ait kalmış bir ayar bulunamadı; ağ ayarları temiz."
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
                try await engine.start(strategy: s, provider: provider, includeIPv6: network.hasGlobalIPv6, discordEnabled: discordEnabled, robloxEnabled: robloxEnabled, verboseLog: engineLogURL)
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
            "Hiçbir profil Discord'a ulaşamadı. Bu ağdaki engelleme, bu uygulamanın yerel yöntemleriyle aşılamıyor olabilir; Ayarlar'daki profil denemelerine bakın."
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

#if DEBUG
extension AppModel {
    /// Yalnızca geliştirme önizlemesi: arayüzü sahte bir durumla çizer, hiçbir işlem başlatmaz.
    func setPreviewState(_ state: ConnectionState, report: VerificationReport?, connectedSince: Date? = nil,
                         note: String? = nil, health: EngineHealth? = nil, trials: [ProfileTrial] = [],
                         activeStrategy: Strategy? = nil, helperInstalled: Bool = true) {
        recovering = false
        self.state = state
        self.report = report
        self.connectedSince = connectedSince
        self.note = note
        self.health = health
        self.trials = trials
        self.activeStrategy = activeStrategy
        self.helperInstalled = helperInstalled
    }

    /// Yalnızca geliştirme önizlemesi: "Ağımı Tara" ekranını sahte bir sonuçla çizer.
    func setPreviewUpdate(_ info: ReleaseInfo?, status: String? = nil) {
        availableUpdate = info
        updateStatus = status
    }

    func setPreviewScan(_ report: NetworkScanReport?, scanning: Bool = false, step: String = "", progress: Double = 0) {
        scanReport = report
        self.scanning = scanning
        scanStep = step
        scanProgress = progress
    }
}
#endif
