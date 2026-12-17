import AppKit
import DiskCore
import SwiftUI
import UserNotifications

@MainActor
final class AppModel: NSObject, ObservableObject {
    static let shared = AppModel()

    @Published private(set) var usage = DiskUsage.current() ?? DiskUsage(total: 0, free: 0)
    @Published private(set) var items: [CleanItem] = []
    @Published private(set) var scanning = false
    @Published private(set) var measuring: [String] = []
    @Published private(set) var clearing: String?
    @Published private(set) var folders: [FolderSize]?
    @Published private(set) var findingFolders = false
    @Published var message: String?
    @Published var limit: Double {
        didSet { UserDefaults.standard.set(limit, forKey: "limit") }
    }

    private var policy: AlertPolicy {
        didSet { UserDefaults.standard.set(try? JSONEncoder().encode(policy), forKey: "policy") }
    }
    private var timer: Timer?
    private var window: NSWindow?

    var isOver: Bool { usage.percent >= limit }

    override private init() {
        let defaults = UserDefaults.standard
        limit = defaults.object(forKey: "limit") as? Double ?? 75
        policy = defaults.data(forKey: "policy").flatMap { try? JSONDecoder().decode(AlertPolicy.self, from: $0) } ?? AlertPolicy()
        super.init()
    }

    func start() {
        let center = UNUserNotificationCenter.current()
        center.delegate = self
        center.setNotificationCategories([UNNotificationCategory(
            identifier: "disk",
            actions: [UNNotificationAction(identifier: "show", title: "See what to clear", options: .foreground)],
            intentIdentifiers: [])])
        Task {
            _ = try? await center.requestAuthorization(options: [.alert, .sound])
            check()
            timer = Timer.scheduledTimer(withTimeInterval: 60, repeats: true) { _ in
                Task { @MainActor in AppModel.shared.check() }
            }
        }
        if !UserDefaults.standard.bool(forKey: "opened") {
            UserDefaults.standard.set(true, forKey: "opened")
            showWindow()
        }
    }

    func check() {
        guard let now = DiskUsage.current() else { return }
        usage = now
        if policy.shouldAlert(percent: now.percent, limit: limit, now: Date()) { alert() }
    }

    /// Called when the user finishes changing the limit.
    func limitChanged() {
        policy.reset()
        check()
    }

    private func alert() {
        let content = UNMutableNotificationContent()
        content.title = "Disk is \(Int(usage.percent))% full"
        content.body = "Your limit is \(Int(limit))%. Clear \(usage.bytesOver(limit: limit).size) to get back under it."
        content.sound = .default
        content.categoryIdentifier = "disk"
        Task {
            let center = UNUserNotificationCenter.current()
            let allowed = await center.notificationSettings().authorizationStatus == .authorized
            do {
                guard allowed else { throw CancellationError() }
                try await center.add(UNNotificationRequest(identifier: "disk", content: content, trigger: nil))
            } catch {
                showWindow()  // Notifications are off: the alert must still be seen.
            }
        }
    }

    func showWindow() {
        if window == nil {
            let w = NSWindow(contentViewController: NSHostingController(rootView: MainView(model: self)))
            w.title = "mE - Disk Guard"
            w.styleMask = [.titled, .closable, .miniaturizable, .resizable]
            w.setContentSize(NSSize(width: 660, height: 720))
            w.isReleasedWhenClosed = false
            w.center()
            window = w
        }
        window?.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
        check()
        if items.isEmpty { scan() }
    }

    private static func sorted(_ items: [CleanItem]) -> [CleanItem] {
        items.sorted { ($0.bytes ?? 0) > ($1.bytes ?? 0) }
    }

    func scan() {
        guard !scanning else { return }
        scanning = true
        Task {
            // Four at a time. Show each part as it arrives; drop what is gone only at the end.
            var found: [CleanItem] = []
            var waiting = Catalog().parts()[...]
            await withTaskGroup(of: (String, [CleanItem]).self) { group in
                while true {
                    while measuring.count < 4, let part = waiting.popFirst() {
                        measuring.append(part.name)
                        group.addTask(priority: .utility) { (part.name, part.measure()) }
                    }
                    guard let (name, some) = await group.next() else { break }
                    measuring.removeAll { $0 == name }
                    found += some
                    let ids = Set(found.map(\.id))
                    items = Self.sorted(found + items.filter { !ids.contains($0.id) })
                }
            }
            items = Self.sorted(found)
            scanning = false
            snapshotForTesting()
        }
    }

    /// DISKGUARD_SNAPSHOT=<file.png> saves a picture of the window after a scan.
    private func snapshotForTesting() {
        guard let path = ProcessInfo.processInfo.environment["DISKGUARD_SNAPSHOT"], let window else { return }
        Task {
            window.setContentSize(NSSize(width: 660, height: 2400))
            try? await Task.sleep(for: .seconds(2))
            guard let view = window.contentView, let rep = view.bitmapImageRepForCachingDisplay(in: view.bounds) else { return }
            view.cacheDisplay(in: view.bounds, to: rep)
            try? rep.representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: path))
            window.setContentSize(NSSize(width: 660, height: 720))
        }
    }

    func findFolders() {
        guard !findingFolders else { return }
        findingFolders = true
        Task {
            folders = await Task.detached(priority: .utility) { Catalog().biggestFolders() }.value
            findingFolders = false
        }
    }

    func clear(_ item: CleanItem) {
        guard clearing == nil else { return }
        let apps = NSWorkspace.shared.runningApplications
        if Cleaner.isInUse(item.quitFirst, runningBundleIDs: apps.compactMap(\.bundleIdentifier),
                           runningNames: apps.compactMap(\.localizedName)) {
            message = "\(item.title) is in use. Quit the app that uses it, then press Clear again."
            return
        }
        let ask = NSAlert()
        ask.messageText = "Clear \(item.title)?"
        ask.informativeText = "\(item.about)\n\nThis deletes about \((item.bytes ?? 0).size) and cannot be undone."
        ask.alertStyle = .warning
        ask.addButton(withTitle: "Cancel")
        ask.addButton(withTitle: "Clear").hasDestructiveAction = true
        guard ask.runModal() == .alertSecondButtonReturn else { return }

        clearing = item.id
        let before = usage.free
        Task {
            let result = await Task.detached(priority: .userInitiated) { Result { try Cleaner.perform(item) } }.value
            clearing = nil
            check()
            switch result {
            case .success(let failed):
                let freed = max(0, usage.free - before)
                var text = "\(item.title) cleared. Free space went up by \(freed.size)."
                if failed > 0 { text += " \(failed) entries could not be deleted (in use or protected)." }
                if freed < (item.bytes ?? 0) / 2 {
                    text += " macOS can take a while to show the rest, for example while a local Time Machine snapshot still holds it."
                }
                message = text
            case .failure(let error):
                message = error.localizedDescription
            }
            scan()
        }
    }
}

extension AppModel: UNUserNotificationCenterDelegate {
    nonisolated func userNotificationCenter(_ center: UNUserNotificationCenter,
                                            willPresent notification: UNNotification) async -> UNNotificationPresentationOptions {
        [.banner, .list, .sound]
    }

    nonisolated func userNotificationCenter(_ center: UNUserNotificationCenter,
                                            didReceive response: UNNotificationResponse) async {
        if response.actionIdentifier != UNNotificationDismissActionIdentifier {
            await AppModel.shared.showWindow()
        }
    }
}

extension Int64 {
    var size: String { ByteCountFormatter.string(fromByteCount: self, countStyle: .file) }
}
