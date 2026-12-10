import Foundation

/// Proxy hedefleri için ad ve adres kuralları. Motor yalnızca loopback'te dinler ama
/// aynı Mac'teki her süreç ona bağlanabilir; bu yüzden yerel ağ ve loopback
/// hedeflerine aktarım yapılmaz (SSRF koruması).
public enum AddressPolicy {
    /// Ad sözdizimi: harf, rakam, '-', '_', '.' ve IPv6 için ':'. CR/LF, NUL, '#', '/', '@'
    /// gibi karakterler reddedilir. Uzunluk DNS sınırı olan 253 karakteri aşamaz.
    public static func isValidHostSyntax(_ host: String) -> Bool {
        guard !host.isEmpty, host.utf8.count <= 253 else { return false }
        return host.utf8.allSatisfy { b in
            (b >= 0x30 && b <= 0x39) || (b >= 0x41 && b <= 0x5A) || (b >= 0x61 && b <= 0x7A)
                || b == 0x2D || b == 0x2E || b == 0x5F || b == 0x3A
        }
    }

    /// `localhost` ve `*.localhost` her zaman loopback'e çözülür.
    public static func isLoopbackName(_ host: String) -> Bool {
        let h = host.lowercased().trimmingCharacters(in: CharacterSet(charactersIn: "."))
        return h == "localhost" || h.hasSuffix(".localhost")
    }

    /// Adres sabit bir IP ise ve loopback, özel ağ, bağlantı-yerel, CGNAT, çoklu yayın
    /// veya ayrılmış aralıktaysa true. IP olmayan metin için false döner.
    public static func isNonPublicAddress(_ text: String) -> Bool {
        var v4 = in_addr()
        if inet_pton(AF_INET, text, &v4) == 1 {
            return isNonPublicIPv4(UInt32(bigEndian: v4.s_addr))
        }
        var v6 = in6_addr()
        if inet_pton(AF_INET6, text, &v6) == 1 {
            let b = withUnsafeBytes(of: v6) { Array($0) }
            if b.allSatisfy({ $0 == 0 }) { return true }                              // ::
            if b[0..<15].allSatisfy({ $0 == 0 }) && b[15] == 1 { return true }       // ::1
            if b[0..<10].allSatisfy({ $0 == 0 }) && b[10] == 0xFF && b[11] == 0xFF { // ::ffff:a.b.c.d
                let v = UInt32(b[12]) << 24 | UInt32(b[13]) << 16 | UInt32(b[14]) << 8 | UInt32(b[15])
                return isNonPublicIPv4(v)
            }
            if b[0] & 0xFE == 0xFC { return true }                 // fc00::/7 ULA
            if b[0] == 0xFE && b[1] & 0xC0 == 0x80 { return true } // fe80::/10 bağlantı-yerel
            if b[0] == 0xFF { return true }                        // ff00::/8 çoklu yayın
            return false
        }
        return false
    }

    private static func isNonPublicIPv4(_ a: UInt32) -> Bool {
        func inRange(_ base: UInt32, _ bits: UInt32) -> Bool {
            let mask: UInt32 = bits == 0 ? 0 : ~UInt32(0) << (32 - bits)
            return a & mask == base & mask
        }
        return inRange(0x0000_0000, 8)      // 0.0.0.0/8
            || inRange(0x0A00_0000, 8)      // 10/8
            || inRange(0x6440_0000, 10)     // 100.64/10 CGNAT
            || inRange(0x7F00_0000, 8)      // 127/8
            || inRange(0xA9FE_0000, 16)     // 169.254/16
            || inRange(0xAC10_0000, 12)     // 172.16/12
            || inRange(0xC0A8_0000, 16)     // 192.168/16
            || inRange(0xE000_0000, 3)      // 224/4 çoklu yayın ve 240/4 ayrılmış
    }
}
