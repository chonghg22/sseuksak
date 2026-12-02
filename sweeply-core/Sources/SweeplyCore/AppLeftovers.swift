import CoreServices
import Foundation
import SQLite3

/// 앱을 휴지통으로 옮긴 뒤 Launchpad · Dock에 남는 그 앱의 칸(물음표 아이콘)을 없앤다.
///
/// 보통은 Dock이 알아서 지우지만, 같은 번들 ID가 LaunchServices에 다른 곳(예: 꺼낸 설치 DMG)으로
/// 남아 있으면 Launchpad 항목이 휴지통 속 앱을 가리킨 채 남는다. 그럴 때만 그 앱의 항목 하나를 지운다.
///
/// - 지우는 것은 번들 ID가 같은 Launchpad 항목과 Dock 칸뿐이다. Launchpad 배치를 초기화하지 않는다.
/// - 그 번들 ID의 앱이 휴지통 밖 어딘가에 아직 있으면 아무것도 하지 않는다.
/// - Dock이 스스로 지우도록 잠깐 기다린 뒤에도 남아 있을 때만 지우고, 실제로 지운 것이 있을 때만 Dock을 한 번 다시 띄운다.
/// - Launchpad 데이터베이스가 없거나 모양이 다르면(Launchpad가 없는 macOS 등) 조용히 건너뛴다.
public struct AppLeftoverCleaner: Sendable {
    /// Launchpad 데이터베이스(없으면 Launchpad 정리를 건너뛴다)
    public var launchpadDatabase: URL?
    public var dock: DockTileStore?
    /// 번들 ID의 앱이 휴지통 밖에 아직 있는지(지운 앱의 경로는 빼고 본다)
    public var hasLiveCopy: @Sendable (_ bundleID: String, _ removedAppPath: String) -> Bool
    /// Dock을 다시 띄운다
    public var restartDock: @Sendable () -> Bool
    /// Dock이 스스로 지우기를 기다리는 시간
    public var settleTime: TimeInterval

    public init(launchpadDatabase: URL?, dock: DockTileStore?,
                hasLiveCopy: @escaping @Sendable (String, String) -> Bool,
                restartDock: @escaping @Sendable () -> Bool, settleTime: TimeInterval = 6) {
        self.launchpadDatabase = launchpadDatabase
        self.dock = dock
        self.hasLiveCopy = hasLiveCopy
        self.restartDock = restartDock
        self.settleTime = settleTime
    }

    /// 이 맥의 Launchpad · Dock
    public static func live() -> AppLeftoverCleaner {
        AppLeftoverCleaner(launchpadDatabase: liveLaunchpadDatabase(), dock: SystemDockTiles(),
                           hasLiveCopy: liveCopyExists, restartDock: restartLiveDock)
    }

    public struct Result: Equatable, Sendable {
        public var launchpadItems = 0
        public var dockTiles = 0
        public var restartedDock = false
        /// 건너뛴 이유(사람에게 보이지 않아도 되는 것)
        public var skipped: String?

        public init() {}

        /// 사용자에게 보여 줄 한 줄(지운 것이 없으면 nil)
        public var summary: String? {
            var parts: [String] = []
            if launchpadItems > 0 { parts.append("Launchpad 아이콘") }
            if dockTiles > 0 { parts.append("Dock 칸") }
            guard !parts.isEmpty else { return nil }
            return "\(parts.joined(separator: " · "))도 지웠어요" + (restartedDock ? "(Dock을 한 번 다시 띄웠어요)" : "")
        }
    }

    /// 앱 번들을 휴지통으로 옮긴 뒤 부른다.
    public func cleanUp(bundleID: String, removedAppPath: String) -> Result {
        var result = Result()
        guard RelatedFilesFinder.isValidBundleID(bundleID) else {
            result.skipped = "번들 ID 없음"
            return result
        }
        if hasLiveCopy(bundleID, removedAppPath) {
            result.skipped = "다른 곳에 같은 앱이 있음"
            return result
        }
        if let db = launchpadDatabase {
            let launchpad = LaunchpadDatabase(url: db)
            // Dock이 스스로 지우는 것을 먼저 기다린다(대부분 여기서 끝난다)
            let deadline = Date().addingTimeInterval(settleTime)
            while (launchpad.itemCount(bundleID: bundleID) ?? 0) > 0, Date() < deadline {
                Thread.sleep(forTimeInterval: 0.5)
            }
            result.launchpadItems = launchpad.removeItems(bundleID: bundleID) ?? 0
        }
        if let dock {
            result.dockTiles = dock.removeTiles(bundleID: bundleID, appPath: removedAppPath)
        }
        if result.launchpadItems > 0 || result.dockTiles > 0 {
            result.restartedDock = restartDock()
        }
        return result
    }

    // MARK: 이 맥

    /// `$(getconf DARWIN_USER_DIR)com.apple.dock.launchpad/db/db`
    public static func liveLaunchpadDatabase() -> URL? {
        let length = confstr(_CS_DARWIN_USER_DIR, nil, 0)
        guard length > 0 else { return nil }
        var buffer = [CChar](repeating: 0, count: length)
        guard confstr(_CS_DARWIN_USER_DIR, &buffer, length) > 0 else { return nil }
        let url = URL(fileURLWithPath: String(cString: buffer)).appendingPathComponent("com.apple.dock.launchpad/db/db")
        return FileManager.default.fileExists(atPath: url.path) ? url : nil
    }

    /// LaunchServices가 아는 그 번들 ID의 앱 중 실제로 있고 휴지통 밖인 것이 있는지
    @Sendable public static func liveCopyExists(bundleID: String, removedAppPath: String) -> Bool {
        guard let urls = LSCopyApplicationURLsForBundleIdentifier(bundleID as CFString, nil)?.takeRetainedValue() as? [URL] else {
            return false
        }
        return urls.contains { isLiveCopy($0.path, removedAppPath: removedAppPath) }
    }

    /// 휴지통 밖에 실제로 있는 다른 사본인지
    static func isLiveCopy(_ path: String, removedAppPath: String) -> Bool {
        let standardized = URL(fileURLWithPath: path).standardizedFileURL.path
        if standardized == URL(fileURLWithPath: removedAppPath).standardizedFileURL.path { return false }
        if standardized.contains("/.Trash/") || standardized.contains("/.Trashes/") { return false }
        return FileManager.default.fileExists(atPath: standardized)
    }

    /// launchd에 Dock을 다시 띄워 달라고 한다(이름으로 프로세스를 찾아 죽이지 않는다)
    @Sendable public static func restartLiveDock() -> Bool {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/bin/launchctl")
        process.arguments = ["kickstart", "-k", "gui/\(getuid())/com.apple.Dock.agent"]
        process.standardOutput = FileHandle.nullDevice
        process.standardError = FileHandle.nullDevice
        do { try process.run() } catch { return false }
        process.waitUntilExit()
        return process.terminationStatus == 0
    }
}

// MARK: - Launchpad 데이터베이스

/// Launchpad 데이터베이스에서 번들 ID가 같은 앱 항목만 읽고 지운다.
///
/// `items`에서 지우면 데이터베이스의 트리거가 `apps` · `image_cache` 행과 같은 쪽의 순서를 함께 정리한다
/// (Dock이 항목을 지울 때와 같은 길). 모양이 예상과 다르면 아무것도 하지 않는다.
struct LaunchpadDatabase {
    let url: URL

    /// 번들 ID가 같은 앱 항목 수(읽을 수 없으면 nil)
    func itemCount(bundleID: String) -> Int? {
        withDatabase(readOnly: true) { db in
            Self.count(db, "SELECT count(*) FROM apps a JOIN items i ON i.rowid = a.item_id WHERE a.bundleid = ?", bundleID)
        }
    }

    /// 번들 ID가 같은 앱 항목을 지운다. 지운 수(못 하면 nil).
    func removeItems(bundleID: String) -> Int? {
        withDatabase(readOnly: false) { db in
            guard Self.exec(db, "BEGIN IMMEDIATE") else { return nil }
            var ok = false
            defer { _ = Self.exec(db, ok ? "COMMIT" : "ROLLBACK") }
            // 앱 항목(type 4: 앱, 5: 내려받는 앱)만. 그룹 · 페이지는 건드리지 않는다.
            let sql = "DELETE FROM items WHERE type IN (4, 5) AND rowid IN (SELECT item_id FROM apps WHERE bundleid = ?)"
            guard Self.run(db, sql, bundleID) else { return nil }
            let removed = Int(sqlite3_changes(db))
            // 트리거가 없는 데이터베이스면 apps 행이 남는다. 남은 것이 있으면 되돌린다.
            guard Self.count(db, "SELECT count(*) FROM apps WHERE bundleid = ? AND item_id NOT IN (SELECT rowid FROM items)", bundleID) == 0 else {
                return nil
            }
            ok = true
            return removed
        }
    }

    private func withDatabase<T>(readOnly: Bool, _ body: (OpaquePointer) -> T?) -> T? {
        guard FileManager.default.fileExists(atPath: url.path) else { return nil }
        var db: OpaquePointer?
        let flags = (readOnly ? SQLITE_OPEN_READONLY : SQLITE_OPEN_READWRITE) | SQLITE_OPEN_NOMUTEX
        guard sqlite3_open_v2(url.path, &db, flags, nil) == SQLITE_OK, let db else {
            sqlite3_close(db)
            return nil
        }
        defer { sqlite3_close(db) }
        sqlite3_busy_timeout(db, 3000)
        guard Self.hasExpectedShape(db) else { return nil }
        return body(db)
    }

    /// apps(item_id, bundleid) · items(rowid, type)이 있고 items를 지울 때 apps를 정리하는 트리거가 있는지
    static func hasExpectedShape(_ db: OpaquePointer) -> Bool {
        let apps = columns(db, "apps"), items = columns(db, "items")
        guard apps.isSuperset(of: ["item_id", "bundleid"]), items.isSuperset(of: ["rowid", "type", "parent_id", "ordering"]) else {
            return false
        }
        return count(db, "SELECT count(*) FROM sqlite_master WHERE type = 'trigger' AND tbl_name = 'items' AND sql LIKE '%DELETE FROM apps%'") ?? 0 > 0
    }

    static func columns(_ db: OpaquePointer, _ table: String) -> Set<String> {
        var statement: OpaquePointer?
        guard sqlite3_prepare_v2(db, "PRAGMA table_info(\(table))", -1, &statement, nil) == SQLITE_OK else { return [] }
        defer { sqlite3_finalize(statement) }
        var names: Set<String> = []
        while sqlite3_step(statement) == SQLITE_ROW {
            if let name = sqlite3_column_text(statement, 1) { names.insert(String(cString: name)) }
        }
        return names
    }

    static func count(_ db: OpaquePointer, _ sql: String, _ value: String? = nil) -> Int? {
        var statement: OpaquePointer?
        guard sqlite3_prepare_v2(db, sql, -1, &statement, nil) == SQLITE_OK else { return nil }
        defer { sqlite3_finalize(statement) }
        if let value { sqlite3_bind_text(statement, 1, value, -1, sqliteTransient) }
        guard sqlite3_step(statement) == SQLITE_ROW else { return nil }
        return Int(sqlite3_column_int64(statement, 0))
    }

    static func run(_ db: OpaquePointer, _ sql: String, _ value: String) -> Bool {
        var statement: OpaquePointer?
        guard sqlite3_prepare_v2(db, sql, -1, &statement, nil) == SQLITE_OK else { return false }
        defer { sqlite3_finalize(statement) }
        sqlite3_bind_text(statement, 1, value, -1, sqliteTransient)
        return sqlite3_step(statement) == SQLITE_DONE
    }

    static func exec(_ db: OpaquePointer, _ sql: String) -> Bool {
        sqlite3_exec(db, sql, nil, nil, nil) == SQLITE_OK
    }

    static let sqliteTransient = unsafeBitCast(-1, to: sqlite3_destructor_type.self)
}

// MARK: - Dock 칸

/// Dock 설정(`com.apple.dock`의 `persistent-apps` · `recent-apps`)에서 그 앱의 칸을 뺀다.
public protocol DockTileStore: Sendable {
    func tiles(_ key: String) -> [Any]?
    func setTiles(_ key: String, _ tiles: [Any]) -> Bool
}

extension DockTileStore {
    /// 번들 ID나 앱 경로가 같은 칸을 뺀다. 뺀 수.
    public func removeTiles(bundleID: String, appPath: String) -> Int {
        var removed = 0
        for key in ["persistent-apps", "recent-apps"] {
            guard let tiles = tiles(key) else { continue }
            let kept = tiles.filter { !DockTiles.matches($0, bundleID: bundleID, appPath: appPath) }
            guard kept.count < tiles.count, setTiles(key, kept) else { continue }
            removed += tiles.count - kept.count
        }
        return removed
    }
}

enum DockTiles {
    static func matches(_ tile: Any, bundleID: String, appPath: String) -> Bool {
        guard let data = (tile as? [String: Any])?["tile-data"] as? [String: Any] else { return false }
        if let id = data["bundle-identifier"] as? String, id.caseInsensitiveCompare(bundleID) == .orderedSame { return true }
        if let file = data["file-data"] as? [String: Any], let string = file["_CFURLString"] as? String {
            let path = URL(string: string).map(\.path) ?? string
            return URL(fileURLWithPath: path).standardizedFileURL.path == URL(fileURLWithPath: appPath).standardizedFileURL.path
        }
        return false
    }
}

/// 이 맥의 Dock 설정
public struct SystemDockTiles: DockTileStore {
    static let domain = "com.apple.dock" as CFString

    public init() {}

    public func tiles(_ key: String) -> [Any]? {
        CFPreferencesAppSynchronize(SystemDockTiles.domain)
        return CFPreferencesCopyAppValue(key as CFString, SystemDockTiles.domain) as? [Any]
    }

    public func setTiles(_ key: String, _ tiles: [Any]) -> Bool {
        CFPreferencesSetAppValue(key as CFString, tiles as CFArray, SystemDockTiles.domain)
        return CFPreferencesAppSynchronize(SystemDockTiles.domain)
    }
}
