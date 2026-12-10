import Foundation
import GecitCore

/// Installs/removes the root helper with one administrator prompt (via the standard
/// macOS authorization dialog, which also offers Touch ID where available).
public enum HelperInstaller {
    public enum Failure: Error, CustomStringConvertible {
        case cancelled
        case script(String)

        public var description: String {
            switch self {
            case .cancelled: "Yönetici onayı verilmedi."
            case .script(let m): "Kurulum betiği başarısız: \(m)"
            }
        }
    }

    static func shellQuote(_ s: String) -> String {
        "'" + s.replacingOccurrences(of: "'", with: "'\\''") + "'"
    }

    static func appleScriptQuote(_ s: String) -> String {
        "\"" + s.replacingOccurrences(of: "\\", with: "\\\\").replacingOccurrences(of: "\"", with: "\\\"") + "\""
    }

    public static func launchdPlist(uid: uid_t) -> String {
        """
        <?xml version="1.0" encoding="UTF-8"?>
        <!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
        <plist version="1.0">
        <dict>
            <key>Label</key><string>\(Gecit.Helper.label)</string>
            <key>ProgramArguments</key>
            <array>
                <string>\(Gecit.Helper.installPath)</string>
                <string>--uid</string>
                <string>\(uid)</string>
            </array>
            <key>RunAtLoad</key><true/>
            <key>KeepAlive</key><true/>
            <key>StandardErrorPath</key><string>/var/log/\(Gecit.Helper.label).log</string>
        </dict>
        </plist>

        """
    }

    /// Shell commands run as root. Copies the helper out of the (user-writable) bundle into a
    /// root-owned location so it cannot be swapped afterwards.
    public static func installCommands(helperSource: String, plistSource: String) -> String {
        let h = Gecit.Helper.self
        return [
            "set -e",
            "/bin/launchctl bootout system/\(h.label) 2>/dev/null || true",
            "/bin/mkdir -p /Library/PrivilegedHelperTools",
            "/usr/bin/install -o root -g wheel -m 0755 \(shellQuote(helperSource)) \(shellQuote(h.installPath))",
            "/usr/bin/install -o root -g wheel -m 0644 \(shellQuote(plistSource)) \(shellQuote(h.plistPath))",
            "/bin/launchctl bootstrap system \(shellQuote(h.plistPath))",
        ].joined(separator: "; ")
    }

    public static func uninstallCommands() -> String {
        let h = Gecit.Helper.self
        return [
            "/bin/launchctl bootout system/\(h.label) 2>/dev/null || true",
            "/bin/rm -f \(shellQuote(h.plistPath)) \(shellQuote(h.installPath)) \(shellQuote(h.socketPath))",
            "/bin/rm -rf \(shellQuote(h.stateDirectory))",
        ].joined(separator: "; ")
    }

    static func runPrivileged(_ commands: String, prompt: String) throws {
        let script = "do shell script \(appleScriptQuote(commands)) with prompt \(appleScriptQuote(prompt)) with administrator privileges"
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/usr/bin/osascript")
        p.arguments = ["-e", script]
        let err = Pipe()
        p.standardError = err
        p.standardOutput = FileHandle.nullDevice
        try p.run()
        p.waitUntilExit()
        guard p.terminationStatus == 0 else {
            let msg = String(decoding: err.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
            if msg.contains("-128") { throw Failure.cancelled }
            throw Failure.script(msg.trimmingCharacters(in: .whitespacesAndNewlines))
        }
    }

    public static func install(helperBinary: URL) throws {
        let tmp = FileManager.default.temporaryDirectory.appendingPathComponent("gecit-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: tmp, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tmp) }
        let plist = tmp.appendingPathComponent("helper.plist")
        try launchdPlist(uid: getuid()).write(to: plist, atomically: true, encoding: .utf8)
        try runPrivileged(
            installCommands(helperSource: helperBinary.path, plistSource: plist.path),
            prompt: "Geçit, Discord trafiğini yönlendirmek için küçük bir yardımcı servis kuracak. Bu yalnızca bir kez istenir."
        )
        // launchd starts it asynchronously; wait briefly for the socket.
        for _ in 0..<50 {
            if HelperClient.installedVersion() != nil { return }
            usleep(100_000)
        }
        throw Failure.script("Yardımcı kuruldu ama yanıt vermedi.")
    }

    static func systemPACIsOwned() -> Bool {
        guard let dict = CFNetworkCopySystemProxySettings()?.takeRetainedValue() as? [String: Any] else { return false }
        let on = (dict[kCFNetworkProxiesProxyAutoConfigEnable as String] as? NSNumber)?.boolValue ?? false
        return on && Gecit.isOwnedPACURL(dict[kCFNetworkProxiesProxyAutoConfigURLString as String] as? String)
    }

    public static func uninstall() throws {
        // Revert first, while the helper still runs. Geri alma başarısızsa ve sistem hâlâ
        // Geçit'in PAC'ini gösteriyorsa kaldırma durur; yoksa journal ve özgün ayar kaybolur.
        let reverted = (try? HelperClient().send(HelperRequest(op: .repair)))?.ok == true
        if !reverted && systemPACIsOwned() {
            throw Failure.script("Ağ ayarları geri alınamadı; yardımcı kaldırılmadı. Önce 'Ağ ayarlarını onar'ı deneyin.")
        }
        try runPrivileged(uninstallCommands(), prompt: "Geçit yardımcı servisini kaldırmak için onay gerekiyor.")
    }
}
