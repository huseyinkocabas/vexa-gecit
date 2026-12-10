import Foundation

/// Just enough RFC 1035 wire format for A/AAAA lookups over DoH (RFC 8484).
public enum DNSMessage {
    public enum RecordType: UInt16, Sendable {
        case a = 1
        case aaaa = 28
    }

    public struct Answer: Equatable, Sendable {
        public let address: String
        public let ttl: UInt32
    }

    public enum ParseError: Error, Equatable {
        case truncated
        case badPointer
        case responseCode(Int)
    }

    /// DoH recommends id 0 so responses are cache friendly.
    public static func query(name: String, type: RecordType, id: UInt16 = 0) -> [UInt8] {
        var out: [UInt8] = [UInt8(id >> 8), UInt8(id & 0xFF), 0x01, 0x00, 0, 1, 0, 0, 0, 0, 0, 0]
        for label in name.split(separator: ".") where !label.isEmpty {
            let bytes = Array(label.utf8.prefix(63))
            out.append(UInt8(bytes.count))
            out += bytes
        }
        out += [0, UInt8(type.rawValue >> 8), UInt8(type.rawValue & 0xFF), 0, 1]
        return out
    }

    public static func parse(_ msg: [UInt8], type: RecordType) throws -> [Answer] {
        guard msg.count >= 12 else { throw ParseError.truncated }
        let rcode = Int(msg[3] & 0x0F)
        guard rcode == 0 else { throw ParseError.responseCode(rcode) }
        let qd = Int(msg[4]) << 8 | Int(msg[5])
        let an = Int(msg[6]) << 8 | Int(msg[7])
        var p = 12

        func skipName() throws {
            var hops = 0
            while true {
                guard p < msg.count else { throw ParseError.truncated }
                let len = Int(msg[p])
                if len == 0 { p += 1; return }
                if len & 0xC0 == 0xC0 {
                    guard p + 1 < msg.count else { throw ParseError.truncated }
                    p += 2; return
                }
                guard len & 0xC0 == 0 else { throw ParseError.badPointer }
                p += 1 + len
                hops += 1
                if hops > 128 { throw ParseError.badPointer }
            }
        }

        for _ in 0..<qd {
            try skipName()
            p += 4
        }
        var answers: [Answer] = []
        for _ in 0..<an {
            try skipName()
            guard p + 10 <= msg.count else { throw ParseError.truncated }
            let rtype = UInt16(msg[p]) << 8 | UInt16(msg[p + 1])
            let ttl = UInt32(msg[p + 4]) << 24 | UInt32(msg[p + 5]) << 16 | UInt32(msg[p + 6]) << 8 | UInt32(msg[p + 7])
            let rdlen = Int(msg[p + 8]) << 8 | Int(msg[p + 9])
            p += 10
            guard p + rdlen <= msg.count else { throw ParseError.truncated }
            let rdata = Array(msg[p..<(p + rdlen)])
            p += rdlen
            if rtype == type.rawValue, let addr = format(rdata, type: type) {
                answers.append(Answer(address: addr, ttl: ttl))
            }
        }
        return answers
    }

    static func format(_ rdata: [UInt8], type: RecordType) -> String? {
        switch type {
        case .a:
            guard rdata.count == 4 else { return nil }
            return rdata.map(String.init).joined(separator: ".")
        case .aaaa:
            guard rdata.count == 16 else { return nil }
            var addr = in6_addr()
            withUnsafeMutableBytes(of: &addr) { $0.copyBytes(from: rdata) }
            var buf = [CChar](repeating: 0, count: Int(INET6_ADDRSTRLEN))
            guard inet_ntop(AF_INET6, &addr, &buf, socklen_t(buf.count)) != nil else { return nil }
            return String(cString: buf)
        }
    }
}
