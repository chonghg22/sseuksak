import Foundation
import SQLite3
import Testing
@testable import SseuksakCore

/// macOS 15의 Launchpad 데이터베이스와 같은 모양(앱 정리에 쓰는 표와 트리거)
private let launchpadSchema = """
CREATE TABLE dbinfo (key VARCHAR, value VARCHAR);
INSERT INTO dbinfo VALUES ('ignore_items_update_triggers', '0');
CREATE TABLE items (rowid INTEGER PRIMARY KEY ASC, uuid VARCHAR, flags INTEGER, type INTEGER, parent_id INTEGER NOT NULL, ordering INTEGER);
CREATE TABLE apps (item_id INTEGER PRIMARY KEY, title VARCHAR, bundleid VARCHAR, storeid VARCHAR,category_id INTEGER, moddate REAL, bookmark BLOB);
CREATE TABLE groups (item_id INTEGER PRIMARY KEY, category_id INTEGER, title VARCHAR);
CREATE TABLE image_cache (item_id INTEGER, size_big INTEGER, size_mini INTEGER, image_data BLOB, image_data_mini BLOB);
CREATE TABLE downloading_apps (item_id INTEGER PRIMARY KEY, title VARCHAR, bundleid VARCHAR, storeid VARCHAR, category_id INTEGER, install_path VARCHAR);
CREATE TRIGGER app_deleted AFTER DELETE ON items WHEN old.type = 4 OR old.type = 5
BEGIN
    DELETE FROM image_cache WHERE item_id=old.rowid;
END;
CREATE TRIGGER item_deleted AFTER DELETE ON items
BEGIN
    DELETE FROM apps WHERE rowid=old.rowid;
    DELETE FROM groups WHERE item_id=old.rowid;
    DELETE FROM downloading_apps WHERE item_id=old.rowid;
    UPDATE dbinfo SET value=1 WHERE key='ignore_items_update_triggers';
    UPDATE items SET ordering = ordering - 1 WHERE old.parent_id = parent_id AND ordering > old.ordering;
    UPDATE dbinfo SET value=0 WHERE key='ignore_items_update_triggers';
END;
-- 페이지 10 아래에 앱 셋, 폴더(그룹) 하나 안에 앱 하나
INSERT INTO items VALUES (10, 'page', 0, 3, 1, 1);
INSERT INTO items VALUES (11, 'a', 0, 4, 10, 1);
INSERT INTO items VALUES (12, 'b', 0, 4, 10, 2);
INSERT INTO items VALUES (13, 'c', 0, 4, 10, 3);
INSERT INTO items VALUES (14, 'g', 0, 2, 10, 4);
INSERT INTO items VALUES (15, 'd', 0, 4, 14, 1);
INSERT INTO apps VALUES (11, 'Alpha', 'com.example.alpha', NULL, 0, 0, NULL);
INSERT INTO apps VALUES (12, 'Gone', 'com.example.gone', NULL, 0, 0, NULL);
INSERT INTO apps VALUES (13, 'Gamma', 'com.example.gamma', NULL, 0, 0, NULL);
INSERT INTO apps VALUES (15, 'Delta', 'com.example.delta', NULL, 0, 0, NULL);
INSERT INTO groups VALUES (14, 0, 'Folder');
INSERT INTO image_cache VALUES (11, 0, 0, NULL, NULL);
INSERT INTO image_cache VALUES (12, 0, 0, NULL, NULL);
INSERT INTO image_cache VALUES (13, 0, 0, NULL, NULL);
INSERT INTO image_cache VALUES (15, 0, 0, NULL, NULL);
"""

private func makeDatabase(_ t: TempDir, schema: String = launchpadSchema) throws -> URL {
    let url = t.url.appendingPathComponent("launchpad/db")
    try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
    var db: OpaquePointer?
    #expect(sqlite3_open(url.path, &db) == SQLITE_OK)
    defer { sqlite3_close(db) }
    var error: UnsafeMutablePointer<CChar>?
    let rc = sqlite3_exec(db, schema, nil, nil, &error)
    if let error { Issue.record("schema: \(String(cString: error))"); sqlite3_free(error) }
    #expect(rc == SQLITE_OK)
    return url
}

private func query(_ url: URL, _ sql: String) -> [String] {
    var db: OpaquePointer?
    guard sqlite3_open_v2(url.path, &db, SQLITE_OPEN_READONLY, nil) == SQLITE_OK else { return [] }
    defer { sqlite3_close(db) }
    var statement: OpaquePointer?
    guard sqlite3_prepare_v2(db, sql, -1, &statement, nil) == SQLITE_OK else { return [] }
    defer { sqlite3_finalize(statement) }
    var rows: [String] = []
    while sqlite3_step(statement) == SQLITE_ROW {
        rows.append((0..<sqlite3_column_count(statement)).map { i in
            sqlite3_column_text(statement, i).map { String(cString: $0) } ?? "NULL"
        }.joined(separator: "|"))
    }
    return rows
}

final class FakeDock: DockTileStore, @unchecked Sendable {
    var store: [String: [Any]]
    init(_ store: [String: [Any]]) { self.store = store }
    func tiles(_ key: String) -> [Any]? { store[key] }
    func setTiles(_ key: String, _ tiles: [Any]) -> Bool { store[key] = tiles; return true }
}

final class Counter: @unchecked Sendable {
    var value = 0
}

private func tile(_ bundleID: String?, path: String) -> [String: Any] {
    var data: [String: Any] = ["file-data": ["_CFURLString": URL(fileURLWithPath: path).absoluteString, "_CFURLStringType": 15]]
    if let bundleID { data["bundle-identifier"] = bundleID }
    return ["tile-data": data, "tile-type": "file-tile"]
}

@Suite("앱 제거 뒤 Launchpad · Dock 정리")
struct AppLeftoversTests {
    private func cleaner(_ db: URL?, dock: DockTileStore? = nil, live: Bool = false, restarts: Counter) -> AppLeftoverCleaner {
        AppLeftoverCleaner(launchpadDatabase: db, dock: dock, hasLiveCopy: { _, _ in live },
                           restartDock: { restarts.value += 1; return true }, settleTime: 0)
    }

    @Test func 남은_항목_하나만_지우고_Dock을_한_번_다시_띄운다() throws {
        let t = try TempDir()
        let db = try makeDatabase(t)
        let restarts = Counter()
        let result = cleaner(db, restarts: restarts).cleanUp(bundleID: "com.example.gone", removedAppPath: "/Applications/Gone.app")
        #expect(result.launchpadItems == 1)
        #expect(result.restartedDock)
        #expect(restarts.value == 1)
        #expect(result.summary == "Launchpad 아이콘도 지웠어요(Dock을 한 번 다시 띄웠어요)")
        // 다른 앱 · 폴더는 그대로, 같은 페이지의 순서는 빈칸 없이 당겨진다
        #expect(query(db, "SELECT item_id, title FROM apps ORDER BY item_id") == ["11|Alpha", "13|Gamma", "15|Delta"])
        #expect(query(db, "SELECT rowid, parent_id, ordering FROM items ORDER BY rowid")
            == ["10|1|1", "11|10|1", "13|10|2", "14|10|3", "15|14|1"])
        #expect(query(db, "SELECT item_id FROM image_cache ORDER BY item_id") == ["11", "13", "15"])
        #expect(query(db, "SELECT title FROM groups") == ["Folder"])
    }

    @Test func 폴더_안의_항목도_지운다() throws {
        let t = try TempDir()
        let db = try makeDatabase(t)
        let restarts = Counter()
        let result = cleaner(db, restarts: restarts).cleanUp(bundleID: "COM.example.delta", removedAppPath: "/Applications/Delta.app")
        // 번들 ID는 데이터베이스에 적힌 그대로 비교한다(대소문자가 다르면 다른 앱)
        #expect(result.launchpadItems == 0)
        #expect(restarts.value == 0)
        let exact = cleaner(db, restarts: restarts).cleanUp(bundleID: "com.example.delta", removedAppPath: "/Applications/Delta.app")
        #expect(exact.launchpadItems == 1)
        #expect(query(db, "SELECT rowid FROM items ORDER BY rowid") == ["10", "11", "12", "13", "14"])
    }

    @Test func 다른_곳에_같은_앱이_있으면_아무것도_하지_않는다() throws {
        let t = try TempDir()
        let db = try makeDatabase(t)
        let before = query(db, "SELECT * FROM items ORDER BY rowid")
        let dock = FakeDock(["persistent-apps": [tile("com.example.gone", path: "/Applications/Gone.app")]])
        let restarts = Counter()
        let result = cleaner(db, dock: dock, live: true, restarts: restarts)
            .cleanUp(bundleID: "com.example.gone", removedAppPath: "/Applications/Gone.app")
        #expect(result.launchpadItems == 0 && result.dockTiles == 0 && result.summary == nil)
        #expect(restarts.value == 0)
        #expect(query(db, "SELECT * FROM items ORDER BY rowid") == before)
        #expect(dock.store["persistent-apps"]?.count == 1)
    }

    @Test func 남은_것이_없으면_Dock을_다시_띄우지_않는다() throws {
        let t = try TempDir()
        let db = try makeDatabase(t)
        let restarts = Counter()
        let dock = FakeDock(["persistent-apps": [tile("com.example.alpha", path: "/Applications/Alpha.app")]])
        let result = cleaner(db, dock: dock, restarts: restarts).cleanUp(bundleID: "com.example.never", removedAppPath: "/Applications/Never.app")
        #expect(result.summary == nil)
        #expect(restarts.value == 0)
        #expect(dock.store["persistent-apps"]?.count == 1)
    }

    @Test func Dock이_스스로_지우면_기다렸다가_아무것도_하지_않는다() throws {
        let t = try TempDir()
        let db = try makeDatabase(t)
        let restarts = Counter()
        var leftovers = cleaner(db, restarts: restarts)
        leftovers.settleTime = 5
        // Dock 대신 잠시 뒤 지운다
        DispatchQueue.global().asyncAfter(deadline: .now() + 0.3) {
            var handle: OpaquePointer?
            sqlite3_open(db.path, &handle)
            sqlite3_exec(handle, "DELETE FROM items WHERE rowid = 12", nil, nil, nil)
            sqlite3_close(handle)
        }
        let result = leftovers.cleanUp(bundleID: "com.example.gone", removedAppPath: "/Applications/Gone.app")
        #expect(result.launchpadItems == 0)
        #expect(restarts.value == 0)
    }

    @Test func Launchpad가_없으면_조용히_건너뛴다() throws {
        let t = try TempDir()
        let restarts = Counter()
        let missing = t.url.appendingPathComponent("nope/db")
        for db in [nil, missing] {
            let result = cleaner(db, restarts: restarts).cleanUp(bundleID: "com.example.gone", removedAppPath: "/Applications/Gone.app")
            #expect(result.summary == nil)
        }
        #expect(restarts.value == 0)
        #expect(!FileManager.default.fileExists(atPath: missing.path))
    }

    @Test func 모양이_다른_데이터베이스는_건드리지_않는다() throws {
        let t = try TempDir()
        // 트리거가 없는(다른 버전의) 데이터베이스: items만 지우면 apps가 남으므로 손대지 않는다
        let schema = launchpadSchema.components(separatedBy: "CREATE TRIGGER")[0]
            + launchpadSchema.components(separatedBy: "END;").last!
        let db = try makeDatabase(t, schema: schema)
        let before = query(db, "SELECT * FROM items ORDER BY rowid")
        let restarts = Counter()
        let result = cleaner(db, restarts: restarts).cleanUp(bundleID: "com.example.gone", removedAppPath: "/Applications/Gone.app")
        #expect(result.launchpadItems == 0)
        #expect(restarts.value == 0)
        #expect(query(db, "SELECT * FROM items ORDER BY rowid") == before)
    }

    @Test func Dock의_그_앱_칸만_뺀다() throws {
        let restarts = Counter()
        let dock = FakeDock([
            "persistent-apps": [tile("com.example.alpha", path: "/Applications/Alpha.app"),
                                tile("com.example.gone", path: "/Applications/Gone.app"),
                                ["tile-type": "spacer-tile", "tile-data": [String: Any]()]],
            // 번들 ID가 없는 칸은 경로로 찾는다
            "recent-apps": [tile(nil, path: "/Applications/Gone.app"), tile("com.example.gamma", path: "/Applications/Gamma.app")],
        ])
        let result = cleaner(nil, dock: dock, restarts: restarts).cleanUp(bundleID: "com.example.gone", removedAppPath: "/Applications/Gone.app")
        #expect(result.dockTiles == 2)
        #expect(restarts.value == 1)
        #expect(result.summary == "Dock 칸도 지웠어요(Dock을 한 번 다시 띄웠어요)")
        let ids = dock.store["persistent-apps"]!.map { (($0 as? [String: Any])?["tile-data"] as? [String: Any])?["bundle-identifier"] as? String ?? "-" }
        #expect(ids == ["com.example.alpha", "-"])
        #expect(dock.store["recent-apps"]!.count == 1)
    }

    @Test func 번들_ID가_없으면_건너뛴다() throws {
        let t = try TempDir()
        let db = try makeDatabase(t)
        let restarts = Counter()
        let result = cleaner(db, restarts: restarts).cleanUp(bundleID: "", removedAppPath: "/Applications/Gone.app")
        #expect(result.summary == nil && restarts.value == 0)
    }

    @Test func 휴지통_속_사본은_살아_있는_사본이_아니다() throws {
        let t = try TempDir()
        let other = try t.dir("Downloads/Gone.app")
        let trashed = try t.dir(".Trash/Gone.app")
        #expect(AppLeftoverCleaner.isLiveCopy(other.path, removedAppPath: "/Applications/Gone.app"))
        #expect(!AppLeftoverCleaner.isLiveCopy(trashed.path, removedAppPath: "/Applications/Gone.app"))
        #expect(!AppLeftoverCleaner.isLiveCopy("/Volumes/Gone 1.0/Gone.app", removedAppPath: "/Applications/Gone.app"))
        #expect(!AppLeftoverCleaner.isLiveCopy(other.path, removedAppPath: other.path))
    }

    @Test func 앱을_옮겼을_때만_정리를_부른다() throws {
        let t = try TempDir()
        let app = try t.dir("home/Applications/Gone.app/Contents/MacOS")
        try t.file("home/Applications/Gone.app/Contents/MacOS/Gone", bytes: 100)
        let plist: [String: Any] = ["CFBundleIdentifier": "com.example.gone", "CFBundleName": "Gone"]
        try PropertyListSerialization.data(fromPropertyList: plist, format: .xml, options: 0)
            .write(to: app.deletingLastPathComponent().appendingPathComponent("Info.plist"))
        let loc = UserLocations(home: t.url.appendingPathComponent("home"), applicationFolders: [t.url.appendingPathComponent("home/Applications")])
        let info = try #require(AppCatalog(locations: loc).listApps().first)
        let plan = RelatedFilesFinder(locations: loc).plan(for: info)
        let db = try makeDatabase(t)
        let restarts = Counter()

        // 앱 번들을 고르지 않으면 부르지 않는다
        let cleaner = Cleaner(locations: loc, trasher: FakeTrasher(trashDir: t.url.appendingPathComponent("FakeTrash")))
        cleaner.appLeftovers = self.cleaner(db, restarts: restarts)
        let none = cleaner.moveToTrash(itemIDs: [], in: plan)
        #expect(none.notes.isEmpty)
        #expect(query(db, "SELECT count(*) FROM apps WHERE bundleid = 'com.example.gone'") == ["1"])

        let report = cleaner.moveToTrash(itemIDs: [info.id], in: plan)
        #expect(report.processedCount == 1)
        #expect(report.notes == ["Launchpad 아이콘도 지웠어요(Dock을 한 번 다시 띄웠어요)"])
        #expect(query(db, "SELECT count(*) FROM apps WHERE bundleid = 'com.example.gone'") == ["0"])
        #expect(restarts.value == 1)
    }
}
