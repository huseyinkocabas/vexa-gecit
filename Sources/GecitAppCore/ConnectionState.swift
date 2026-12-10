import Foundation

/// What the user sees. "Engine running" never implies working access; only a
/// verification report can move the state to `.partial` or `.verified`.
public enum ConnectionState: Equatable, Sendable {
    case off
    case installingHelper
    case starting
    case engineRunning
    case verifying
    case partial
    case verified
    case stopping
    case failed(String)

    public var isActive: Bool {
        switch self {
        case .off, .failed: false
        default: true
        }
    }

    public var isBusy: Bool {
        switch self {
        case .installingHelper, .starting, .verifying, .stopping: true
        default: false
        }
    }

    public var title: String {
        switch self {
        case .off: "Kapalı"
        case .installingHelper: "Yardımcı kuruluyor"
        case .starting: "Başlatılıyor"
        case .engineRunning: "Motor çalışıyor"
        case .verifying: "Bağlantı doğrulanıyor"
        case .partial: "Kısmi erişim"
        case .verified: "Erişim doğrulandı"
        case .stopping: "Durduruluyor"
        case .failed: "Müdahale gerekiyor"
        }
    }
}

public enum StateEvent: Equatable, Sendable {
    case startRequested
    case helperInstallStarted
    case engineReady
    case verificationStarted
    case verificationFinished(VerificationOutcome)
    case stopRequested
    case stopped
    case engineExited(restarting: Bool)
    case failure(String)
}

public enum StateMachine {
    /// Pure transition function; invalid events leave the state unchanged.
    public static func reduce(_ state: ConnectionState, _ event: StateEvent) -> ConnectionState {
        switch (state, event) {
        case (.off, .startRequested), (.failed, .startRequested):
            return .starting
        case (.starting, .helperInstallStarted):
            return .installingHelper
        case (.installingHelper, .engineReady), (.starting, .engineReady):
            return .engineRunning
        case (.engineRunning, .verificationStarted), (.partial, .verificationStarted), (.verified, .verificationStarted):
            return .verifying
        case (.verifying, .verificationFinished(let outcome)):
            switch outcome {
            case .verified: return .verified
            case .partial: return .partial
            case .failed(let why): return .failed(why)
            }
        case (_, .stopRequested) where state.isActive:
            return .stopping
        case (.stopping, .stopped), (.failed, .stopped), (.off, .stopped):
            return .off
        case (_, .engineExited(let restarting)) where state.isActive && state != .stopping:
            return restarting ? .starting : .failed("Motor beklenmedik şekilde kapandı.")
        case (_, .failure(let why)) where state != .off:
            return .failed(why)
        default:
            return state
        }
    }
}
