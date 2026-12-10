import Foundation

/// Newline-delimited JSON spoken over the helper's Unix socket.
/// The helper accepts nothing beyond these operations.
public enum HelperOp: String, Codable, Sendable {
    case hello
    case enable
    case disable
    case status
    case repair
}

public struct HelperRequest: Codable, Sendable, Equatable {
    public var op: HelperOp
    public var port: UInt16?

    public init(op: HelperOp, port: UInt16? = nil) {
        self.op = op
        self.port = port
    }
}

public struct HelperResponse: Codable, Sendable, Equatable {
    public var ok: Bool
    public var version: String
    public var error: String?
    /// True when at least one network service currently points at our PAC URL.
    public var pacActive: Bool
    /// Network service names whose proxy settings we changed (names only, for the UI).
    public var services: [String]

    public init(ok: Bool, version: String = Gecit.Helper.version, error: String? = nil, pacActive: Bool = false, services: [String] = []) {
        self.ok = ok
        self.version = version
        self.error = error
        self.pacActive = pacActive
        self.services = services
    }
}

/// What the helper remembers per network service so it can undo exactly its own change.
public struct ServiceSnapshot: Codable, Sendable, Equatable {
    public var serviceID: String
    public var name: String
    public var previousPACEnabled: Bool
    public var previousPACURL: String?
    public var appliedURL: String
    /// nil for version-1 journals; otherwise preserves absence of the enable field.
    public var previousPACEnabledPresent: Bool?

    public init(serviceID: String, name: String, previousPACEnabled: Bool, previousPACURL: String?, appliedURL: String, previousPACEnabledPresent: Bool? = nil) {
        self.serviceID = serviceID
        self.name = name
        self.previousPACEnabled = previousPACEnabled
        self.previousPACURL = previousPACURL
        self.appliedURL = appliedURL
        self.previousPACEnabledPresent = previousPACEnabledPresent
    }
}

public struct ProxyState: Equatable, Sendable {
    public var pacEnabled: Bool
    public var pacURL: String?
    public var pacEnabledPresent: Bool

    public init(pacEnabled: Bool, pacURL: String?, pacEnabledPresent: Bool = true) {
        self.pacEnabled = pacEnabled
        self.pacURL = pacURL
        self.pacEnabledPresent = pacEnabledPresent
    }
}

/// Change only the two PAC fields, preserving manual proxies, SOCKS, bypass lists
/// and every other field. Kept pure so round trips can be tested without privileges.
public enum PACConfiguration {
    public static let enableKey = "ProxyAutoConfigEnable"
    public static let urlKey = "ProxyAutoConfigURLString"

    public static func state(_ configuration: [String: Any]) -> ProxyState {
        ProxyState(pacEnabled: (configuration[enableKey] as? NSNumber)?.boolValue ?? false,
                   pacURL: configuration[urlKey] as? String,
                   pacEnabledPresent: configuration[enableKey] != nil)
    }

    public static func setting(_ state: ProxyState, in configuration: [String: Any]) -> [String: Any] {
        var result = configuration
        if state.pacEnabledPresent { result[enableKey] = state.pacEnabled ? 1 : 0 }
        else { result.removeValue(forKey: enableKey) }
        if let url = state.pacURL { result[urlKey] = url }
        else { result.removeValue(forKey: urlKey) }
        return result
    }
}

/// Pure restore policy, kept separate from SystemConfiguration so it can be unit tested.
public enum RestorePolicy {
    public enum Action: Equatable {
        /// Put back what the user had before we touched the service.
        case restore(ProxyState)
        /// Someone changed the setting after us; leave it alone.
        case leave
        /// Our URL is there but we have no snapshot (e.g. lost state); just turn ours off.
        case clearOwned
    }

    public static func action(current: ProxyState, snapshot: ServiceSnapshot?) -> Action {
        guard current.pacEnabled, Gecit.isOwnedPACURL(current.pacURL) else { return .leave }
        guard let snapshot else { return .clearOwned }
        // The journal precedes the preferences commit. A crash during a port change
        // can leave the old owned URL present; keep the original setting in that case.
        return .restore(ProxyState(pacEnabled: snapshot.previousPACEnabled, pacURL: snapshot.previousPACURL,
                                   pacEnabledPresent: snapshot.previousPACEnabledPresent ?? true))
    }
}
