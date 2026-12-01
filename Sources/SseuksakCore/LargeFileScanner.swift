import Foundation

public struct LargeFile: Codable, Identifiable, Sendable, Hashable {
    /// 홈 기준 경로(`~/…`). 스캔 결과 안에서 유일하다.
    public let id: String
    public let path: String
    public let name: String
    public let size: Int64
    public let modified: Date?

    public var url: URL { URL(fileURLWithPath: path) }
}

public struct LargeFileScanResult: Codable, Sendable {
    public var scannedAt: Date
    public var minimumSize: Int64
    public var files: [LargeFile]
    /// 권한이 없어 읽지 못한 폴더(`~/…`)
    public var unreadable: [String]

    public init(scannedAt: Date, minimumSize: Int64, files: [LargeFile], unreadable: [String]) {
        self.scannedAt = scannedAt
        self.minimumSize = minimumSize
        self.files = files
        self.unreadable = unreadable
    }

    public func file(id: String) -> LargeFile? { files.first { $0.id == id } }

    /// 휴지통으로 옮긴 파일을 목록에서 뺀다.
    public mutating func remove(ids: Set<String>) { files.removeAll { ids.contains($0.id) } }
}

/// 홈 폴더에서 큰 파일을 찾는다. `~/Library`, 음악 · TV 보관함, 숨김 폴더 · 파일, 패키지(.app 등) 안은 보지 않는다.
public struct LargeFileScanner: Sendable {
    public let home: URL
    /// 살펴볼 폴더(기본은 홈 폴더). 홈 폴더 안이어야 휴지통 이동이 허용된다.
    public let root: URL
    public let minimumSize: Int64
    public let excluded: [URL]

    public init(home: URL, root: URL? = nil, minimumSize: Int64 = 100 * 1_000_000, excluded: [URL]? = nil) {
        self.home = home.standardizedFileURL
        self.root = (root ?? home).standardizedFileURL
        self.minimumSize = minimumSize
        self.excluded = excluded ?? LargeFileScanner.defaultExcluded(home: self.home)
    }

    /// 기본으로 빼는 폴더: `~/Library`, 음악 · TV 앱 보관함.
    /// 보관함 안의 파일을 따로 지우면 보관함이 깨지고, 보관함 폴더는 macOS 권한 확인에서 오래 멈출 수 있다.
    public static func defaultExcluded(home: URL) -> [URL] {
        ["Library", "Music/Music", "Music/iTunes", "Movies/TV"].map { home.appendingPathComponent($0) }
    }

    public func scan(
        progress: @Sendable (ScanProgress) -> Void = { _ in },
        isCancelled: @Sendable () -> Bool = { false }
    ) throws -> LargeFileScanResult {
        let keys: [URLResourceKey] = [.isRegularFileKey, .isDirectoryKey, .isSymbolicLinkKey,
                                      .totalFileAllocatedSizeKey, .fileAllocatedSizeKey, .fileSizeKey,
                                      .contentModificationDateKey]
        let excludedPaths = Set(excluded.map { $0.standardizedFileURL.path })
        let unreadableBox = UnreadableBox()
        guard let enumerator = FileManager.default.enumerator(
            at: root, includingPropertiesForKeys: keys,
            options: [.skipsHiddenFiles, .skipsPackageDescendants],
            errorHandler: { url, _ in unreadableBox.add(url); return true }
        ) else {
            return LargeFileScanResult(scannedAt: Date(), minimumSize: minimumSize, files: [], unreadable: [tildePath(root, home: home)])
        }

        var files: [LargeFile] = []
        var count = 0
        var lastTopLevel = ""
        for case let url as URL in enumerator {
            count += 1
            if count % 500 == 0 {
                if isCancelled() { throw CancellationError() }
            }
            if count % 5000 == 0 {
                progress(ScanProgress(fraction: -1, message: "\(lastTopLevel) 살펴보는 중 · 파일 \(count.formatted())개 확인 · 큰 파일 \(files.count)개"))
            }
            guard let v = try? url.resourceValues(forKeys: Set(keys)) else { continue }
            if v.isDirectory == true {
                if excludedPaths.contains(url.standardizedFileURL.path) { enumerator.skipDescendants() }
                if enumerator.level == 1 {
                    lastTopLevel = tildePath(url, home: home)
                    progress(ScanProgress(fraction: -1, message: "\(lastTopLevel) 살펴보는 중 · 파일 \(count.formatted())개 확인 · 큰 파일 \(files.count)개"))
                }
                continue
            }
            guard v.isRegularFile == true, v.isSymbolicLink != true else { continue }
            let size = Int64(SizeCalculator.fileSize(v))
            guard size >= minimumSize else { continue }
            files.append(LargeFile(id: tildePath(url, home: home), path: url.path, name: url.lastPathComponent,
                                   size: size, modified: v.contentModificationDate))
        }
        files.sort { $0.size > $1.size }
        let unreadable = unreadableBox.urls.map { tildePath($0, home: home) }.sorted()
        return LargeFileScanResult(scannedAt: Date(), minimumSize: minimumSize, files: files, unreadable: unreadable)
    }
}

final class UnreadableBox: @unchecked Sendable {
    private let lock = NSLock()
    private var _urls: [URL] = []
    func add(_ url: URL) { lock.lock(); _urls.append(url); lock.unlock() }
    var urls: [URL] { lock.lock(); defer { lock.unlock() }; return _urls }
}
