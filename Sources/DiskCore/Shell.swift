import Foundation
import os

public enum Shell {
    public struct Result: Sendable {
        public let status: Int32
        public let output: String
    }

    private static let running = OSAllocatedUnfairLock(initialState: Set<Int32>())

    /// Stops anything still running, so quitting mid-scan leaves nothing behind.
    public static func stopAll() {
        running.withLock { $0.forEach { kill($0, SIGTERM) } }
    }

    /// Finder-launched apps get a bare PATH, so look in the usual places.
    public static func find(_ tool: String) -> String? {
        ["/usr/local/bin", "/opt/homebrew/bin", "/usr/bin", "/bin", NSHomeDirectory() + "/.docker/bin"]
            .map { "\($0)/\(tool)" }
            .first { FileManager.default.isExecutableFile(atPath: $0) }
    }

    /// Runs a tool directly (no shell, so no quoting problems). Blocking: call off the main thread.
    public static func run(_ path: String, _ args: [String], timeout: TimeInterval) -> Result {
        let p = Process()
        p.executableURL = URL(fileURLWithPath: path)
        p.arguments = args
        p.qualityOfService = .utility
        let pipe = Pipe()
        p.standardOutput = pipe
        p.standardError = FileHandle.nullDevice
        do { try p.run() } catch { return Result(status: -1, output: "") }
        let pid = p.processIdentifier
        running.withLock { _ = $0.insert(pid) }
        defer { running.withLock { _ = $0.remove(pid) } }
        let killer = DispatchWorkItem { kill(pid, SIGTERM) }
        DispatchQueue.global().asyncAfter(deadline: .now() + timeout, execute: killer)
        let data = pipe.fileHandleForReading.readDataToEndOfFile()
        p.waitUntilExit()
        killer.cancel()
        return Result(status: p.terminationReason == .exit ? p.terminationStatus : -1,
                      output: String(decoding: data, as: UTF8.self))
    }
}

public struct FolderSize: Equatable, Sendable, Identifiable {
    public let path: String
    public let bytes: Int64
    public var id: String { path }
    public init(path: String, bytes: Int64) {
        self.path = path
        self.bytes = bytes
    }
}

public enum Sizes {
    /// Sizes of a folder and its subfolders down to `depth`, using `du`.
    /// Folders macOS will not let us read are left out of the total.
    public static func measure(_ url: URL, depth: Int = 0, timeout: TimeInterval = 600) -> [FolderSize] {
        guard FileManager.default.fileExists(atPath: url.path) else { return [] }
        return parseDu(Shell.run("/usr/bin/du", ["-x", "-k", "-d", "\(depth)", url.path], timeout: timeout).output)
    }

    static func parseDu(_ text: String) -> [FolderSize] {
        text.split(separator: "\n").compactMap { line in
            let parts = line.split(separator: "\t", maxSplits: 1)
            guard parts.count == 2, let kb = Int64(parts[0].trimmingCharacters(in: .whitespaces)) else { return nil }
            return FolderSize(path: String(parts[1]), bytes: kb * 1024)
        }
    }

    /// Folders of at least `minimum`, leaving out a parent whose size is
    /// mostly explained by subfolders that are themselves in the list.
    public static func biggest(_ all: [FolderSize], minimum: Int64, limit: Int = 25) -> [FolderSize] {
        let big = all.filter { $0.bytes >= minimum }
        return big.filter { parent in
            let inside = big.filter { ($0.path as NSString).deletingLastPathComponent == parent.path }
            return inside.reduce(0) { $0 + $1.bytes } < parent.bytes * 7 / 10
        }
        .sorted { $0.bytes > $1.bytes }
        .prefix(limit).map { $0 }
    }

    /// Docker prints sizes such as "1.243GB" or "822.9MB (3%)".
    public static func parseDocker(_ text: String) -> Int64? {
        let word = text.split(separator: " ").first.map(String.init) ?? ""
        for (unit, scale) in [("TB", 1e12), ("GB", 1e9), ("MB", 1e6), ("kB", 1e3), ("B", 1.0)] where word.hasSuffix(unit) {
            return Double(word.dropLast(unit.count)).map { Int64($0 * scale) }
        }
        return nil
    }
}
