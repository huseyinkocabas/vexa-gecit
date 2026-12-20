import AppKit
import Combine
import Foundation
import GecitCore

public enum RobloxNativeState: String, Sendable {
    case idle, unavailable, starting, restartRequired, launched, proxyObserved, bypass, failed
    public var title: String {
        switch self {
        case .idle: "Uygulama henüz Vexa Geçit ile başlatılmadı"
        case .unavailable: "Roblox Player kurulu bulunamadı"
        case .starting: "Roblox uygulaması başlatılıyor"
        case .restartRequired: "Açık Roblox için yeniden başlatma gerekiyor"
        case .launched: "Uygulama başlatıldı; proxy kullanımı bekleniyor"
        case .proxyObserved: "Uygulamanın yerel proxy kullanımı gözlendi"
        case .bypass: "Destek durduruldu; uygulama normal ağ yolunu kullanıyor"
        case .failed: "Uygulama bağlantısı doğrulanamadı"
        }
    }
}

/// The bridge belongs to one Roblox PID. Stop/quit switches it to direct relay
/// rather than leaving Roblox pointed at a dead port. No global environment edits.
@MainActor
public final class RobloxNativeController: ObservableObject {
    @Published public private(set) var state: RobloxNativeState = .idle
    @Published public private(set) var diagnostics: [RobloxDiagnostic] = []
    @Published public private(set) var historical = true
    @Published public private(set) var message: String?
    @Published public private(set) var stages: [String: Int] = [:]
    public var onDiagnostic: ((RobloxDiagnostic) -> Void)?
    private let binary: URL
    private let reader: RobloxLogReader
    private var bridge: EngineController?
    private var application: NSRunningApplication?
    private var enabled = false
    private var lastNativeRequests = 0
    private var requestsBeforeCurrentProcess = 0
    public var managedProcessID: Int32? {
        synchronizeApplication()
        return application?.isTerminated == false ? application?.processIdentifier : nil
    }

    @discardableResult
    private func synchronizeApplication() -> Bool {
        guard let previous = application, previous.isTerminated,
              let successor = NSRunningApplication.runningApplications(withBundleIdentifier: "com.roblox.RobloxPlayer").first(where: { !$0.isTerminated }) else { return false }
        application = successor
        requestsBeforeCurrentProcess = lastNativeRequests
        if enabled { state = .launched }
        return true
    }

    public init(engineBinary: URL, reader: RobloxLogReader = RobloxLogReader()) {
        self.binary = engineBinary
        self.reader = reader
        diagnostics = reader.latestSnapshot()
        reader.beginSession()
    }

    public static var installedURL: URL? {
        NSWorkspace.shared.urlForApplication(withBundleIdentifier: "com.roblox.RobloxPlayer")
            ?? [URL(fileURLWithPath: "/Applications/Roblox.app"), FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Applications/Roblox.app")]
                .first { Bundle(url: $0)?.bundleIdentifier == "com.roblox.RobloxPlayer" }
    }

    public func start(strategy: Strategy, provider: DoHProvider, includeIPv6: Bool) async {
        guard !Task.isCancelled else { return }
        synchronizeApplication()
        message = nil
        if let bridge, let application, !application.isTerminated {
            do {
                try await bridge.setRobloxStrategy(strategy)
                try await bridge.attachNativeClient(pid: application.processIdentifier)
                try Task.checkCancellation()
                try await bridge.setNativeActive(true)
                enabled = true
                state = .launched
            } catch {
                state = .failed
                message = "Roblox köprüsü etkinleştirilemedi. Roblox'u kapatıp Vexa Geçit ile yeniden açın."
            }
            return
        }
        bridge?.stop()
        bridge = nil
        application = nil
        guard let url = Self.installedURL else { state = .unavailable; return }
        // An already running process ignores new launch environment variables.
        guard NSRunningApplication.runningApplications(withBundleIdentifier: "com.roblox.RobloxPlayer").isEmpty else {
            state = .restartRequired
            message = "Açık Roblox'un ortamı değiştirilemez. Roblox'tan normal biçimde çıkıp 'Roblox'u Vexa Geçit ile aç'a basın."
            return
        }
        state = .starting
        reader.beginSession()
        diagnostics = []
        historical = false
        stages = [:]
        requestsBeforeCurrentProcess = 0
        lastNativeRequests = 0
        let engine = EngineController(binaryURL: binary)
        do {
            try await engine.start(strategy: strategy, provider: provider, includeIPv6: includeIPv6,
                                   robloxEnabled: true, nativeBridge: true)
            try Task.checkCancellation()
            bridge = engine
            let configuration = NSWorkspace.OpenConfiguration()
            configuration.environment = RobloxProxyEnvironment.overrides(port: engine.port)
            configuration.activates = true
            configuration.createsNewApplicationInstance = false
            let launched: NSRunningApplication = try await withCheckedThrowingContinuation { continuation in
                NSWorkspace.shared.openApplication(at: url, configuration: configuration) { app, error in
                    if let app { continuation.resume(returning: app) }
                    else { continuation.resume(throwing: error ?? URLError(.cannotOpenFile)) }
                }
            }
            application = launched
            // Register even if Stop arrived during LaunchServices: this keeps the
            // relay alive in bypass mode for this exact process during cleanup.
            try await engine.attachNativeClient(pid: launched.processIdentifier)
            if Task.isCancelled {
                _ = await disable()
                return
            }
            enabled = true
            state = .launched
        } catch {
            if application == nil { engine.stop(); bridge = nil }
            else { try? await engine.setNativeActive(false) }
            enabled = false
            state = .failed
            message = "Roblox başlatma veya köprü kaydı başarısız. Roblox'u kapatıp yeniden deneyin."
            emit(.init(stage: .launch, transport: .process, cause: .connectionFailed))
        }
    }

    @discardableResult
    public func disable() async -> Bool {
        enabled = false
        synchronizeApplication()
        guard let bridge else { return true }
        if application?.isTerminated != false {
            bridge.stop()
            self.bridge = nil
            application = nil
            state = .idle
            return true
        }
        do {
            try await bridge.setNativeActive(false)
            state = .bypass
            return true
        } catch {
            state = .failed
            message = "Roblox köprüsüne ulaşılamadı. Normal ağ yoluna dönmek için Roblox'u kapatıp yeniden açın."
            return false
        }
    }

    public func refresh() async {
        for event in reader.poll() { emit(event) }
        guard let bridge else { return }
        if synchronizeApplication(), let pid = application?.processIdentifier {
            try? await bridge.attachNativeClient(pid: pid)
        }
        if application?.isTerminated == true {
            bridge.stop(); self.bridge = nil; application = nil
            state = .idle
            return
        }
        if let health = await bridge.health() {
            stages = health.nativeStages ?? [:]
            lastNativeRequests = health.nativeRequests ?? 0
            if enabled, lastNativeRequests > requestsBeforeCurrentProcess { state = .proxyObserved }
        } else if enabled {
            state = .failed
            message = "Roblox yerel köprüsü yanıt vermiyor."
        }
    }

    private func emit(_ event: RobloxDiagnostic) {
        // Collapse repeated errors, retaining stage/cause and not the raw source.
        if let last = diagnostics.last, last.stage == event.stage, last.cause == event.cause, last.code == event.code, last.service == event.service { return }
        diagnostics = Array((diagnostics + [event]).suffix(20))
        onDiagnostic?(event)
    }
}
