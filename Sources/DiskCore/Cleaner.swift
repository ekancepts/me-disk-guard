import Foundation

public enum Cleaner {
    public enum Failure: LocalizedError, Equatable {
        case notAllowed(String)
        case commandFailed(String)
        public var errorDescription: String? {
            switch self {
            case .notAllowed(let p): "mE - Disk Guard does not delete from \(p)."
            case .commandFailed(let c): "This command did not finish: \(c)"
            }
        }
    }

    static let fixedFolders = [
        "Library/Developer/Xcode/DerivedData",
        "Library/Developer/Xcode/iOS DeviceSupport",
        ".npm/_cacache",
        ".gradle/caches",
    ]
    /// Apple's own caches without a com.apple prefix.
    static let systemCaches: Set<String> = [
        "CloudKit", "FamilyCircle", "GameKit", "GeoServices", "PassKit", "SiriTTS", "SiriEntityCache", "TemporaryItems",
    ]

    /// The only folders this app may ever empty: the fixed list above, and
    /// one-level folders in ~/Library/Caches that are not Apple's.
    /// Anything reached through a symlink is refused.
    public static func isAllowed(_ url: URL, home: URL) -> Bool {
        let homeParts = home.standardizedFileURL.pathComponents
        let parts = url.standardizedFileURL.pathComponents
        guard parts.count > homeParts.count, Array(parts.prefix(homeParts.count)) == homeParts else { return false }
        let rest = Array(parts.dropFirst(homeParts.count))

        let isAppCache = rest.count == 3 && rest[0] == "Library" && rest[1] == "Caches"
            && !rest[2].lowercased().hasPrefix("com.apple.") && !systemCaches.contains(rest[2])
        guard isAppCache || fixedFolders.contains(rest.joined(separator: "/")) else { return false }

        var step = home
        for part in rest {
            step.appendPathComponent(part)
            let type = try? FileManager.default.attributesOfItem(atPath: step.path)[.type] as? FileAttributeType
            if type != .typeDirectory { return false }
        }
        return true
    }

    /// Deletes what is inside the folder and keeps the folder. Returns how many entries could not be deleted.
    public static func empty(_ url: URL, home: URL) throws -> Int {
        guard isAllowed(url, home: home) else { throw Failure.notAllowed(url.path) }
        let fm = FileManager.default
        var failed = 0
        for name in try fm.contentsOfDirectory(atPath: url.path) {
            do { try fm.removeItem(at: url.appendingPathComponent(name)) } catch { failed += 1 }
        }
        return failed
    }

    /// Blocking: call off the main thread.
    public static func perform(_ item: CleanItem, home: URL = URL(fileURLWithPath: NSHomeDirectory())) throws -> Int {
        switch item.action {
        case .clear(let url):
            return try empty(url, home: home)
        case .run(let tool, let args):
            let line = ([tool] + args).joined(separator: " ")
            guard let path = Shell.find(tool), Shell.run(path, args, timeout: 900).status == 0 else {
                throw Failure.commandFailed(line)
            }
            return 0
        case .guide:
            throw Failure.notAllowed(item.title)
        }
    }

    /// True if a running app owns this cache: "Google" matches com.google.Chrome,
    /// "com.foo.app.ShipIt" matches com.foo.app.
    public static func isInUse(_ names: [String], runningBundleIDs: [String], runningNames: [String]) -> Bool {
        names.contains { raw in
            let name = raw.lowercased()
            return runningNames.contains { $0.lowercased() == name } || runningBundleIDs.contains { raw in
                let id = raw.lowercased()
                return id == name || name.hasPrefix(id + ".") || (name.contains(".") && id.hasPrefix(name + "."))
                    || (!name.contains(".") && id.split(separator: ".").dropFirst().contains(Substring(name)))
            }
        }
    }
}
