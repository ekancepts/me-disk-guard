import Foundation
import Testing
@testable import DiskCore

/// #expect cannot call a mutating method, so the tests go through a class.
final class Box {
    var policy = AlertPolicy()
    func shouldAlert(percent: Double, limit: Double, now: Date) -> Bool {
        policy.shouldAlert(percent: percent, limit: limit, now: now)
    }
}

@Suite struct AlertTests {
    let t0 = Date(timeIntervalSince1970: 0)

    @Test func alertsOnceOnCrossing() {
        let p = Box()
        #expect(!p.shouldAlert(percent: 74.9, limit: 75, now: t0))
        #expect(p.shouldAlert(percent: 75, limit: 75, now: t0))
        #expect(!p.shouldAlert(percent: 76, limit: 75, now: t0 + 60))
    }

    @Test func alertsAgainAfterFivePointsOrADay() {
        let p = Box()
        _ = p.shouldAlert(percent: 75, limit: 75, now: t0)
        #expect(p.shouldAlert(percent: 80, limit: 75, now: t0 + 60))
        #expect(!p.shouldAlert(percent: 81, limit: 75, now: t0 + 120))
        #expect(p.shouldAlert(percent: 81, limit: 75, now: t0 + 60 + 86_400))
    }

    @Test func hoveringAtTheLimitDoesNotRepeat() {
        let p = Box()
        _ = p.shouldAlert(percent: 75, limit: 75, now: t0)
        #expect(!p.shouldAlert(percent: 74.5, limit: 75, now: t0 + 60))
        #expect(!p.shouldAlert(percent: 75.1, limit: 75, now: t0 + 120))
        #expect(!p.shouldAlert(percent: 73.9, limit: 75, now: t0 + 180))
        #expect(p.shouldAlert(percent: 75.1, limit: 75, now: t0 + 240))
    }

    @Test func usageMath() {
        let u = DiskUsage(total: 1000, free: 200)
        #expect(u.percent == 80)
        #expect(u.bytesOver(limit: 75) == 50)
        #expect(u.bytesOver(limit: 85) == 0)
    }
}

@Suite struct SizeTests {
    @Test func parsesDockerAndDu() {
        #expect(Sizes.parseDocker("1.5GB") == 1_500_000_000)
        #expect(Sizes.parseDocker("822.9MB (3%)") == 822_900_000)
        #expect(Sizes.parseDocker("0B") == 0)
        #expect(Sizes.parseDocker("junk") == nil)
        #expect(Sizes.parseDu("  8\t/a/b c\n") == [FolderSize(path: "/a/b c", bytes: 8192)])
    }

    @Test func dockerNeverOffersToClearImagesOrVolumes() {
        let items = Catalog.dockerItems("Images|26GB|800MB (3%)\nLocal Volumes|22GB|6GB (29%)\nBuild Cache|1.6GB|1.2GB")
        #expect(items.count == 3)
        #expect(items.filter { !$0.isGuide }.map(\.id) == ["docker-build"])
    }

    @Test func biggestSkipsParentsExplainedByChildren() {
        let all = [FolderSize(path: "/h", bytes: 100), FolderSize(path: "/h/a", bytes: 90), FolderSize(path: "/h/b", bytes: 5)]
        #expect(Sizes.biggest(all, minimum: 10).map(\.path) == ["/h/a"])
    }
}

@Suite struct CleanerTests {
    let home: URL
    let fm = FileManager.default

    init() throws {
        home = URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent(UUID().uuidString)
        for d in ["Library/Caches/Tool/sub", "Library/Caches/com.apple.Safari", "Library/Caches/CloudKit",
                  "Documents/work", ".gradle/caches", "Library/Developer/Xcode/Archives"] {
            try fm.createDirectory(at: home.appendingPathComponent(d), withIntermediateDirectories: true)
        }
        try Data("x".utf8).write(to: home.appendingPathComponent("Documents/work/keep.txt"))
    }

    func allowed(_ p: String) -> Bool { Cleaner.isAllowed(home.appendingPathComponent(p), home: home) }

    @Test func onlyListedFoldersAreAllowed() {
        #expect(allowed("Library/Caches/Tool"))
        #expect(allowed(".gradle/caches"))
        for p in ["", "Library", "Library/Caches", "Library/Caches/Tool/sub", "Library/Caches/com.apple.Safari",
                  "Library/Caches/CloudKit", "Documents/work", "Library/Developer/Xcode/Archives",
                  "Library/Caches/../../Documents", "Library/Caches/Missing"] {
            #expect(!allowed(p), "\(p)")
        }
        #expect(!Cleaner.isAllowed(URL(fileURLWithPath: "/Library/Caches/Tool"), home: home))
    }

    @Test func symlinksAreNeverFollowed() throws {
        let docs = home.appendingPathComponent("Documents/work")
        try fm.createSymbolicLink(at: home.appendingPathComponent("Library/Caches/Link"), withDestinationURL: docs)
        #expect(!allowed("Library/Caches/Link"))
        // A link inside a cache is removed, its target is not.
        let tool = home.appendingPathComponent("Library/Caches/Tool")
        try fm.createSymbolicLink(at: tool.appendingPathComponent("inner"), withDestinationURL: docs)
        #expect(try Cleaner.empty(tool, home: home) == 0)
        #expect(try fm.contentsOfDirectory(atPath: tool.path).isEmpty)
        #expect(fm.fileExists(atPath: docs.appendingPathComponent("keep.txt").path))
    }

    @Test func refusesOtherFoldersAndGuides() {
        #expect(throws: Cleaner.Failure.self) { try Cleaner.empty(home.appendingPathComponent("Documents/work"), home: home) }
        let guide = CleanItem(id: "g", title: "G", about: "", how: "", action: .guide(command: nil), bytes: 1)
        #expect(throws: Cleaner.Failure.self) { try Cleaner.perform(guide, home: home) }
        #expect(fm.fileExists(atPath: home.appendingPathComponent("Documents/work/keep.txt").path))
    }

    @Test func noticesRunningApps() {
        func used(_ n: String) -> Bool {
            Cleaner.isInUse([n], runningBundleIDs: ["com.google.Chrome", "com.foo.app"], runningNames: ["Docker Desktop"])
        }
        #expect(used("Google"))
        #expect(used("com.foo.app"))
        #expect(used("com.foo.app.ShipIt"))
        #expect(used("Docker Desktop"))
        #expect(!used("Homebrew"))
        #expect(!used("com"))
    }
}
