import Foundation
import Testing
@testable import GecitAppCore
import GecitCore

func report(_ passing: Set<CheckID>, latency: Int = 100, system: Bool? = nil) -> VerificationReport {
    var results = CheckID.discordChecks.map { CheckResult(id: $0, ok: passing.contains($0), detail: "", milliseconds: latency) }
    if let system { results.append(CheckResult(id: .systemPath, ok: system, detail: "")) }
    return VerificationReport(results: results)
}

let allDiscord = Set(CheckID.discordChecks)

@Suite struct StateMachineTests {
    @Test func engineRunningIsNotVerified() {
        var s = ConnectionState.off
        s = StateMachine.reduce(s, .startRequested)
        #expect(s == .starting)
        s = StateMachine.reduce(s, .engineReady)
        #expect(s == .engineRunning)
        #expect(s != .verified)
        s = StateMachine.reduce(s, .verificationStarted)
        #expect(s == .verifying)
        s = StateMachine.reduce(s, .verificationFinished(.partial))
        #expect(s == .partial)
    }

    @Test func verificationIsTheOnlyWayToVerified() {
        for e: StateEvent in [.startRequested, .engineReady, .helperInstallStarted, .stopped] {
            #expect(StateMachine.reduce(.engineRunning, e) != .verified)
        }
    }

    @Test func helperInstallPath() {
        let s = StateMachine.reduce(.starting, .helperInstallStarted)
        #expect(s == .installingHelper)
        #expect(StateMachine.reduce(s, .engineReady) == .engineRunning)
    }

    @Test func stopFromAnyActiveState() {
        for s: ConnectionState in [.starting, .engineRunning, .verifying, .partial, .verified] {
            #expect(StateMachine.reduce(s, .stopRequested) == .stopping)
        }
        #expect(StateMachine.reduce(.stopping, .stopped) == .off)
        #expect(StateMachine.reduce(.off, .stopRequested) == .off)
    }

    @Test func crashHandling() {
        #expect(StateMachine.reduce(.verified, .engineExited(restarting: true)) == .starting)
        if case .failed = StateMachine.reduce(.verified, .engineExited(restarting: false)) {} else { Issue.record("expected failed") }
        // A crash while stopping is expected noise.
        #expect(StateMachine.reduce(.stopping, .engineExited(restarting: false)) == .stopping)
        #expect(StateMachine.reduce(.off, .engineExited(restarting: true)) == .off)
    }

    @Test func failureAndRetry() {
        let f = StateMachine.reduce(.verifying, .failure("x"))
        #expect(f == .failed("x"))
        #expect(StateMachine.reduce(f, .startRequested) == .starting)
        #expect(StateMachine.reduce(.off, .failure("x")) == .off)
    }
}

@Suite struct VerificationTests {
    @Test func robloxDownloadAcceptsDMGAndRejectsBlockPages() throws {
        func response(_ status: Int, _ type: String, _ length: String = "11089906") throws -> HTTPURLResponse {
            try #require(HTTPURLResponse(url: Verifier.robloxCDNURL, statusCode: status, httpVersion: "HTTP/2",
                                        headerFields: ["Content-Type": type, "Content-Length": length]))
        }
        #expect(try Verifier.robloxDownloadProblem(response(200, "application/dmg")) == nil)
        #expect(try Verifier.robloxDownloadProblem(response(200, "application/x-apple-diskimage")) == nil)
        #expect(try Verifier.robloxDownloadProblem(response(200, "text/html")) != nil)
        #expect(try Verifier.robloxDownloadProblem(response(403, "application/dmg")) != nil)
        #expect(try Verifier.robloxDownloadProblem(response(200, "application/dmg", "0")) != nil)
    }

    @Test func incompleteDiscordReportNeverPasses() {
        let incomplete = VerificationReport(results: [.init(id: .web, ok: true, detail: "HTTP 200")])
        #expect(incomplete.outcome == .partial)
    }

    @Test func robloxHTTPSDoesNotProveLoginOrGameSession() {
        var r = report(allDiscord, system: true)
        r.robloxRequested = true
        r.results += CheckID.robloxHTTPChecks.map { .init(id: $0, ok: true, detail: "HTTP 200") }
        #expect(r.discordOutcome == .verified)
        #expect(r.robloxHTTPPassed)
        #expect(r.outcome == .partial)
    }

    @Test func robloxFailureDoesNotDisableWorkingDiscord() {
        var r = report(allDiscord, system: true)
        r.robloxRequested = true
        r.results += CheckID.robloxHTTPChecks.map { .init(id: $0, ok: false, detail: "timeout") }
        #expect(r.discordOutcome == .verified)
        #expect(!r.robloxHTTPPassed)
        #expect(r.outcome == .partial)
    }

    @Test func discordFailureDoesNotDisableWorkingRobloxHTTPS() {
        var r = report([])
        r.robloxRequested = true
        r.results += CheckID.robloxHTTPChecks.map { .init(id: $0, ok: true, detail: "HTTP 200") }
        #expect(r.outcome == .partial)
        #expect(r.robloxHTTPPassed)
    }

    @Test func unknownNativeChecksAreNotSuccesses() {
        let result = CheckResult(id: .robloxGame, ok: false, detail: "UDP doğrulanmadı", unverified: true)
        #expect(result.unverified)
        #expect(!result.ok)
        let r = VerificationReport(results: [result], robloxRequested: true)
        if case .failed = r.outcome {} else { Issue.record("unknown is not access") }
    }

    @Test func robloxOnlyReportIgnoresDiscord() {
        let roblox = CheckID.robloxHTTPChecks.map { CheckResult(id: $0, ok: true, detail: "", milliseconds: 60) }
        let ok = VerificationReport(results: roblox, robloxRequested: true, discordRequested: false)
        #expect(ok.outcome == .partial)
        #expect(ok.robloxHealth == .reachable)
        #expect(ok.robloxMedianLatency == 60)
        let none = VerificationReport(results: [], robloxRequested: true, discordRequested: false)
        if case .failed(let why) = none.outcome { #expect(why.contains("Roblox")) } else { Issue.record("beklenen: failed") }
        #expect(none.robloxHealth == .unreachable)
        var partial = roblox
        partial[0].ok = false
        #expect(VerificationReport(results: partial, robloxRequested: true, discordRequested: false).robloxHealth == .partial)
    }

    @Test func discordHealthMirrorsOutcome() {
        #expect(report(allDiscord, system: true).discordHealth == .reachable)
        #expect(report([.web, .api]).discordHealth == .partial)
        #expect(report([]).discordHealth == .unreachable)
    }

    @Test func outcomes() {
        #expect(report(allDiscord, system: true).outcome == .verified)
        #expect(report(allDiscord, system: false).outcome == .partial)
        #expect(report([.web, .api]).outcome == .partial)
        if case .failed = report([]).outcome {} else { Issue.record("expected failed") }
        if case .failed = VerificationReport(results: []).outcome {} else { Issue.record("expected failed") }
    }

    @Test func medianLatencyIgnoresFailures() {
        let r = VerificationReport(results: [
            CheckResult(id: .web, ok: true, detail: "", milliseconds: 100),
            CheckResult(id: .api, ok: true, detail: "", milliseconds: 300),
            CheckResult(id: .gateway, ok: false, detail: "", milliseconds: 8000),
            CheckResult(id: .cdn, ok: true, detail: "", milliseconds: 200),
            CheckResult(id: .directWeb, ok: true, detail: "", milliseconds: 5),
        ])
        #expect(r.medianLatency == 200)
    }
}

@Suite struct ProfileSelectorTests {
    @Test func prefersLeastInvasiveWorkingProfile() {
        let trials = [
            ProfileTrial(strategy: .tlsRecordSNITCP, report: report(allDiscord, latency: 110)),
            ProfileTrial(strategy: .tlsRecordSNI, report: report(allDiscord, latency: 120)),
        ]
        #expect(ProfileSelector.choose(trials) == .tlsRecordSNI)
    }

    @Test func moreInvasiveOnlyWhenClearlyFaster() {
        let trials = [
            ProfileTrial(strategy: .tlsRecordSNI, report: report(allDiscord, latency: 400)),
            ProfileTrial(strategy: .tlsRecordSNITCP, report: report(allDiscord, latency: 150)),
        ]
        #expect(ProfileSelector.choose(trials) == .tlsRecordSNITCP)
    }

    @Test func dnsOnlyWinsWhenItWorks() {
        let trials = Strategy.autoOrder.map { ProfileTrial(strategy: $0, report: report(allDiscord)) }
        #expect(ProfileSelector.choose(trials) == .dnsOnly)
    }

    @Test func partialProfilesAreNeverChosen() {
        let trials = [
            ProfileTrial(strategy: .tlsRecordSNI, report: report([.web, .api, .cdn])),
            ProfileTrial(strategy: .dnsOnly, report: report([])),
        ]
        #expect(ProfileSelector.choose(trials) == nil)
    }

    @Test func trialOrderPutsLastGoodFirst() {
        #expect(ProfileSelector.trialOrder(lastGood: nil) == Strategy.autoOrder)
        let o = ProfileSelector.trialOrder(lastGood: .tlsRecordSNITCP)
        #expect(o.first == .tlsRecordSNITCP)
        #expect(Set(o) == Set(Strategy.autoOrder))
        #expect(o.count == Strategy.autoOrder.count)
    }

    @Test func storeRemembersPerNetwork() throws {
        let suite = "gecit.tests.\(UUID().uuidString)"
        let d = try #require(UserDefaults(suiteName: suite))
        defer { d.removePersistentDomain(forName: suite) }
        let store = ProfileStore(defaults: d)
        store.save(.tlsRecordFirst, network: "en0|192.168.1.1")
        #expect(store.lastGood(network: "en0|192.168.1.1") == .tlsRecordFirst)
        #expect(store.lastGood(network: "en0|10.0.0.1") == nil)
        store.forget(network: "en0|192.168.1.1")
        #expect(store.lastGood(network: "en0|192.168.1.1") == nil)
    }
}

@Suite struct HelperInstallerTests {
    @Test func quotesPathsWithSpacesAndQuotes() {
        let plist = HelperInstaller.launchdPlist(uid: 501, clientCDHash: String(repeating: "a", count: 40))
        let cmd = HelperInstaller.installCommands(helperSource: "/Users/x/Uygulama Çalışmaları/it's/gecit-helper",
                                                  expectedHelperCDHash: String(repeating: "b", count: 40), plist: plist)
        #expect(cmd.contains("'/Users/x/Uygulama Çalışmaları/it'\\''s/gecit-helper'"))
        #expect(cmd.hasPrefix("set -e"))
        #expect(cmd.contains("-o root -g wheel"))
        // plist kullanıcı dosyasından okunmaz; cdhash denetimi kurulumdan önce gelir.
        #expect(!cmd.contains("TMPDIR"))
        let check = cmd.range(of: "CDHash=")!.lowerBound
        let install = cmd.range(of: "-m 0755 \"$T/helper\" ")!.lowerBound
        #expect(check < install)
    }

    @Test func appleScriptQuoting() {
        #expect(HelperInstaller.appleScriptQuote(#"a "b" \c"#) == #""a \"b\" \\c""#)
    }

    @Test func plistNamesUIDAndFixedPath() throws {
        let plist = HelperInstaller.launchdPlist(uid: 501, clientCDHash: String(repeating: "c", count: 40))
        #expect(plist.contains("<string>501</string>"))
        #expect(plist.contains("<string>--client-cdhash</string>"))
        #expect(plist.contains(Gecit.Helper.installPath))
        let parsed = try PropertyListSerialization.propertyList(from: Data(plist.utf8), format: nil) as? [String: Any]
        #expect(parsed?["Label"] as? String == Gecit.Helper.label)
    }
}

/// Exercises real process supervision with the built engine binary. Loopback only; the
/// engine is never asked to reach the internet here.
@Suite(.serialized) struct EngineProcessTests {
    static let binary: URL = {
        let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        return root.appendingPathComponent(".build/debug/gecit-engine")
    }()

    @Test(.enabled(if: FileManager.default.isExecutableFile(atPath: binary.path)))
    func nativeBridgeBypassDoesNotChangeDiscordEngine() async throws {
        let discord = EngineController(binaryURL: Self.binary)
        let native = EngineController(binaryURL: Self.binary)
        defer { native.stop(); discord.stop() }
        try await discord.start(strategy: .tlsRecordSNI, provider: .cloudflare, includeIPv6: false)
        try await native.start(strategy: .tlsRecordFirst, provider: .cloudflare, includeIPv6: false, robloxEnabled: true, nativeBridge: true)
        #expect(await native.health()?.nativeEnabled == true)
        try await native.setNativeActive(false)
        #expect(await native.health()?.nativeEnabled == false)
        #expect(discord.isRunning)
        #expect(await discord.health()?.strategy == Strategy.tlsRecordSNI.rawValue)
        #expect(try proxyStatus(port: discord.port, host: "example.com") == 403)
        try await native.setNativeActive(true)
        #expect(await native.health()?.nativeEnabled == true)
    }

    @Test(.enabled(if: FileManager.default.isExecutableFile(atPath: binary.path)))
    func nativeBridgeExitsWithItsClient() async throws {
        let client = Process()
        client.executableURL = URL(fileURLWithPath: "/bin/cat")
        client.standardInput = Pipe()
        client.standardOutput = FileHandle.nullDevice
        client.standardError = FileHandle.nullDevice
        try client.run()
        let bridge = EngineController(binaryURL: Self.binary)
        defer { if client.isRunning { client.terminate() }; bridge.stop() }
        try await bridge.start(strategy: .tlsRecordSNI, provider: .cloudflare, includeIPv6: false, robloxEnabled: true, nativeBridge: true)
        try await bridge.attachNativeClient(pid: client.processIdentifier)
        client.terminate()
        for _ in 0..<60 where bridge.isRunning { try await Task.sleep(nanoseconds: 50_000_000) }
        #expect(!bridge.isRunning)
    }

    @Test(.enabled(if: FileManager.default.isExecutableFile(atPath: binary.path)))
    func nativeBridgeFallsBackWhenOwnerDies() async throws {
        let port = try #require(Gecit.allowedPorts.first(where: EngineController.isPortFree))
        let owner = Process()
        owner.executableURL = URL(fileURLWithPath: "/usr/bin/python3")
        owner.arguments = ["-c", """
        import os, subprocess, sys
        env = dict(os.environ)
        env['GECIT_TOKEN'] = 'native-lifecycle-test'
        child = subprocess.Popen([sys.argv[1], '--native-bridge', '--port', sys.argv[2], '--parent-pid', str(os.getpid())], env=env, stdin=subprocess.DEVNULL, stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
        sys.stdin.buffer.read(1)
        """, Self.binary.path, String(port)]
        owner.standardInput = Pipe()
        owner.standardOutput = FileHandle.nullDevice
        owner.standardError = FileHandle.nullDevice
        try owner.run()
        let configuration = URLSessionConfiguration.ephemeral
        configuration.connectionProxyDictionary = [kCFNetworkProxiesHTTPEnable as String: 0, kCFNetworkProxiesProxyAutoConfigEnable as String: 0]
        configuration.timeoutIntervalForRequest = 1
        let session = URLSession(configuration: configuration)
        var enginePID: Int32?
        defer {
            if owner.isRunning { owner.terminate() }
            if let enginePID { kill(enginePID, SIGTERM) }
            session.invalidateAndCancel()
        }
        func request(_ path: String) async throws -> Data {
            var request = URLRequest(url: URL(string: "http://127.0.0.1:\(port)\(path)")!)
            request.setValue("native-lifecycle-test", forHTTPHeaderField: "X-Gecit-Token")
            return try await session.data(for: request).0
        }
        var initial: EngineHealth?
        for _ in 0..<60 {
            if let data = try? await request("/health"), let health = try? JSONDecoder().decode(EngineHealth.self, from: data) {
                initial = health; break
            }
            try await Task.sleep(nanoseconds: 50_000_000)
        }
        let ready = try #require(initial)
        enginePID = Int32(ready.pid)
        #expect(ready.nativeEnabled == true)
        _ = try await request("/native/client?pid=\(getpid())")
        // Kill only the owner PID: Foundation's terminate() can signal the whole
        // process group, which would also kill the fixture's bridge child.
        kill(owner.processIdentifier, SIGKILL)
        // waitUntilExit() kullanılmaz: bu test ana iş parçacığında koşabilir; Foundation'ın
        // "süreç bitti" haberi de ana kuyruğu beklediğinden test ara sıra sonsuza dek takılırdı.
        // Task.sleep ile beklemek kuyruğu serbest bırakır.
        for _ in 0..<100 where owner.isRunning { try await Task.sleep(nanoseconds: 50_000_000) }
        #expect(!owner.isRunning)
        var bypassed = false
        for _ in 0..<60 {
            if let data = try? await request("/health"), let health = try? JSONDecoder().decode(EngineHealth.self, from: data), health.nativeEnabled == false {
                bypassed = true; break
            }
            try await Task.sleep(nanoseconds: 50_000_000)
        }
        #expect(bypassed)
    }

    @Test(.enabled(if: FileManager.default.isExecutableFile(atPath: binary.path)))
    func discordCanBeTurnedOff() async throws {
        let engine = EngineController(binaryURL: Self.binary)
        defer { engine.stop() }
        try await engine.start(strategy: .tlsRecordSNI, provider: .cloudflare, includeIPv6: false, discordEnabled: false, robloxEnabled: true)
        for host in ["discord.com", "gateway.discord.gg", "cdn.discordapp.com", "eeu.discord.media"] {
            #expect(try proxyStatus(port: engine.port, host: host) == 403, "\(host) Discord kapalıyken taşınmamalı")
        }
        #expect(try proxyStatus(port: engine.port, host: "www.roblox.com") == 301)
        let pac = try String(contentsOf: URL(string: "http://127.0.0.1:\(engine.port)/gecit.pac")!, encoding: .utf8)
        #expect(!pac.contains("discord"))
        #expect(pac.contains("roblox.com"))
    }

    @Test(.enabled(if: FileManager.default.isExecutableFile(atPath: binary.path)))
    func robloxScopeAndStrategiesRemainIndependent() async throws {
        let engine = EngineController(binaryURL: Self.binary)
        defer { engine.stop() }
        try await engine.start(strategy: .tlsRecordSNI, provider: .cloudflare, includeIPv6: false)
        #expect(try proxyStatus(port: engine.port, host: "www.roblox.com") == 403)
        #expect(try proxyStatus(port: engine.port, host: "discord.com") == 301)

        try await engine.start(strategy: .tlsRecordSNI, provider: .cloudflare, includeIPv6: false, robloxEnabled: true)
        for host in ["www.roblox.com", "auth.roblox.com", "assetgame.roblox.com", "setup.rbxcdn.com", "cdn.arkoselabs.com", "discord.com", "gateway.discord.gg"] {
            #expect(try proxyStatus(port: engine.port, host: host) == 301)
        }
        for host in ["xroblox.com", "roblox.com.evil.net", "other.arkoselabs.com", "example.com"] {
            #expect(try proxyStatus(port: engine.port, host: host) == 403)
        }
        try await engine.setRobloxStrategy(.tlsRecordSNITCP)
        #expect(await engine.health()?.strategy == Strategy.tlsRecordSNI.rawValue)
        #expect(await engine.health()?.robloxStrategy == Strategy.tlsRecordSNITCP.rawValue)
        try await engine.setStrategy(.dnsOnly)
        #expect(await engine.health()?.robloxStrategy == Strategy.tlsRecordSNITCP.rawValue)
    }

    /// Plain HTTP is locally redirected or rejected: these probes never use the internet.
    private func proxyStatus(port: UInt16, host: String) throws -> Int {
        let fd = socket(AF_INET, SOCK_STREAM, 0)
        guard fd >= 0 else { throw URLError(.cannotConnectToHost) }
        defer { close(fd) }
        var timeout = timeval(tv_sec: 3, tv_usec: 0)
        setsockopt(fd, SOL_SOCKET, SO_RCVTIMEO, &timeout, socklen_t(MemoryLayout<timeval>.size))
        var address = sockaddr_in()
        address.sin_family = sa_family_t(AF_INET)
        address.sin_port = port.bigEndian
        address.sin_addr.s_addr = inet_addr("127.0.0.1")
        let connected = withUnsafePointer(to: &address) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { Darwin.connect(fd, $0, socklen_t(MemoryLayout<sockaddr_in>.size)) }
        }
        guard connected == 0 else { throw URLError(.cannotConnectToHost) }
        let request = Data("GET http://\(host)/ HTTP/1.1\r\nHost: \(host)\r\nConnection: close\r\n\r\n".utf8)
        _ = request.withUnsafeBytes { write(fd, $0.baseAddress, request.count) }
        var bytes = [UInt8](repeating: 0, count: 4096)
        let count = read(fd, &bytes, bytes.count)
        guard count > 0,
              let code = String(decoding: bytes.prefix(count), as: UTF8.self).split(separator: " ").dropFirst().first.flatMap({ Int($0) }) else {
            throw URLError(.badServerResponse)
        }
        return code
    }

    @Test(.enabled(if: FileManager.default.isExecutableFile(atPath: binary.path)))
    func startHealthStrategyStop() async throws {
        let engine = EngineController(binaryURL: Self.binary)
        let crashed = Flag()
        engine.onUnexpectedExit = { _ in crashed.set() }
        try await engine.start(strategy: .tlsRecordSNI, provider: .cloudflare, includeIPv6: false)
        #expect(engine.isRunning)
        let h = try #require(await engine.health())
        #expect(h.strategy == "tlsrec-sni")
        try await engine.setStrategy(.tlsRecordFirst)
        #expect(await engine.health()?.strategy == "tlsrec-1")
        engine.stop()
        #expect(!engine.isRunning)
        try await Task.sleep(nanoseconds: 300_000_000)
        #expect(!crashed.value, "a requested stop must not be reported as a crash")
        #expect(EngineController.isPortFree(engine.port))
    }

    @Test(.enabled(if: FileManager.default.isExecutableFile(atPath: binary.path)))
    func killIsReportedAsCrash() async throws {
        let engine = EngineController(binaryURL: Self.binary)
        let crashed = Flag()
        engine.onUnexpectedExit = { _ in crashed.set() }
        try await engine.start(strategy: .tlsRecordSNI, provider: .cloudflare, includeIPv6: false)
        let pid = try #require(await engine.health()).pid
        kill(pid_t(pid), SIGKILL)
        for _ in 0..<40 where !crashed.value { try await Task.sleep(nanoseconds: 50_000_000) }
        #expect(crashed.value)
        engine.stop()
    }

    @Test(.enabled(if: FileManager.default.isExecutableFile(atPath: binary.path)))
    func controlEndpointsRequireToken() async throws {
        let engine = EngineController(binaryURL: Self.binary)
        try await engine.start(strategy: .tlsRecordSNI, provider: .cloudflare, includeIPv6: false)
        defer { engine.stop() }
        let url = URL(string: "http://127.0.0.1:\(engine.port)/strategy?name=dns-only")!
        let cfg = URLSessionConfiguration.ephemeral
        cfg.connectionProxyDictionary = [:]
        let (_, resp) = try await URLSession(configuration: cfg).data(from: url)
        #expect((resp as? HTTPURLResponse)?.statusCode == 403)
        #expect(await engine.health()?.strategy == "tlsrec-sni")
        let (pac, pacResp) = try await URLSession(configuration: cfg).data(from: URL(string: Gecit.pacURL(port: engine.port))!)
        #expect((pacResp as? HTTPURLResponse)?.statusCode == 200)
        #expect(String(decoding: pac, as: UTF8.self).contains("FindProxyForURL"))
    }

    /// Ham bir istek gönderip yanıtın ilk 4 KB'ını döndürür.
    private func exchange(port: UInt16, _ raw: String) throws -> String {
        let fd = socket(AF_INET, SOCK_STREAM, 0)
        guard fd >= 0 else { throw URLError(.cannotConnectToHost) }
        defer { close(fd) }
        var timeout = timeval(tv_sec: 3, tv_usec: 0)
        setsockopt(fd, SOL_SOCKET, SO_RCVTIMEO, &timeout, socklen_t(MemoryLayout<timeval>.size))
        var address = sockaddr_in()
        address.sin_family = sa_family_t(AF_INET)
        address.sin_port = port.bigEndian
        address.sin_addr.s_addr = inet_addr("127.0.0.1")
        let connected = withUnsafePointer(to: &address) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { Darwin.connect(fd, $0, socklen_t(MemoryLayout<sockaddr_in>.size)) }
        }
        guard connected == 0 else { throw URLError(.cannotConnectToHost) }
        let request = Data(raw.utf8)
        _ = request.withUnsafeBytes { write(fd, $0.baseAddress, request.count) }
        var bytes = [UInt8](repeating: 0, count: 4096)
        let count = read(fd, &bytes, bytes.count)
        return count > 0 ? String(decoding: bytes.prefix(count), as: UTF8.self) : ""
    }

    @Test(.enabled(if: FileManager.default.isExecutableFile(atPath: binary.path)))
    func oversizedPortIsRejectedWithoutCrash() async throws {
        let engine = EngineController(binaryURL: Self.binary)
        try await engine.start(strategy: .tlsRecordSNI, provider: .cloudflare, includeIPv6: false)
        defer { engine.stop() }
        let reply = try exchange(port: engine.port, "GET http://127.0.0.1:70000/ HTTP/1.1\r\nHost: x\r\n\r\n")
        #expect(reply.hasPrefix("HTTP/1.1 400"))
        try await Task.sleep(nanoseconds: 200_000_000)
        #expect(engine.isRunning)
    }

    @Test(.enabled(if: FileManager.default.isExecutableFile(atPath: binary.path)))
    func encodedCRLFDoesNotInjectHeaders() async throws {
        let engine = EngineController(binaryURL: Self.binary)
        try await engine.start(strategy: .tlsRecordSNI, provider: .cloudflare, includeIPv6: false)
        defer { engine.stop() }
        let reply = try exchange(port: engine.port,
            "GET http://discord.com/a%0d%0aSet-Cookie:%20pwn=1 HTTP/1.1\r\nHost: discord.com\r\n\r\n")
        #expect(reply.hasPrefix("HTTP/1.1 301"))
        #expect(!reply.contains("\r\nSet-Cookie"))
        #expect(reply.contains("Location: https://discord.com/a%0d%0aSet-Cookie"))
    }

    @Test(.enabled(if: FileManager.default.isExecutableFile(atPath: binary.path)))
    func nativeBridgeRefusesLocalTargets() async throws {
        let bridge = EngineController(binaryURL: Self.binary)
        try await bridge.start(strategy: .tlsRecordSNI, provider: .cloudflare, includeIPv6: false, robloxEnabled: true, nativeBridge: true)
        defer { bridge.stop() }
        for target in ["192.168.1.1:80", "127.0.0.1:443", "localhost:443", "[::1]:443", "169.254.169.254:80", "10.0.0.1:443"] {
            let reply = try exchange(port: bridge.port, "CONNECT \(target) HTTP/1.1\r\n\r\n")
            #expect(reply.hasPrefix("HTTP/1.1 403"), "\(target): \(reply.prefix(40))")
        }
    }

    @Test(.enabled(if: FileManager.default.isExecutableFile(atPath: binary.path)))
    func localResourcesRejectForeignHostHeader() async throws {
        let engine = EngineController(binaryURL: Self.binary)
        try await engine.start(strategy: .tlsRecordSNI, provider: .cloudflare, includeIPv6: false)
        defer { engine.stop() }
        let foreign = try exchange(port: engine.port, "GET /gecit.pac HTTP/1.1\r\nHost: attacker.example:\(engine.port)\r\n\r\n")
        #expect(foreign.hasPrefix("HTTP/1.1 403"))
        let local = try exchange(port: engine.port, "GET /gecit.pac HTTP/1.1\r\nHost: 127.0.0.1:\(engine.port)\r\n\r\n")
        #expect(local.hasPrefix("HTTP/1.1 200"))
    }

    @Test(.enabled(if: FileManager.default.isExecutableFile(atPath: binary.path)))
    func malformedConnectTargetsAreRejected() async throws {
        let engine = EngineController(binaryURL: Self.binary)
        try await engine.start(strategy: .tlsRecordSNI, provider: .cloudflare, includeIPv6: false)
        defer { engine.stop() }
        for target in ["[::1]x443", "evil.com#.discord.com:443", "a%0d.discord.com:443"] {
            let reply = try exchange(port: engine.port, "CONNECT \(target) HTTP/1.1\r\n\r\n")
            #expect(reply.hasPrefix("HTTP/1.1 400"), "\(target): \(reply.prefix(40))")
        }
    }
}

final class Flag: @unchecked Sendable {
    private let lock = NSLock()
    private var v = false
    func set() { lock.withLock { v = true } }
    var value: Bool { lock.withLock { v } }
}

/// Yardımcının istemci doğrulaması ve kurulum betiği, root gerektirmeden sınanır.
@Suite struct HelperIdentityTests {
    @Test func peerCDHashMatchesOwnSignature() throws {
        var fds: [Int32] = [0, 0]
        #expect(socketpair(AF_UNIX, SOCK_STREAM, 0, &fds) == 0)
        defer { close(fds[0]); close(fds[1]) }
        let own = try #require(CodeIdentity.selfCDHash())
        #expect(own.count == 40)
        // Karşı uç bu test süreci: cdhash'i kendi imzamızla aynı olmalı.
        #expect(CodeIdentity.peerCDHash(socket: fds[0]) == own)
        #expect(CodeIdentity.peerCDHash(socket: -1) == nil)
    }

    @Test(.enabled(if: FileManager.default.isExecutableFile(atPath: EngineProcessTests.binary.path)))
    func fileCDHashAgreesWithCodesignTool() throws {
        // Kurulum betiği codesign çıktısını kullanır; uygulama Security API'sini. İkisi aynı olmalı.
        let binary = EngineProcessTests.binary
        let p = Process()
        let out = Pipe()
        p.executableURL = URL(fileURLWithPath: "/bin/sh")
        p.arguments = ["-c", "/usr/bin/codesign -d --verbose=3 \"$1\" 2>&1 | /usr/bin/sed -n 's/^CDHash=//p'", "sh", binary.path]
        p.standardOutput = out
        try p.run(); p.waitUntilExit()
        let shell = String(decoding: out.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
            .trimmingCharacters(in: .whitespacesAndNewlines)
        #expect(!shell.isEmpty)
        #expect(HelperInstaller.cdhash(path: binary) == shell)
    }

    @Test func installScriptIsValidShell() throws {
        let plist = HelperInstaller.launchdPlist(uid: 501, clientCDHash: String(repeating: "a", count: 40))
        let cmd = HelperInstaller.installCommands(helperSource: "/x/it's here/gecit-helper",
                                                  expectedHelperCDHash: String(repeating: "b", count: 40), plist: plist)
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/bin/sh")
        p.arguments = ["-n", "-c", cmd]
        try p.run(); p.waitUntilExit()
        #expect(p.terminationStatus == 0)
    }
}
