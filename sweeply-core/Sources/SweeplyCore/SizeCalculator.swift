import Foundation

/// 디스크에서 실제로 차지하는 크기(할당 크기)를 잰다. 심볼릭 링크는 따라가지 않는다.
public enum SizeCalculator {
    public struct Measurement: Sendable, Equatable {
        public var bytes: Int64
        public var fileCount: Int
        /// 권한 등으로 읽지 못한 곳이 있었는지
        public var hadUnreadable: Bool
    }

    static let keys: [URLResourceKey] = [.isDirectoryKey, .isSymbolicLinkKey, .totalFileAllocatedSizeKey, .fileAllocatedSizeKey, .fileSizeKey]

    /// 파일 하나 또는 폴더 전체의 크기.
    public static func measure(_ url: URL, isCancelled: () -> Bool = { false }) -> Measurement {
        var result = Measurement(bytes: 0, fileCount: 0, hadUnreadable: false)
        guard let values = try? url.resourceValues(forKeys: Set(keys)) else {
            // 없으면 0, 있는데 못 읽으면 읽지 못함으로 본다
            result.hadUnreadable = FileManager.default.fileExists(atPath: url.path)
            return result
        }
        if values.isSymbolicLink == true || values.isDirectory != true {
            result.bytes = Int64(fileSize(values))
            result.fileCount = 1
            return result
        }
        var unreadable = false
        guard let enumerator = FileManager.default.enumerator(
            at: url, includingPropertiesForKeys: keys, options: [],
            errorHandler: { _, _ in unreadable = true; return true }
        ) else {
            result.hadUnreadable = true
            return result
        }
        var counter = 0
        for case let child as URL in enumerator {
            counter += 1
            if counter % 2000 == 0, isCancelled() { break }
            guard let v = try? child.resourceValues(forKeys: Set(keys)) else { unreadable = true; continue }
            if v.isDirectory == true && v.isSymbolicLink != true { continue }
            result.bytes += Int64(fileSize(v))
            result.fileCount += 1
        }
        result.hadUnreadable = unreadable
        return result
    }

    /// 여러 경로의 크기 합.
    public static func measure(_ urls: [URL], isCancelled: () -> Bool = { false }) -> Measurement {
        var total = Measurement(bytes: 0, fileCount: 0, hadUnreadable: false)
        for url in urls {
            if isCancelled() { break }
            let m = measure(url, isCancelled: isCancelled)
            total.bytes += m.bytes
            total.fileCount += m.fileCount
            total.hadUnreadable = total.hadUnreadable || m.hadUnreadable
        }
        return total
    }

    static func fileSize(_ v: URLResourceValues) -> Int {
        v.totalFileAllocatedSize ?? v.fileAllocatedSize ?? v.fileSize ?? 0
    }
}
