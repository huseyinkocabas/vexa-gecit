import Foundation
import GecitCore

/// Bounded, incremental reader. Raw Roblox log lines are never returned or copied.
public final class RobloxLogReader {
    private let directory: URL
    private var offsets: [URL: UInt64] = [:]
    private var parser = RobloxLogParser()
    public init(directory: URL = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Logs/Roblox")) {
        self.directory = directory
    }
    private func files() -> [URL] {
        ((try? FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: [.contentModificationDateKey])) ?? [])
            .filter { $0.lastPathComponent.contains("_Player_") && !$0.lastPathComponent.contains("CrashHandler") && $0.pathExtension == "log" }
            .sorted { ((try? $0.resourceValues(forKeys: [.contentModificationDateKey]))?.contentModificationDate ?? .distantPast)
                > ((try? $1.resourceValues(forKeys: [.contentModificationDateKey]))?.contentModificationDate ?? .distantPast) }
    }
    public func beginSession() {
        parser = RobloxLogParser()
        offsets = [:]
        for file in files() {
            offsets[file] = (try? FileManager.default.attributesOfItem(atPath: file.path)[.size] as? NSNumber)?.uint64Value ?? 0
        }
    }
    public func latestSnapshot() -> [RobloxDiagnostic] {
        guard let file = files().first else { return [] }
        var local = RobloxLogParser()
        return read(file, since: 0).lines.compactMap { local.parse($0) }.suffix(20).map { $0 }
    }
    public func poll() -> [RobloxDiagnostic] {
        guard let file = files().first else { return [] }
        let oldOffset = offsets[file] ?? 0
        if offsets[file] == nil { parser = RobloxLogParser() }
        let chunk = read(file, since: oldOffset)
        offsets[file] = chunk.offset
        return chunk.lines.compactMap { parser.parse($0) }
    }
    private func read(_ file: URL, since offset: UInt64) -> (lines: [String], offset: UInt64) {
        guard let handle = try? FileHandle(forReadingFrom: file) else { return ([], offset) }
        defer { try? handle.close() }
        guard let end = try? handle.seekToEnd() else { return ([], offset) }
        let start = max(offset <= end ? offset : 0, end > 262_144 ? end - 262_144 : 0)
        try? handle.seek(toOffset: start)
        guard let data = try? handle.read(upToCount: 262_144), let newline = data.lastIndex(of: 0x0a) else { return ([], start) }
        let consumed = data.distance(from: data.startIndex, to: newline) + 1
        var lines = String(decoding: data.prefix(consumed), as: UTF8.self).split(separator: "\n").map(String.init)
        if start > offset, !lines.isEmpty { lines.removeFirst() }
        return (lines, start + UInt64(consumed))
    }
}
