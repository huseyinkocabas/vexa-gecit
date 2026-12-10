import Foundation

/// A DPI bypass strategy the engine can actually apply. Ordered by overhead, cheapest first.
public enum Strategy: String, CaseIterable, Codable, Sendable {
    /// ClientHello split into two TLS records inside the SNI host name, sent in one write.
    case tlsRecordSNI = "tlsrec-sni"
    /// ClientHello split into two TLS records after the first handshake byte, one write.
    case tlsRecordFirst = "tlsrec-1"
    /// SNI record split, and the two records also go out as separate TCP segments.
    case tlsRecordSNITCP = "tlsrec-sni-tcp"
    /// No tampering: only correct DNS. Useful as a baseline when DPI is not the problem.
    case dnsOnly = "dns-only"

    public var title: String {
        switch self {
        case .tlsRecordSNI: "TLS kayıt bölme (SNI)"
        case .tlsRecordFirst: "TLS kayıt bölme (baş)"
        case .tlsRecordSNITCP: "TLS kayıt + TCP bölme"
        case .dnsOnly: "Yalnızca DNS düzeltme"
        }
    }

    public var detail: String {
        switch self {
        case .tlsRecordSNI: "İlk ClientHello iki TLS kaydına bölünür; tek yazma, ek bekleme yok."
        case .tlsRecordFirst: "Bölme noktası el sıkışmanın ilk baytı; tek yazma, ek bekleme yok."
        case .tlsRecordSNITCP: "Kayıtlar ayrı TCP segmentleriyle gönderilir; bağlantı başına ~10 ms ek."
        case .dnsOnly: "Paketlere dokunulmaz; motorun kapsadığı hizmet adları şifreli DNS ile çözülür."
        }
    }

    /// Lower is cheaper. Used to prefer the least invasive working profile.
    public var overheadRank: Int {
        switch self {
        case .dnsOnly: 0
        case .tlsRecordSNI: 1
        case .tlsRecordFirst: 1
        case .tlsRecordSNITCP: 2
        }
    }

    /// Profiles tried by the automatic selector, in order.
    public static let autoOrder: [Strategy] = [.tlsRecordSNI, .tlsRecordFirst, .tlsRecordSNITCP, .dnsOnly]
}

public enum DoHProvider: String, CaseIterable, Codable, Sendable {
    case cloudflare
    case google

    public var title: String {
        switch self {
        case .cloudflare: "Cloudflare (1.1.1.1)"
        case .google: "Google (8.8.8.8)"
        }
    }

    /// Addressed by IP so bootstrapping never touches the poisoned system resolver.
    public var endpoints: [URL] {
        switch self {
        case .cloudflare: [URL(string: "https://1.1.1.1/dns-query")!, URL(string: "https://1.0.0.1/dns-query")!]
        case .google: [URL(string: "https://8.8.8.8/dns-query")!, URL(string: "https://8.8.4.4/dns-query")!]
        }
    }
}
