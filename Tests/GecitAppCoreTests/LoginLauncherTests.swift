import Foundation
import Testing
import GecitCore
@testable import GecitAppCore

/// "Mac açılınca başlat" LaunchAgent tanımı. Testler yalnızca geçici bir klasöre yazar;
/// gerçek ~/Library/LaunchAgents klasörüne ve launchd'ye dokunmaz.
@Suite struct LoginLauncherTests {
    private func makeLauncher() throws -> (LoginLauncher, URL) {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        return (LoginLauncher(launchAgentsDirectory: dir.appendingPathComponent("LaunchAgents")), dir)
    }

    @Test func enableWritesValidLaunchAgentAndDisableRemovesIt() throws {
        let (launcher, dir) = try makeLauncher()
        defer { try? FileManager.default.removeItem(at: dir) }
        let app = "/Users/x/Masaüstü/Yazılım çalışması/it's/Geçit.app"

        #expect(!launcher.isEnabled)
        try launcher.enable(appPath: app)
        #expect(launcher.isEnabled)
        #expect(launcher.registeredAppPath() == app)

        let data = try Data(contentsOf: launcher.plistURL)
        let plist = try #require(try PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any])
        #expect(plist["Label"] as? String == "com.huseyinkocabas.gecit.acilis")
        #expect(plist["ProgramArguments"] as? [String] == ["/usr/bin/open", app])
        #expect(plist["RunAtLoad"] as? Bool == true)
        #expect(plist["KeepAlive"] == nil)
        let perms = try FileManager.default.attributesOfItem(atPath: launcher.plistURL.path)[.posixPermissions] as? Int
        #expect(perms == 0o644)

        // launchd'nin kendi doğrulayıcısı da dosyayı geçerli saymalı.
        let lint = Process()
        lint.executableURL = URL(fileURLWithPath: "/usr/bin/plutil")
        lint.arguments = ["-lint", launcher.plistURL.path]
        lint.standardOutput = FileHandle.nullDevice
        try lint.run()
        lint.waitUntilExit()
        #expect(lint.terminationStatus == 0)

        try launcher.disable()
        #expect(!launcher.isEnabled)
        try launcher.disable()  // kapalıyken tekrar kapatmak hata vermez
    }

    @Test func refusesPathsThatAreNotAppBundles() throws {
        let (launcher, dir) = try makeLauncher()
        defer { try? FileManager.default.removeItem(at: dir) }
        #expect(throws: LoginLauncher.Failure.self) { try launcher.enable(appPath: "/Users/x/proje/.build/debug") }
        #expect(!launcher.isEnabled)
    }

    @Test func movedAppUpdatesPathOnlyWhenEnabled() throws {
        let (launcher, dir) = try makeLauncher()
        defer { try? FileManager.default.removeItem(at: dir) }

        #expect(try launcher.updatePathIfMoved(currentAppPath: "/Applications/Geçit.app") == false)
        #expect(!launcher.isEnabled)

        try launcher.enable(appPath: "/Users/x/build/Geçit.app")
        #expect(try launcher.updatePathIfMoved(currentAppPath: "/Users/x/build/Geçit.app") == false)
        #expect(try launcher.updatePathIfMoved(currentAppPath: "/Applications/Geçit.app") == true)
        #expect(launcher.registeredAppPath() == "/Applications/Geçit.app")
        // Paket dışından çalışan geliştirme derlemesi kaydı bozmamalı.
        #expect(try launcher.updatePathIfMoved(currentAppPath: "/Users/x/.build/debug") == false)
        #expect(launcher.registeredAppPath() == "/Applications/Geçit.app")
    }
}
