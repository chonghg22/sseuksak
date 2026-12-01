import Foundation

/// 디스크 전체 · 사용 · 여유 용량
public struct DiskSpace: Codable, Sendable, Equatable {
    public var total: Int64
    /// 여유(정리 가능한 공간 포함, Finder와 같은 값)
    public var available: Int64
    public var used: Int64 { max(0, total - available) }
    public var usedFraction: Double { total > 0 ? Double(used) / Double(total) : 0 }

    public init(total: Int64, available: Int64) {
        self.total = total
        self.available = available
    }

    /// `url`이 있는 디스크의 용량
    public static func forVolume(containing url: URL) -> DiskSpace? {
        guard let v = try? url.resourceValues(forKeys: [.volumeTotalCapacityKey,
                                                        .volumeAvailableCapacityForImportantUsageKey,
                                                        .volumeAvailableCapacityKey]),
              let total = v.volumeTotalCapacity else { return nil }
        let available = v.volumeAvailableCapacityForImportantUsage ?? Int64(v.volumeAvailableCapacity ?? 0)
        return DiskSpace(total: Int64(total), available: available)
    }
}

/// 바이트를 사람이 읽는 형식으로(예: "1.6 GB"). 10진 단위(Finder와 같다).
public func formatBytes(_ bytes: Int64) -> String {
    let formatter = ByteCountFormatter()
    formatter.countStyle = .file
    formatter.allowsNonnumericFormatting = false
    return formatter.string(fromByteCount: bytes)
}
