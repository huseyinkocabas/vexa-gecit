import Foundation

/// Local diagnostic log: state changes, check outcomes and errors only. Never payloads,
/// never unrelated host names, never account data. Stays on this Mac.
public enum AppLog {
    public static let url: URL = FileManager.default.homeDirectoryForCurrentUser
        .appendingPathComponent("Library/Logs/Gecit/gecit.log")
    /// Ayrıntılı motor kaydı; yalnızca `defaults write com.huseyinkocabas.gecit AyrintiliMotorKaydi -bool true`
    /// ile açıldığında yazılır.
    public static let engineURL: URL = url.deletingLastPathComponent().appendingPathComponent("motor.log")
    public static var engineVerboseEnabled: Bool { UserDefaults.standard.bool(forKey: "AyrintiliMotorKaydi") }
    private static let queue = DispatchQueue(label: "gecit.log")
    private static let maxBytes = 512 * 1024

    public static func write(_ message: String) {
        let line = "\(ISO8601DateFormatter().string(from: Date())) \(message)\n"
        queue.async {
            let fm = FileManager.default
            try? fm.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            if let size = (try? fm.attributesOfItem(atPath: url.path))?[.size] as? Int, size > maxBytes {
                let old = url.appendingPathExtension("1")
                try? fm.removeItem(at: old)
                try? fm.moveItem(at: url, to: old)
            }
            if !fm.fileExists(atPath: url.path) { fm.createFile(atPath: url.path, contents: nil) }
            guard let h = try? FileHandle(forWritingTo: url) else { return }
            h.seekToEndOfFile()
            h.write(Data(line.utf8))
            try? h.close()
        }
    }

    public static func write(_ report: VerificationReport, label: String) {
        let parts = report.results.map { "\($0.id.rawValue)=\($0.ok ? "ok" : "FAIL(\($0.detail))")\($0.milliseconds.map { "/\($0)ms" } ?? "")" }
        write("\(label): \(parts.joined(separator: " "))")
    }
}
