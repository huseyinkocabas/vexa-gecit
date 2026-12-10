import Foundation
import Testing
@testable import GecitCore

@Suite struct RobloxDiagnosticsTests {
    @Test func failureIsBeforeLoginAndGame() throws {
        var parser = RobloxLogParser()
        #expect(parser.parse("[FLog::Output] (AppDelegate) applicationDidFinishLaunching")?.cause == .processStarted)
        _ = parser.parse("[FLog::UpdateController] versionQueryUrl: https://clientsettingscdn.roblox.com/v2/client-version/MacPlayer")
        let parsed = parser.parse("[FLog::Error] fetch flag exception: HttpError: TlsVerificationFail")
        let failure = try #require(parsed)
        #expect(failure.stage == .bootstrap)
        #expect(failure.transport == .tcpTLS)
        #expect(failure.cause == .tlsVerificationFailed)
        #expect(failure.isFailure)
    }

    @Test func credentialsAndURLsNeverLeaveParser() throws {
        let secret = "SENSITIVE_TEST_SECRET_12345"
        var parser = RobloxLogParser()
        let lines = [
            "https://auth.roblox.com/v2/login?token=\(secret) Cookie: \(secret) Password: \(secret) SslConnectFail",
            "[FLog::Network] UDP connection timed out; access_token=\(secret)",
            "https://gamejoin.roblox.com/?authenticationTicket=\(secret) Http status code: 403",
        ]
        let events = lines.compactMap { parser.parse($0) }
        #expect(events.count == 3)
        let encoded = String(decoding: try JSONEncoder().encode(events), as: UTF8.self)
        #expect(!encoded.contains(secret))
        #expect(!encoded.contains("https://"))
        #expect(!events.map(\.safeLogLine).joined().contains(secret))
        #expect(events[0].stage == .authentication)
        #expect(events[1].stage == .gameConnection)
        #expect(events[1].transport == .udp)
        #expect(events[2].stage == .gameLaunch)
        #expect(events[2].code == 403)
    }

    @Test func dnsAndTLSAreDifferentFailures() {
        var parser = RobloxLogParser()
        _ = parser.parse("https://auth.roblox.com/")
        #expect(parser.parse("could not resolve host")?.transport == .dns)
        #expect(parser.parse("TlsVerificationFail")?.transport == .tcpTLS)
        #expect(parser.parse("SslConnectFail")?.cause == .tlsHandshakeFailed)
        #expect(parser.parse("HTTP 200") == nil)
        _ = parser.parse("https://auth.roblox.com/")
        #expect(parser.parse("[FLog::Error] TlsVerificationFail")?.stage == .unknown,
                "interleaved log lines must not assign a bare error to a previous request")
    }

    @Test func bridgeBypassUsesNormalDNSWithoutChangingDiscordScope() {
        let scope = ServiceScope(robloxEnabled: true)
        #expect(scope.route("auth.roblox.com", nativeBridge: true, nativeActive: true) == .protected)
        #expect(scope.route("auth.roblox.com", nativeBridge: true, nativeActive: false) == .systemDirect)
        #expect(scope.route("some-game-service.example", nativeBridge: true, nativeActive: true) == .encryptedDNS)
        #expect(scope.route("dynamic.rover.na.roblox.net", nativeBridge: true, nativeActive: true) == .encryptedDNS)
        #expect(scope.route("dynamic.rover.na.roblox.net", nativeBridge: true, nativeActive: false) == .systemDirect)
        #expect(scope.route("dynamic.rover.na.roblox.net", nativeBridge: false, nativeActive: true) == .denied)
        for local in ["localhost", "device.local", "single-label", "localhost."] {
            #expect(scope.route(local, nativeBridge: true, nativeActive: true) == .systemDirect)
        }
        #expect(scope.route("discord.com", nativeBridge: false, nativeActive: false) == .protected)
        #expect(scope.route("some-game-service.example", nativeBridge: false, nativeActive: true) == .denied)
    }

    @Test func regionalBackendIsReportedWithoutItsDynamicIdentifier() throws {
        let identifier = "DO_NOT_RECORD_THIS_BACKEND_IDENTIFIER"
        var parser = RobloxLogParser()
        let parsed = parser.parse("HttpTraceError https://\(identifier).rover.na.roblox.net/private?token=secret TlsVerificationFail")
        let event = try #require(parsed)
        #expect(event.service == .regionalAPI)
        #expect(event.stage == .unknown)
        #expect(event.cause == .tlsVerificationFailed)
        let json = String(decoding: try JSONEncoder().encode(event), as: UTF8.self)
        #expect(!json.contains(identifier))
        #expect(!json.contains("secret"))
        #expect(!event.safeLogLine.contains(identifier))
        #expect(event.safeLogLine.contains("service=regionalAPI"))
    }

    @Test func proxyEnvironmentIsLocalAndDoesNotDisableCertificateVerification() {
        let before = ProcessInfo.processInfo.environment
        let values = RobloxProxyEnvironment.overrides(port: 47322)
        #expect(values["HTTPS_PROXY"] == "http://127.0.0.1:47322")
        #expect(values["http_proxy"] == values["https_proxy"])
        #expect(values["NO_PROXY"] == "localhost,127.0.0.1,::1")
        #expect(values["SSL_CERT_FILE"] == nil)
        #expect(values["SSLKEYLOGFILE"] == nil)
        #expect(ProcessInfo.processInfo.environment == before)
    }
}
