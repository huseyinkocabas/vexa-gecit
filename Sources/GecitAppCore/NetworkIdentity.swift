import Foundation
import SystemConfiguration

/// A coarse, privacy-friendly key for "which network am I on": primary interface plus
/// router address. No SSID (that needs Location permission) and nothing leaves the Mac.
public enum NetworkIdentity {
    public struct Snapshot: Equatable, Sendable {
        public var interface: String?
        public var router: String?
        public var hasGlobalIPv6: Bool

        public var key: String { "\(interface ?? "?")|\(router ?? "?")" }
    }

    public static func current() -> Snapshot {
        var iface: String?, router: String?
        if let store = SCDynamicStoreCreate(nil, "gecit" as CFString, nil, nil),
           let v4 = SCDynamicStoreCopyValue(store, "State:/Network/Global/IPv4" as CFString) as? [String: Any] {
            iface = v4["PrimaryInterface"] as? String
            router = v4["Router"] as? String
        }
        return Snapshot(interface: iface, router: router, hasGlobalIPv6: hasGlobalIPv6(on: iface))
    }

    /// True only for a routable IPv6 address (2000::/3), not link-local or ULA.
    static func hasGlobalIPv6(on iface: String?) -> Bool {
        var head: UnsafeMutablePointer<ifaddrs>?
        guard getifaddrs(&head) == 0, let first = head else { return false }
        defer { freeifaddrs(head) }
        var p: UnsafeMutablePointer<ifaddrs>? = first
        while let cur = p {
            defer { p = cur.pointee.ifa_next }
            guard let sa = cur.pointee.ifa_addr, sa.pointee.sa_family == sa_family_t(AF_INET6) else { continue }
            if let iface, String(cString: cur.pointee.ifa_name) != iface { continue }
            let first = sa.withMemoryRebound(to: sockaddr_in6.self, capacity: 1) { $0.pointee.sin6_addr.__u6_addr.__u6_addr8.0 }
            if first & 0xE0 == 0x20 { return true }
        }
        return false
    }
}
