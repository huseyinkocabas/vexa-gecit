import Foundation
import SystemConfiguration
import GecitCore

/// Reads and writes only the PAC fields of each network service's proxy settings.
enum ProxySettings {
    struct Service {
        let id: String
        let name: String
        let state: ProxyState
    }

    enum Failure: Error, CustomStringConvertible {
        case prefs(String)
        var description: String { switch self { case .prefs(let m): m } }
    }

    /// Runs `body` with a locked preferences session and commits + applies if it returns true.
    private static func withPrefs(_ body: (SCPreferences) throws -> Bool) throws {
        guard let prefs = SCPreferencesCreate(nil, "gecit-helper" as CFString, nil) else {
            throw Failure.prefs("SCPreferencesCreate başarısız")
        }
        guard SCPreferencesLock(prefs, true) else { throw Failure.prefs("tercihler kilitlenemedi: \(String(cString: SCErrorString(SCError())))") }
        defer { SCPreferencesUnlock(prefs) }
        guard try body(prefs) else { return }
        guard SCPreferencesCommitChanges(prefs) else { throw Failure.prefs("kaydedilemedi: \(String(cString: SCErrorString(SCError())))") }
        guard SCPreferencesApplyChanges(prefs) else { throw Failure.prefs("uygulanamadı: \(String(cString: SCErrorString(SCError())))") }
    }

    private static func proxies(of service: SCNetworkService) -> SCNetworkProtocol? {
        SCNetworkServiceCopyProtocol(service, kSCNetworkProtocolTypeProxies)
    }

    private static func state(of proto: SCNetworkProtocol) -> ProxyState {
        let cfg = SCNetworkProtocolGetConfiguration(proto) as? [String: Any] ?? [:]
        return PACConfiguration.state(cfg)
    }

    private static func enabledServices(_ prefs: SCPreferences) -> [SCNetworkService] {
        (SCNetworkServiceCopyAll(prefs) as? [SCNetworkService] ?? []).filter { SCNetworkServiceGetEnabled($0) }
    }

    static func list() throws -> [Service] {
        var out: [Service] = []
        try withPrefs { prefs in
            for svc in enabledServices(prefs) {
                guard let proto = proxies(of: svc), let id = SCNetworkServiceGetServiceID(svc) as String? else { continue }
                out.append(Service(id: id, name: (SCNetworkServiceGetName(svc) as String?) ?? id, state: state(of: proto)))
            }
            return false
        }
        return out
    }

    /// Points every enabled service at `url`. Returns snapshots of what was there before.
    /// An existing snapshot for a service (we already own it) is kept so the original survives.
    static func apply(url: String, existing: [String: ServiceSnapshot], persist: ([String: ServiceSnapshot]) throws -> Void) throws -> [ServiceSnapshot] {
        // Keep snapshots for services disabled or removed since the first enable.
        var journal = existing
        var applied: [ServiceSnapshot] = []
        try withPrefs { prefs in
            var changed = false
            for svc in enabledServices(prefs) {
                guard let proto = proxies(of: svc), let id = SCNetworkServiceGetServiceID(svc) as String? else { continue }
                let name = (SCNetworkServiceGetName(svc) as String?) ?? id
                let current = state(of: proto)
                if let prior = existing[id], current.pacEnabled, Gecit.isOwnedPACURL(current.pacURL) {
                    journal[id] = ServiceSnapshot(serviceID: id, name: name, previousPACEnabled: prior.previousPACEnabled, previousPACURL: prior.previousPACURL, appliedURL: url, previousPACEnabledPresent: prior.previousPACEnabledPresent)
                } else if current.pacEnabled, Gecit.isOwnedPACURL(current.pacURL) {
                    // Ours from a run whose snapshot was lost; the safe "previous" is off.
                    journal[id] = ServiceSnapshot(serviceID: id, name: name, previousPACEnabled: false, previousPACURL: nil, appliedURL: url)
                } else {
                    journal[id] = ServiceSnapshot(serviceID: id, name: name, previousPACEnabled: current.pacEnabled, previousPACURL: current.pacURL, appliedURL: url, previousPACEnabledPresent: current.pacEnabledPresent)
                }
                applied.append(journal[id]!)
                if current.pacEnabled && current.pacURL == url { continue }
                let cfg = PACConfiguration.setting(ProxyState(pacEnabled: true, pacURL: url),
                                                   in: SCNetworkProtocolGetConfiguration(proto) as? [String: Any] ?? [:])
                guard SCNetworkProtocolSetConfiguration(proto, cfg as CFDictionary) else {
                    throw Failure.prefs("\(name): ayar yazılamadı")
                }
                changed = true
            }
            // Journal must be durably written BEFORE committing any system change.
            try persist(journal)
            return changed
        }
        return applied
    }

    /// Undoes only our own change on each service, according to `RestorePolicy`.
    @discardableResult
    static func restore(snapshots: [String: ServiceSnapshot]) throws -> [String] {
        var touched: [String] = []
        try withPrefs { prefs in
            for svc in SCNetworkServiceCopyAll(prefs) as? [SCNetworkService] ?? [] {
                guard let proto = proxies(of: svc), let id = SCNetworkServiceGetServiceID(svc) as String? else { continue }
                let name = (SCNetworkServiceGetName(svc) as String?) ?? id
                var cfg = SCNetworkProtocolGetConfiguration(proto) as? [String: Any] ?? [:]
                switch RestorePolicy.action(current: state(of: proto), snapshot: snapshots[id]) {
                case .leave:
                    continue
                case .clearOwned:
                    cfg = PACConfiguration.setting(ProxyState(pacEnabled: false, pacURL: nil), in: cfg)
                case .restore(let previous):
                    cfg = PACConfiguration.setting(previous, in: cfg)
                }
                guard SCNetworkProtocolSetConfiguration(proto, cfg as CFDictionary) else {
                    throw Failure.prefs("\(name): geri alınamadı")
                }
                touched.append(name)
            }
            return !touched.isEmpty
        }
        return touched
    }
}
