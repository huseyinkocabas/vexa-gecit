// Throughput / latency comparison for Geçit. Does not change system settings.
//
// usage: swift Tools/Bench/bench.swift <bytes> <rounds> <enginePort>
//
// Modes per round (interleaved to spread out natural network fluctuation):
//   direct     – no proxy at all
//   pac        – CFNetwork evaluates the engine's PAC (exactly what browsers get);
//                non-Discord hosts must come out DIRECT
//   engine     – forced through the engine (needs --allow-any-host); measures the
//                engine's own copy overhead, as Discord downloads would see it
import Foundation

let args = CommandLine.arguments
let bytes = Int(args.count > 1 ? args[1] : "25000000")!
let rounds = Int(args.count > 2 ? args[2] : "3")!
let port = Int(args.count > 3 ? args[3] : "47321")!
let downURL = URL(string: "https://speed.cloudflare.com/__down?bytes=\(bytes)")!
let pingURL = URL(string: "https://speed.cloudflare.com/__down?bytes=0")!

func session(_ mode: String) -> URLSession {
    let c = URLSessionConfiguration.ephemeral
    c.urlCache = nil
    c.timeoutIntervalForResource = 300
    switch mode {
    case "direct":
        c.connectionProxyDictionary = [kCFNetworkProxiesHTTPEnable as String: 0, kCFNetworkProxiesHTTPSEnable as String: 0, kCFNetworkProxiesProxyAutoConfigEnable as String: 0]
    case "pac":
        c.connectionProxyDictionary = [kCFNetworkProxiesProxyAutoConfigEnable as String: 1,
                                       kCFNetworkProxiesProxyAutoConfigURLString as String: "http://127.0.0.1:\(port)/gecit.pac"]
    default:
        c.connectionProxyDictionary = [kCFNetworkProxiesHTTPSEnable as String: 1, kCFNetworkProxiesHTTPSProxy as String: "127.0.0.1", kCFNetworkProxiesHTTPSPort as String: port]
    }
    return URLSession(configuration: c)
}

func run(_ mode: String) async throws -> (mbps: Double, ttfbMs: Double) {
    let s = session(mode)
    defer { s.invalidateAndCancel() }
    // Fresh connection: time to first byte of a 0-byte response (TCP+TLS+HTTP).
    let t0 = Date()
    _ = try await s.data(from: pingURL)
    let ttfb = Date().timeIntervalSince(t0) * 1000
    let t1 = Date()
    let (data, _) = try await s.data(from: downURL)
    let secs = Date().timeIntervalSince(t1)
    precondition(data.count == bytes, "eksik veri \(data.count)")
    return (Double(bytes) * 8 / secs / 1_000_000, ttfb)
}

var results: [String: [(Double, Double)]] = [:]
let modes = args.count > 4 ? Array(args[4...]) : ["direct", "pac", "engine"]
let sema = DispatchSemaphore(value: 0)
Task {
    for r in 1...rounds {
        for m in (r % 2 == 0 ? modes.reversed() : modes) {
            do {
                let v = try await run(m)
                results[m, default: []].append(v)
                print(String(format: "tur %d %-7@ %7.1f Mbit/s  ilk-bayt %6.0f ms", r, m, v.mbps, v.ttfbMs))
            } catch {
                print("tur \(r) \(m) HATA: \(error.localizedDescription)")
            }
        }
    }
    print("--- medyan (\(rounds) tur, her biri \(bytes / 1_000_000) MB, sunucu speed.cloudflare.com)")
    for m in modes {
        let v = results[m] ?? []
        guard !v.isEmpty else { continue }
        let mb = v.map(\.0).sorted(), lt = v.map(\.1).sorted()
        print(String(format: "%-7@ %7.1f Mbit/s  ilk-bayt %6.0f ms  (aralık %.1f–%.1f)", m, mb[mb.count / 2], lt[lt.count / 2], mb.first!, mb.last!))
    }
    sema.signal()
}
sema.wait()
