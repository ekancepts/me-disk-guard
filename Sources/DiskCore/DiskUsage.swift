import Foundation

public struct DiskUsage: Equatable, Sendable {
    public let total: Int64
    public let free: Int64
    /// Space macOS says it can free by itself when an app needs it (snapshots, purgeable files).
    public let purgeable: Int64

    public init(total: Int64, free: Int64, purgeable: Int64 = 0) {
        self.total = total
        self.free = free
        self.purgeable = purgeable
    }

    public var used: Int64 { total - free }
    public var percent: Double { total > 0 ? Double(used) / Double(total) * 100 : 0 }

    /// How much must be cleared to get back under `limit` percent.
    public func bytesOver(limit: Double) -> Int64 {
        max(0, used - Int64(Double(total) * limit / 100))
    }

    public static func current() -> DiskUsage? {
        // A fresh URL each time: URL caches resource values.
        let url = URL(fileURLWithPath: NSHomeDirectory())
        guard let v = try? url.resourceValues(forKeys: [
            .volumeTotalCapacityKey, .volumeAvailableCapacityKey, .volumeAvailableCapacityForImportantUsageKey,
        ]), let total = v.volumeTotalCapacity, let free = v.volumeAvailableCapacity else { return nil }
        let important = v.volumeAvailableCapacityForImportantUsage ?? Int64(free)
        return DiskUsage(total: Int64(total), free: Int64(free), purgeable: max(0, important - Int64(free)))
    }
}

/// Decides when to alert: on crossing the limit, then again only if the disk
/// grows 5 more points or a day passes. Re-arms once usage is 1 point under the limit.
public struct AlertPolicy: Codable, Equatable, Sendable {
    public private(set) var lastPercent: Double?
    public private(set) var lastDate: Date?

    public init() {}

    public mutating func shouldAlert(percent: Double, limit: Double, now: Date) -> Bool {
        guard percent >= limit else {
            if percent < limit - 1 { reset() }
            return false
        }
        if let lastPercent, let lastDate,
           percent < lastPercent + 5, now.timeIntervalSince(lastDate) < 86_400 { return false }
        lastPercent = percent
        lastDate = now
        return true
    }

    public mutating func reset() {
        lastPercent = nil
        lastDate = nil
    }
}
