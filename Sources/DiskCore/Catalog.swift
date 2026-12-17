import Foundation

public struct CleanItem: Identifiable, Equatable, Sendable {
    public enum Action: Equatable, Sendable {
        /// Delete what is inside this folder. `Cleaner` refuses any folder not on its own list.
        case clear(URL)
        /// Run a tool that does its own clean-up.
        case run(tool: String, args: [String])
        /// The app never deletes this: it explains how, and opens the place.
        case guide(command: String?)
    }

    public let id: String
    public let title: String
    /// What it is, and what happens once it is gone.
    public let about: String
    public let how: String
    public let action: Action
    public let bytes: Int64?
    public let reveal: URL?
    /// Bundle ids that must not be running while this is cleared.
    public let quitFirst: [String]

    public init(id: String, title: String, about: String, how: String, action: Action,
                bytes: Int64?, reveal: URL? = nil, quitFirst: [String] = []) {
        self.id = id
        self.title = title
        self.about = about
        self.how = how
        self.action = action
        self.bytes = bytes
        self.reveal = reveal
        self.quitFirst = quitFirst
    }

    public var isGuide: Bool { if case .guide = action { true } else { false } }
}

public struct Catalog: Sendable {
    let home: URL
    static let minimum: Int64 = 100_000_000

    public init(home: URL = URL(fileURLWithPath: NSHomeDirectory())) { self.home = home }

    private func at(_ path: String) -> URL { home.appendingPathComponent(path) }

    public struct Part: Sendable {
        public let name: String
        public let measure: @Sendable () -> [CleanItem]
    }

    /// The parts of a scan, each app cache on its own because one can hold millions of files.
    /// Each part blocks while it measures, so run them off the main thread.
    public func parts() -> [Part] {
        let root = at("Library/Caches")
        let names = (try? FileManager.default.contentsOfDirectory(atPath: root.path)) ?? []
        let caches = names.sorted().map { root.appendingPathComponent($0) }
            .filter { Cleaner.isAllowed($0, home: home) }
            .map { url in Part(name: "\(url.lastPathComponent) cache") { appCache(url) } }
        return [
            Part(name: "Docker") { docker() },
            Part(name: "developer files") { developerFiles() },
            Part(name: "models, simulators and downloads") { guides() },
        ] + caches
    }

    /// Tools that do not fetch their files again by themselves.
    static let reinstall = [
        "ms-playwright": "Test browsers for Playwright. Tests fail until you run: npx playwright install",
        "Cypress": "The Cypress test app. Tests fail until you run: npx cypress install",
    ]
    /// Cache folders whose name does not match the owning app.
    static let owners = ["BraveSoftware": "com.brave.Browser", "Code": "com.microsoft.VSCode"]

    func appCache(_ url: URL) -> [CleanItem] {
        guard let bytes = Sizes.measure(url, timeout: 1800).last?.bytes, bytes >= Self.minimum else { return [] }
        let name = url.lastPathComponent
        return [CleanItem(
            id: "cache-" + name, title: "\(name) cache",
            about: Self.reinstall[name] ?? "Temporary files kept by an app or tool. It makes or downloads them again when needed, so the first use afterwards may be slower.",
            how: "Press Clear. If the app is open, quit it first.",
            action: .clear(url), bytes: bytes, reveal: url,
            quitFirst: [name] + [Self.owners[name]].compactMap { $0 })]
    }

    func developerFiles() -> [CleanItem] {
        let xcode = ["com.apple.dt.Xcode"]
        let list: [(String, String, String, [String])] = [
            ("Library/Developer/Xcode/DerivedData", "Xcode build files",
             "Build output and indexes. Xcode makes them again; the next build of each project is slower.", xcode),
            ("Library/Developer/Xcode/iOS DeviceSupport", "iPhone and iPad support files",
             "Debug files copied from devices you connected. Xcode copies them again the next time you connect one, which takes a few minutes.", xcode),
            (".npm/_cacache", "npm download cache",
             "Packages npm already downloaded. Your projects and their node_modules are not touched; npm downloads again when needed.", []),
            (".gradle/caches", "Gradle cache",
             "Android build downloads. The next Android build downloads them again and needs the internet.", ["com.google.android.studio"]),
        ]
        return list.compactMap { path, title, about, quit in
            let url = at(path)
            guard let bytes = Sizes.measure(url).last?.bytes, bytes >= Self.minimum else { return nil }
            return CleanItem(id: path, title: title, about: about, how: "Press Clear.",
                             action: .clear(url), bytes: bytes, reveal: url, quitFirst: quit)
        }
    }

    func docker() -> [CleanItem] {
        guard let docker = Shell.find("docker") else { return [] }
        let out = Shell.run(docker, ["system", "df", "--format", "{{.Type}}|{{.Size}}|{{.Reclaimable}}"], timeout: 60)
        return out.status == 0 ? Self.dockerItems(out.output) : []
    }

    static func dockerItems(_ text: String) -> [CleanItem] {
        var items: [CleanItem] = []
        for line in text.split(separator: "\n") {
            let f = line.split(separator: "|", omittingEmptySubsequences: false).map(String.init)
            guard f.count == 3, let size = Sizes.parseDocker(f[1]), let spare = Sizes.parseDocker(f[2]) else { continue }
            switch f[0] {
            case "Build Cache" where spare >= minimum:
                items.append(CleanItem(
                    id: "docker-build", title: "Docker build cache",
                    about: "Saved steps from image builds. Images, containers and volumes are not touched; the next build is slower.",
                    how: "Press Clear. It runs: docker builder prune -af",
                    action: .run(tool: "docker", args: ["builder", "prune", "-af"]), bytes: spare))
            case "Images" where size >= minimum:
                items.append(CleanItem(
                    id: "docker-images", title: "Docker images",
                    about: "All images on this Mac. Removing an unused one means pulling or building it again.",
                    how: "Docker Desktop → Images: delete the ones you do not need. The command below removes every image that has no container, so read the list first.",
                    action: .guide(command: "docker image prune -a"), bytes: size))
            case "Local Volumes" where size >= minimum:
                items.append(CleanItem(
                    id: "docker-volumes", title: "Docker volumes",
                    about: "Data saved by containers, databases included. Once deleted it cannot be brought back.",
                    how: "Docker Desktop → Volumes: check each one before you delete it. Do not prune volumes in bulk.",
                    action: .guide(command: "docker volume ls"), bytes: size))
            default: break
            }
        }
        return items
    }

    func guides() -> [CleanItem] {
        let list: [(String, String, String, String, String?)] = [
            (".cache/huggingface", "Downloaded AI models (Hugging Face)",
             "Models used by MLX and similar tools. A deleted model must be downloaded again.",
             "Open the hub folder and delete the models you no longer use.", nil),
            (".cache/whisper", "Whisper speech models",
             "Speech-to-text models. They download again on next use.",
             "Open the folder and delete the sizes you do not use.", nil),
            (".ollama/models", "Ollama models",
             "Local AI models. A deleted model must be downloaded again.",
             "List the models, then remove one with: ollama rm <name>", "ollama list"),
            ("Library/Developer/CoreSimulator/Devices", "iOS Simulators",
             "Simulated iPhones and iPads with the apps and data inside them.",
             "The command below removes only simulators this Xcode can no longer run. Delete others in Xcode → Window → Devices and Simulators.",
             "xcrun simctl delete unavailable"),
            ("Library/Developer/Xcode/Archives", "Xcode archives",
             "Builds you archived or shipped. You need them to read crash reports from those versions.",
             "Xcode → Window → Organizer: delete old versions you no longer support.", nil),
            ("Library/Application Support/MobileSync/Backup", "iPhone and iPad backups",
             "Full device backups. Keep the newest one unless you back up to iCloud.",
             "Finder → your device → Manage Backups: delete the old ones.", nil),
            ("Downloads", "Downloads folder",
             "Your own files. Old installers (.dmg, .pkg, .zip) are usually the easy win.",
             "Open it, sort by size, and move what you do not need to the Trash.", nil),
        ]
        var items = list.compactMap { path, title, about, how, command -> CleanItem? in
            let url = at(path)
            guard let bytes = Sizes.measure(url).last?.bytes, bytes >= Self.minimum else { return nil }
            return CleanItem(id: path, title: title, about: about, how: how,
                             action: .guide(command: command), bytes: bytes, reveal: url)
        }
        // macOS hides the Trash size from apps, so list it without one if it cannot be read.
        let trash = at(".Trash")
        let readable = (try? FileManager.default.contentsOfDirectory(atPath: trash.path)) != nil
        let trashBytes = readable ? Sizes.measure(trash).last?.bytes : nil
        if !readable || (trashBytes ?? 0) >= Self.minimum {
            items.append(CleanItem(
                id: "trash", title: "Trash",
                about: "Files in the Trash still take up space until you empty it. Emptying cannot be undone.",
                how: "Open the Trash, check it, then press Empty.",
                action: .guide(command: nil), bytes: trashBytes, reveal: trash))
        }
        return items
    }

    /// Slow (minutes): walks the whole home folder plus Homebrew and /Library.
    public func biggestFolders() -> [FolderSize] {
        let all = Sizes.measure(home, depth: 4, timeout: 3600)
            + Sizes.measure(URL(fileURLWithPath: "/opt/homebrew"), depth: 2, timeout: 900)
            + Sizes.measure(URL(fileURLWithPath: "/Library"), depth: 3, timeout: 900)
        return Sizes.biggest(all, minimum: 3_000_000_000)
    }
}
