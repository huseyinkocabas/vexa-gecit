import Foundation
import GecitCore

public struct ProfileTrial: Equatable, Sendable {
    public var strategy: Strategy
    public var report: VerificationReport

    public init(strategy: Strategy, report: VerificationReport) {
        self.strategy = strategy
        self.report = report
    }

    public var passedCount: Int {
        CheckID.discordChecks.filter { report.result($0)?.ok == true }.count
    }

    public var fullyPassed: Bool { passedCount == CheckID.discordChecks.count }
}

public enum ProfileSelector {
    /// Picks the least invasive profile that passed every Discord check.
    /// Among equals, lower latency wins; but a latency gain under `latencySlackMs` never
    /// justifies a more invasive strategy. Returns nil when nothing fully works.
    public static func choose(_ trials: [ProfileTrial], latencySlackMs: Int = 40) -> Strategy? {
        let latency = { (t: ProfileTrial) in t.report.medianLatency ?? Int.max / 2 }
        let full = trials.filter(\.fullyPassed).sorted {
            ($0.strategy.overheadRank, latency($0)) < ($1.strategy.overheadRank, latency($1))
        }
        guard var best = full.first else { return nil }
        for candidate in full.dropFirst() where candidate.strategy.overheadRank > best.strategy.overheadRank {
            // A more invasive strategy must be clearly faster to be preferred.
            if latency(candidate) + latencySlackMs < latency(best) { best = candidate }
        }
        return best.strategy
    }

    /// Order to try profiles in: the last known good first, then the default order.
    public static func trialOrder(lastGood: Strategy?) -> [Strategy] {
        guard let lastGood else { return Strategy.autoOrder }
        return [lastGood] + Strategy.autoOrder.filter { $0 != lastGood }
    }
}

/// Remembers the working profile per network (interface + gateway), in UserDefaults.
public final class ProfileStore: @unchecked Sendable {
    private let defaults: UserDefaults
    private let key = "gecit.profiles.v1"

    public init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
    }

    public func lastGood(network: String) -> Strategy? {
        guard let map = defaults.dictionary(forKey: key) as? [String: String], let raw = map[network] else { return nil }
        return Strategy(rawValue: raw)
    }

    public func save(_ strategy: Strategy, network: String) {
        var map = defaults.dictionary(forKey: key) as? [String: String] ?? [:]
        map[network] = strategy.rawValue
        defaults.set(map, forKey: key)
    }

    public func forget(network: String) {
        var map = defaults.dictionary(forKey: key) as? [String: String] ?? [:]
        map[network] = nil
        defaults.set(map, forKey: key)
    }
}
