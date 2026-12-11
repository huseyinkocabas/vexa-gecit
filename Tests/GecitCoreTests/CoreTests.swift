import Foundation
import JavaScriptCore
import Testing
@testable import GecitCore

// MARK: Fixtures

/// Builds a structurally valid TLS 1.2-framed ClientHello with an SNI extension.
func makeClientHello(host: String, padding: Int = 0) -> [UInt8] {
    func u16(_ v: Int) -> [UInt8] { [UInt8(v >> 8 & 0xFF), UInt8(v & 0xFF)] }
    let name = Array(host.utf8)
    let sniEntry: [UInt8] = [0x00] + u16(name.count) + name
    let sniExt: [UInt8] = u16(0x0000) + u16(sniEntry.count + 2) + u16(sniEntry.count) + sniEntry
    let alpn: [UInt8] = u16(0x0010) + u16(5) + u16(3) + [2] + Array("h2".utf8)
    let pad: [UInt8] = padding > 0 ? u16(0x0015) + u16(padding) + [UInt8](repeating: 0, count: padding) : []
    let exts = alpn + sniExt + pad
    var body: [UInt8] = [0x03, 0x03] + [UInt8](repeating: 0xAB, count: 32)
    body += [32] + [UInt8](repeating: 0xCD, count: 32)            // session id
    body += u16(4) + [0x13, 0x01, 0x13, 0x02]                      // cipher suites
    body += [1, 0]                                                 // compression
    body += u16(exts.count) + exts
    let handshake: [UInt8] = [0x01, 0, UInt8(body.count >> 8), UInt8(body.count & 0xFF)] + body
    return [0x16, 0x03, 0x01] + u16(handshake.count) + handshake
}

// MARK: Domains & PAC

@Suite struct DomainTests {
    @Test func matchesDiscordAndSubdomains() {
        #expect(DiscordDomains.matches("discord.com"))
        #expect(DiscordDomains.matches("GATEWAY.discord.gg"))
        #expect(DiscordDomains.matches("cdn.discordapp.com."))
        #expect(DiscordDomains.matches("brazil1234.discord.media"))
    }

    @Test func rejectsLookalikes() {
        #expect(!DiscordDomains.matches("xdiscord.com"))
        #expect(!DiscordDomains.matches("discord.com.evil.net"))
        #expect(!DiscordDomains.matches("example.com"))
    }

    @Test func pacRoutesOnlyDiscordAndFallsBackDirect() throws {
        let ctx = try #require(JSContext())
        // Minimal PAC runtime: dnsDomainIs is a plain suffix test per the PAC spec.
        ctx.evaluateScript("function dnsDomainIs(h, d) { return h.length >= d.length && h.substring(h.length - d.length) == d; }")
        ctx.evaluateScript(PAC.script(port: 47321))
        func route(_ host: String) -> String {
            ctx.objectForKeyedSubscript("FindProxyForURL").call(withArguments: ["https://\(host)/", host]).toString()
        }
        #expect(route("discord.com") == "PROXY 127.0.0.1:47321; DIRECT")
        #expect(route("gateway.discord.gg") == "PROXY 127.0.0.1:47321; DIRECT")
        #expect(route("Media.DiscordApp.net") == "PROXY 127.0.0.1:47321; DIRECT")
        #expect(route("xdiscord.com") == "DIRECT")
        #expect(route("www.google.com") == "DIRECT")
        #expect(route("speed.cloudflare.com") == "DIRECT")
    }

    @Test func pacNeverResolvesNames() {
        let s = PAC.script(port: 47321)
        #expect(!s.contains("dnsResolve"))
        #expect(!s.contains("isInNet"))
        #expect(!s.contains("isResolvable"))
    }

    @Test(arguments: [false, true])
    func sharedServiceScopeAndPAC(roblox: Bool) throws {
        let scope = ServiceScope(robloxEnabled: roblox)
        let ctx = try #require(JSContext())
        ctx.evaluateScript("function dnsDomainIs(h, d) { return h.slice(-d.length) == d; }")
        ctx.evaluateScript(PAC.script(port: 47321, suffixes: scope.suffixes, exactHosts: scope.exactHosts))
        let hosts = DiscordDomains.suffixes.flatMap { [$0, "sub." + $0] } + [
            "WWW.Roblox.com", "auth.roblox.com", "assetgame.roblox.com", "games.roblox.com",
            "assetdelivery.roblox.com", "setup.rbxcdn.com", "t7.rbxcdn.com.",
            "cdn.arkoselabs.com", "roblox-api.arkoselabs.com",
            "example.com", "xroblox.com", "roblox.com.evil.net", "xrbxcdn.com",
            "other.arkoselabs.com", "evil.cdn.arkoselabs.com",
        ]
        for host in hosts {
            let actual = ctx.objectForKeyedSubscript("FindProxyForURL").call(withArguments: ["https://\(host)/", host]).toString()
            let expected = scope.matches(host) ? "PROXY 127.0.0.1:47321; DIRECT" : "DIRECT"
            #expect(actual == expected, "PAC and engine scope disagree for \(host)")
        }
        #expect(scope.matches("discord.com"))
        #expect(scope.matches("www.roblox.com") == roblox)
        #expect(scope.matches("setup.rbxcdn.com") == roblox)
        #expect(scope.matches("cdn.arkoselabs.com") == roblox)
        #expect(!scope.matches("roblox.com.evil.net"))
        #expect(!scope.matches("other.arkoselabs.com"))
    }

    @Test func ownedPACURL() {
        #expect(Gecit.isOwnedPACURL("http://127.0.0.1:47321/gecit.pac"))
        #expect(Gecit.isOwnedPACURL("http://127.0.0.1:47330/gecit.pac"))
        #expect(!Gecit.isOwnedPACURL("http://127.0.0.1:8080/gecit.pac"))
        #expect(!Gecit.isOwnedPACURL("http://127.0.0.1:47321/other.pac"))
        #expect(!Gecit.isOwnedPACURL("http://corp.example/proxy.pac"))
        #expect(!Gecit.isOwnedPACURL(nil))
    }
}

// MARK: TLS

@Suite struct TLSTests {
    @Test func inspectStates() {
        let hello = makeClientHello(host: "discord.com")
        #expect(TLSClientHello.inspect([]) == .needMore(total: 5))
        #expect(TLSClientHello.inspect(Array(hello.prefix(3))) == .needMore(total: 5))
        #expect(TLSClientHello.inspect(Array(hello.prefix(20))) == .needMore(total: hello.count))
        #expect(TLSClientHello.inspect(hello) == .complete(length: hello.count))
        #expect(TLSClientHello.inspect(Array("GET / HTTP/1.1".utf8)) == .notTLS)
    }

    @Test func findsSNI() throws {
        let hello = makeClientHello(host: "gateway.discord.gg")
        let r = try #require(TLSClientHello.sniRange(in: hello))
        #expect(String(decoding: hello[r], as: UTF8.self) == "gateway.discord.gg")
    }

    @Test func noSNIInGarbage() {
        #expect(TLSClientHello.sniRange(in: [0x16, 0x03, 0x01, 0x00, 0x04, 0x02, 0, 0, 0]) == nil)
        #expect(TLSClientHello.sniRange(in: Array(makeClientHello(host: "discord.com").prefix(40))) == nil)
    }

    @Test(arguments: [Strategy.tlsRecordSNI, .tlsRecordFirst, .tlsRecordSNITCP])
    func splitPreservesHandshakeBytes(strategy: Strategy) throws {
        let hello = makeClientHello(host: "discord.com", padding: 1200)
        let offset = try #require(TLSClientHello.splitOffset(for: strategy, record: hello))
        let (a, b) = try #require(TLSClientHello.splitRecord(hello, bodyOffset: offset))
        // Each part is a well-formed record of the same type/version.
        for part in [a, b] {
            #expect(Array(part.prefix(3)) == [0x16, 0x03, 0x01])
            #expect(Int(part[3]) << 8 | Int(part[4]) == part.count - 5)
        }
        // The handshake stream is unchanged when records are concatenated.
        #expect(Array(a.dropFirst(5)) + Array(b.dropFirst(5)) == Array(hello.dropFirst(5)))
        if strategy != .tlsRecordFirst {
            // Neither record contains the complete host name.
            let name = Array("discord.com".utf8)
            #expect(!a.contains(subsequence: name))
            #expect(!b.contains(subsequence: name))
        }
    }

    @Test func dnsOnlyDoesNotSplit() {
        #expect(TLSClientHello.splitOffset(for: .dnsOnly, record: makeClientHello(host: "discord.com")) == nil)
    }

    @Test func rejectsBadOffsets() {
        let hello = makeClientHello(host: "discord.com")
        #expect(TLSClientHello.splitRecord(hello, bodyOffset: 0) == nil)
        #expect(TLSClientHello.splitRecord(hello, bodyOffset: hello.count) == nil)
    }
}

extension Array where Element == UInt8 {
    func contains(subsequence s: [UInt8]) -> Bool {
        guard s.count <= count else { return false }
        return (0...(count - s.count)).contains { Array(self[$0..<($0 + s.count)]) == s }
    }
}

// MARK: DNS

@Suite struct DNSTests {
    @Test func encodesQuery() {
        let q = DNSMessage.query(name: "discord.com", type: .a)
        #expect(Array(q.prefix(12)) == [0, 0, 1, 0, 0, 1, 0, 0, 0, 0, 0, 0])
        #expect(Array(q.dropFirst(12)) == [7] + Array("discord".utf8) + [3] + Array("com".utf8) + [0, 0, 1, 0, 1])
    }

    @Test func parsesCompressedAnswersWithCNAME() throws {
        var m: [UInt8] = [0, 0, 0x81, 0x80, 0, 1, 0, 3, 0, 0, 0, 0]
        m += DNSMessage.query(name: "cdn.discordapp.com", type: .a).dropFirst(12)
        // CNAME pointing at the question name (pointer 0xC00C)
        m += [0xC0, 0x0C, 0, 5, 0, 1, 0, 0, 0, 60, 0, 2, 0xC0, 0x0C]
        m += [0xC0, 0x0C, 0, 1, 0, 1, 0, 0, 1, 44, 0, 4, 162, 159, 133, 233]
        m += [0xC0, 0x0C, 0, 1, 0, 1, 0, 0, 0, 120, 0, 4, 162, 159, 134, 233]
        let answers = try DNSMessage.parse(m, type: .a)
        #expect(answers == [.init(address: "162.159.133.233", ttl: 300), .init(address: "162.159.134.233", ttl: 120)])
    }

    @Test func surfacesErrors() {
        #expect(throws: DNSMessage.ParseError.truncated) { try DNSMessage.parse([0, 0], type: .a) }
        let nx: [UInt8] = [0, 0, 0x81, 0x83, 0, 0, 0, 0, 0, 0, 0, 0]
        #expect(throws: DNSMessage.ParseError.responseCode(3)) { try DNSMessage.parse(nx, type: .a) }
    }

    @Test func formatsIPv6() {
        let raw: [UInt8] = [0x26, 0x06, 0x47, 0x00, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0x11, 0x11]
        #expect(DNSMessage.format(raw, type: .aaaa) == "2606:4700::1111")
    }
}

// MARK: Restore policy

@Suite struct RestorePolicyTests {
    let ours = Gecit.pacURL(port: 47321)

    @Test func restoresUsersPreviousPAC() {
        let snap = ServiceSnapshot(serviceID: "A", name: "Wi-Fi", previousPACEnabled: true, previousPACURL: "http://corp/proxy.pac", appliedURL: ours)
        let action = RestorePolicy.action(current: ProxyState(pacEnabled: true, pacURL: ours), snapshot: snap)
        #expect(action == .restore(ProxyState(pacEnabled: true, pacURL: "http://corp/proxy.pac")))
    }

    @Test func leavesSettingsChangedByOthers() {
        let snap = ServiceSnapshot(serviceID: "A", name: "Wi-Fi", previousPACEnabled: false, previousPACURL: nil, appliedURL: ours)
        #expect(RestorePolicy.action(current: ProxyState(pacEnabled: true, pacURL: "http://other/x.pac"), snapshot: snap) == .leave)
        #expect(RestorePolicy.action(current: ProxyState(pacEnabled: false, pacURL: ours), snapshot: snap) == .leave)
    }

    @Test func clearsOwnedSettingWithoutSnapshot() {
        #expect(RestorePolicy.action(current: ProxyState(pacEnabled: true, pacURL: ours), snapshot: nil) == .clearOwned)
    }

    @Test func restoresOriginalAfterCrashBetweenJournalAndPortChange() {
        let snap = ServiceSnapshot(serviceID: "A", name: "Wi-Fi", previousPACEnabled: true, previousPACURL: "http://corp/original.pac", appliedURL: Gecit.pacURL(port: 47322))
        #expect(RestorePolicy.action(current: ProxyState(pacEnabled: true, pacURL: ours), snapshot: snap)
                == .restore(ProxyState(pacEnabled: true, pacURL: "http://corp/original.pac")))
    }

    @Test func preservesAbsentPACEnableKeyAndInactiveURL() throws {
        let snapshot = ServiceSnapshot(serviceID: "A", name: "Wi-Fi", previousPACEnabled: false,
                                       previousPACURL: "http://corp/disabled.pac", appliedURL: ours,
                                       previousPACEnabledPresent: false)
        let decoded = try JSONDecoder().decode(ServiceSnapshot.self, from: JSONEncoder().encode(snapshot))
        #expect(RestorePolicy.action(current: ProxyState(pacEnabled: true, pacURL: ours), snapshot: decoded)
                == .restore(ProxyState(pacEnabled: false, pacURL: "http://corp/disabled.pac", pacEnabledPresent: false)))
    }

    @Test func readsVersionOneJournal() throws {
        let old = #"{"serviceID":"A","name":"Wi-Fi","previousPACEnabled":true,"previousPACURL":"http://corp/proxy.pac","appliedURL":"http://127.0.0.1:47321/gecit.pac"}"#
        let snapshot = try JSONDecoder().decode(ServiceSnapshot.self, from: Data(old.utf8))
        #expect(snapshot.previousPACEnabledPresent == nil)
        #expect(RestorePolicy.action(current: ProxyState(pacEnabled: true, pacURL: ours), snapshot: snapshot)
                == .restore(ProxyState(pacEnabled: true, pacURL: "http://corp/proxy.pac")))
    }

    @Test(arguments: [true, false])
    func completeProxyDictionarySurvivesRoundTrip(existingPAC: Bool) {
        var original: [String: Any] = [
            "HTTPEnable": 1, "HTTPProxy": "proxy.example", "HTTPPort": 8080,
            "HTTPSEnable": 1, "HTTPSProxy": "secure.example", "HTTPSPort": 8443,
            "SOCKSEnable": 1, "SOCKSProxy": "socks.example", "SOCKSPort": 1080,
            "ExceptionsList": ["localhost", "*.internal"], "ExcludeSimpleHostnames": 1,
            "ProxyAutoDiscoveryEnable": 1,
        ]
        if existingPAC {
            original[PACConfiguration.enableKey] = 1
            original[PACConfiguration.urlKey] = "https://corp/proxy.pac"
        }
        let previous = PACConfiguration.state(original)
        let changed = PACConfiguration.setting(ProxyState(pacEnabled: true, pacURL: ours), in: original)
        let snapshot = ServiceSnapshot(serviceID: "A", name: "Wi-Fi", previousPACEnabled: previous.pacEnabled,
                                       previousPACURL: previous.pacURL, appliedURL: ours,
                                       previousPACEnabledPresent: previous.pacEnabledPresent)
        guard case .restore(let restoredState) = RestorePolicy.action(current: PACConfiguration.state(changed), snapshot: snapshot) else {
            Issue.record("expected restoration"); return
        }
        let restored = PACConfiguration.setting(restoredState, in: changed)
        #expect(NSDictionary(dictionary: restored).isEqual(to: original))
    }
}

// MARK: Adres kuralları

struct AddressPolicyTests {
    @Test func nonPublicAddressesAreRecognized() {
        for a in ["127.0.0.1", "10.1.2.3", "172.16.0.1", "172.31.255.255", "192.168.1.1", "169.254.169.254",
                  "100.64.0.1", "0.0.0.0", "224.0.0.1", "255.255.255.255", "::1", "::", "fe80::1", "fd00::1",
                  "ff02::1", "::ffff:192.168.1.1", "::ffff:127.0.0.1"] {
            #expect(AddressPolicy.isNonPublicAddress(a), "\(a)")
        }
        for a in ["1.1.1.1", "162.159.135.232", "172.32.0.1", "195.175.254.2", "2606:4700::6810:84e5", "discord.com"] {
            #expect(!AddressPolicy.isNonPublicAddress(a), "\(a)")
        }
    }

    @Test func hostSyntax() {
        for h in ["discord.com", "gateway-us-east1-b.discord.gg", "::1", "a_b.example"] {
            #expect(AddressPolicy.isValidHostSyntax(h), "\(h)")
        }
        for h in ["", "evil.com#.discord.com", "a b.com", "a\r\nb.com", "a\u{0}.discord.com", "x@discord.com",
                  "a/b.com", String(repeating: "a", count: 254)] {
            #expect(!AddressPolicy.isValidHostSyntax(h), "\(h.debugDescription)")
        }
    }

    @Test func loopbackNames() {
        #expect(AddressPolicy.isLoopbackName("localhost"))
        #expect(AddressPolicy.isLoopbackName("LOCALHOST."))
        #expect(AddressPolicy.isLoopbackName("x.localhost"))
        #expect(!AddressPolicy.isLoopbackName("localhost.example.com"))
    }
}

// MARK: Hizmet seçimi (Discord kapatılabilir)

@Suite struct ServiceSelectionTests {
    @Test(arguments: [(true, true), (true, false), (false, true), (false, false)])
    func pacFollowsSelectedServices(discord: Bool, roblox: Bool) throws {
        let scope = ServiceScope(discordEnabled: discord, robloxEnabled: roblox)
        let ctx = try #require(JSContext())
        var jsError: String?
        ctx.exceptionHandler = { _, e in jsError = e?.toString() }
        ctx.evaluateScript("function dnsDomainIs(h, d) { return h.slice(-d.length) == d; }")
        ctx.evaluateScript(PAC.script(port: 47321, suffixes: scope.suffixes, exactHosts: scope.exactHosts))
        #expect(jsError == nil, "PAC betiği geçersiz: \(jsError ?? "")")
        for host in ["discord.com", "gateway.discord.gg", "eeu.discord.media", "www.roblox.com", "setup.rbxcdn.com", "example.com"] {
            let actual = ctx.objectForKeyedSubscript("FindProxyForURL").call(withArguments: ["https://\(host)/", host]).toString()
            #expect(actual == (scope.matches(host) ? "PROXY 127.0.0.1:47321; DIRECT" : "DIRECT"), "\(host)")
        }
        #expect(scope.matches("discord.com") == discord)
        #expect(scope.matches("eeu.discord.media") == discord)
        #expect(scope.matches("www.roblox.com") == roblox)
        #expect(!scope.matches("example.com"))
    }

    @Test func discordLaunchPointsAtOwnedPAC() throws {
        let args = DiscordLaunch.arguments(port: 47323)
        #expect(args == ["--proxy-pac-url=http://127.0.0.1:47323/gecit.pac"])
        let url = try #require(args.first?.split(separator: "=", maxSplits: 1).last.map(String.init))
        #expect(Gecit.isOwnedPACURL(url))
        let env = DiscordLaunch.environment(port: 47323)
        #expect(env["HTTPS_PROXY"] == "http://127.0.0.1:47323")
        #expect(env["NO_PROXY"]?.contains("127.0.0.1") == true)
    }
}
