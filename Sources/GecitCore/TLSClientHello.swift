import Foundation

/// Minimal parser for the first TLS record a client sends, plus the record-split transform.
public enum TLSClientHello {
    public static let recordHeaderLength = 5
    public static let maxRecordBody = 16_384 + 2048

    public enum Inspection: Equatable {
        /// Not a TLS handshake record; pass bytes through unchanged.
        case notTLS
        /// Looks like TLS but more bytes are needed to hold the whole record.
        case needMore(total: Int)
        /// A complete first record of `length` bytes (header included).
        case complete(length: Int)
    }

    public static func inspect(_ data: [UInt8]) -> Inspection {
        guard let first = data.first else { return .needMore(total: recordHeaderLength) }
        guard first == 0x16 else { return .notTLS }
        if data.count >= 2, data[1] != 0x03 { return .notTLS }
        guard data.count >= recordHeaderLength else { return .needMore(total: recordHeaderLength) }
        let bodyLength = Int(data[3]) << 8 | Int(data[4])
        guard bodyLength > 0, bodyLength <= maxRecordBody else { return .notTLS }
        let total = recordHeaderLength + bodyLength
        return data.count >= total ? .complete(length: total) : .needMore(total: total)
    }

    /// Byte range of the SNI host name inside `record` (header included), if present.
    public static func sniRange(in record: [UInt8]) -> Range<Int>? {
        var p = recordHeaderLength
        func need(_ n: Int) -> Bool { p + n <= record.count }
        func u8() -> Int { defer { p += 1 }; return Int(record[p]) }
        func u16() -> Int { defer { p += 2 }; return Int(record[p]) << 8 | Int(record[p + 1]) }

        guard need(4), record[p] == 0x01 else { return nil }   // handshake type ClientHello
        p += 4                                                 // type + uint24 length
        guard need(2 + 32 + 1) else { return nil }
        p += 2 + 32                                            // legacy_version + random
        let sid = u8(); guard need(sid) else { return nil }; p += sid
        guard need(2) else { return nil }
        let suites = u16(); guard need(suites) else { return nil }; p += suites
        guard need(1) else { return nil }
        let comp = u8(); guard need(comp) else { return nil }; p += comp
        guard need(2) else { return nil }
        let extLength = u16()
        let extEnd = min(record.count, p + extLength)
        while p + 4 <= extEnd {
            let type = u16(), len = u16()
            guard p + len <= extEnd else { return nil }
            if type == 0x0000 {
                // server_name_list: uint16 len, then (type u8, len u16, name)
                guard len >= 5, record[p + 2] == 0x00 else { return nil }
                let nameLen = Int(record[p + 3]) << 8 | Int(record[p + 4])
                let start = p + 5
                guard nameLen > 0, start + nameLen <= p + len else { return nil }
                return start..<(start + nameLen)
            }
            p += len
        }
        return nil
    }

    /// Re-frames one handshake record as two records split at `bodyOffset` (relative to the
    /// record body). Returns nil when the offset is unusable, so callers can fall back.
    public static func splitRecord(_ record: [UInt8], bodyOffset: Int) -> (first: [UInt8], second: [UInt8])? {
        let bodyLength = record.count - recordHeaderLength
        guard bodyLength >= 2, bodyOffset > 0, bodyOffset < bodyLength else { return nil }
        let body = record[recordHeaderLength...]
        let split = body.startIndex + bodyOffset
        func frame(_ part: ArraySlice<UInt8>) -> [UInt8] {
            [record[0], record[1], record[2], UInt8(part.count >> 8), UInt8(part.count & 0xFF)] + part
        }
        return (frame(body[..<split]), frame(body[split...]))
    }

    /// The split point for a strategy, relative to the record body.
    public static func splitOffset(for strategy: Strategy, record: [UInt8]) -> Int? {
        switch strategy {
        case .dnsOnly:
            return nil
        case .tlsRecordFirst:
            return 1
        case .tlsRecordSNI, .tlsRecordSNITCP:
            // Two bytes into the host name, so no single record carries the full name.
            guard let sni = sniRange(in: record) else { return 1 }
            return sni.lowerBound - recordHeaderLength + min(2, sni.count - 1)
        }
    }
}
