import Foundation
import Testing
import GecitCore
@testable import GecitAppCore

@Suite struct RobloxLogReaderTests {
    @MainActor @Test func controllerDoesNotEmitHistoricalErrorsBeforeLaunch() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        try "[FLog::Error] fetch flag exception: TlsVerificationFail\n".write(to: directory.appendingPathComponent("sample_Player_1_last.log"), atomically: true, encoding: .utf8)
        let reader = RobloxLogReader(directory: directory)
        let controller = RobloxNativeController(engineBinary: URL(fileURLWithPath: "/not-launched"), reader: reader)
        #expect(controller.historical)
        #expect(controller.diagnostics.first?.cause == .tlsVerificationFailed)
        #expect(reader.poll().isEmpty)
    }

    @Test func sessionDoesNotReuseHistoricalFailureAndHandlesPartialWrites() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let file = directory.appendingPathComponent("sample_Player_1_last.log")
        try "[FLog::Error] fetch flag exception: TlsVerificationFail\n".write(to: file, atomically: true, encoding: .utf8)
        let reader = RobloxLogReader(directory: directory)
        #expect(reader.latestSnapshot().first?.stage == .bootstrap)
        reader.beginSession()
        #expect(reader.poll().isEmpty)
        let handle = try FileHandle(forWritingTo: file)
        defer { try? handle.close() }
        try handle.seekToEnd()
        try handle.write(contentsOf: Data("[FLog::Error] fetch flag exception: TlsVerif".utf8))
        #expect(reader.poll().isEmpty)
        try handle.write(contentsOf: Data("icationFail\n".utf8))
        #expect(reader.poll().first?.cause == .tlsVerificationFailed)
        #expect(reader.poll().isEmpty)
    }

    @Test func installerAndCrashHandlerAreNotMistakenForPlayerSession() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        for name in ["RobloxPlayerInstaller.log", "sample_Player_CrashHandler_last.log"] {
            try "TlsVerificationFail\n".write(to: directory.appendingPathComponent(name), atomically: true, encoding: .utf8)
        }
        #expect(RobloxLogReader(directory: directory).latestSnapshot().isEmpty)
    }
}
