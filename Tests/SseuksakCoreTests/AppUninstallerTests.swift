import Foundation
import Testing
@testable import SseuksakCore

@Suite("앱 제거")
struct AppUninstallerTests {
    let id = "com.example.app"

    func makeFakeApp(_ t: TempDir, folder: String = "Applications", name: String = "Example", bundleID: String) throws -> URL {
        let app = try t.dir("\(folder)/\(name).app/Contents/MacOS")
        try t.file("\(folder)/\(name).app/Contents/MacOS/\(name)", bytes: 50_000)
        let plist: [String: Any] = ["CFBundleIdentifier": bundleID, "CFBundleShortVersionString": "1.2.3", "CFBundleName": name]
        let data = try PropertyListSerialization.data(fromPropertyList: plist, format: .xml, options: 0)
        try data.write(to: app.deletingLastPathComponent().appendingPathComponent("Info.plist"))
        return app.deletingLastPathComponent().deletingLastPathComponent()
    }

    func makeFakeLibrary(_ t: TempDir) throws {
        let lib = "home/Library"
        // 잡아야 하는 것
        try t.file("\(lib)/Application Support/\(id)/db.sqlite")
        try t.file("\(lib)/Caches/\(id)/cache.bin")
        try t.file("\(lib)/Preferences/\(id).plist")
        try t.file("\(lib)/Preferences/ByHost/\(id).0A1B2C3D-4E5F-6789-ABCD-EF0123456789.plist")
        try t.file("\(lib)/Containers/\(id)/Data/x")
        try t.file("\(lib)/Group Containers/ABCDE12345.\(id)/x")
        try t.file("\(lib)/Group Containers/group.\(id)/x")
        try t.file("\(lib)/Saved Application State/\(id).savedState/window.data")
        try t.file("\(lib)/Logs/\(id)/a.log")
        try t.file("\(lib)/LaunchAgents/\(id).plist")
        try t.file("\(lib)/HTTPStorages/\(id)/x")
        try t.file("\(lib)/HTTPStorages/\(id).binarycookies")
        try t.file("\(lib)/WebKit/\(id)/x")
        // 앱 이름 일치(기본 해제)
        try t.file("\(lib)/Application Support/Example/settings.json")
        // 잡으면 안 되는 것: 이름 일부만 겹치는 다른 앱
        try t.file("\(lib)/Application Support/\(id).helper/x")
        try t.file("\(lib)/Application Support/\(id)lication/x")
        try t.file("\(lib)/Application Support/com.example/x")
        try t.file("\(lib)/Application Support/Example Pro/x")
        try t.file("\(lib)/Caches/\(id)2/x")
        try t.file("\(lib)/Preferences/\(id).helper.plist")
        try t.file("\(lib)/Preferences/ByHost/\(id).helper.0A1B2C3D-4E5F-6789-ABCD-EF0123456789.plist")
        try t.file("\(lib)/Containers/\(id).share-extension/x")
        try t.file("\(lib)/Group Containers/ABCDE12345.\(id).shared/x")
        try t.file("\(lib)/Group Containers/abcde12345.\(id)x/x")
        try t.file("\(lib)/LaunchAgents/\(id).updater.plist")
        try t.file("\(lib)/LaunchAgents/com.other.app.plist")
    }

    @Test func 번들_ID가_정확히_맞는_것만_찾는다() throws {
        let t = try TempDir()
        try makeFakeLibrary(t)
        let loc = UserLocations(home: t.url.appendingPathComponent("home"), applicationFolders: [])
        let found = RelatedFilesFinder(locations: loc).relatedFiles(bundleID: id, appName: "Example")
        let byID = Set(found.filter { $0.match == .bundleIdentifier }.map(\.id))
        let byName = Set(found.filter { $0.match == .appName }.map(\.id))

        #expect(byID == [
            "~/Library/Application Support/\(id)",
            "~/Library/Caches/\(id)",
            "~/Library/Preferences/\(id).plist",
            "~/Library/Preferences/ByHost/\(id).0A1B2C3D-4E5F-6789-ABCD-EF0123456789.plist",
            "~/Library/Containers/\(id)",
            "~/Library/Group Containers/ABCDE12345.\(id)",
            "~/Library/Group Containers/group.\(id)",
            "~/Library/Saved Application State/\(id).savedState",
            "~/Library/Logs/\(id)",
            "~/Library/LaunchAgents/\(id).plist",
            "~/Library/HTTPStorages/\(id)",
            "~/Library/HTTPStorages/\(id).binarycookies",
            "~/Library/WebKit/\(id)",
        ])
        #expect(byName == ["~/Library/Application Support/Example"])
        for item in found where item.match == .appName { #expect(!item.isSelectedByDefault) }
    }

    @Test func 잘못된_번들_ID는_아무것도_찾지_않는다() throws {
        let t = try TempDir()
        try makeFakeLibrary(t)
        let finder = RelatedFilesFinder(library: t.url.appendingPathComponent("home/Library"), home: t.url.appendingPathComponent("home"))
        #expect(finder.relatedFiles(bundleID: nil, appName: "Example").isEmpty)
        #expect(finder.relatedFiles(bundleID: "", appName: "Example").isEmpty)
        #expect(finder.relatedFiles(bundleID: "noDots", appName: "Example").isEmpty)
        #expect(finder.relatedFiles(bundleID: "../..", appName: "Example").isEmpty)
        #expect(finder.relatedFiles(bundleID: "com.example/../x", appName: "Example").isEmpty)
    }

    @Test func 앱_목록은_시스템_앱_링크를_뺀다() throws {
        let t = try TempDir()
        try makeFakeApp(t, bundleID: id)
        try makeFakeApp(t, folder: "Applications/Vendor", name: "Nested", bundleID: "com.vendor.nested")
        try t.symlink("Applications/Calculator.app", to: URL(fileURLWithPath: "/System/Applications/Calculator.app"))
        let catalog = AppCatalog(folders: [t.url.appendingPathComponent("Applications")], home: t.url.appendingPathComponent("home"))
        let apps = catalog.listApps()
        #expect(apps.map(\.name) == ["Example", "Nested"])
        #expect(apps[0].bundleIdentifier == id)
        #expect(apps[0].version == "1.2.3")
    }

    @Test func 제거_계획과_휴지통_이동() throws {
        let t = try TempDir()
        try makeFakeLibrary(t)
        let appURL = try makeFakeApp(t, folder: "home/Applications", bundleID: id)
        let loc = UserLocations(home: t.url.appendingPathComponent("home"), applicationFolders: [t.url.appendingPathComponent("home/Applications")])
        let app = try #require(AppCatalog(locations: loc).listApps().first)
        let plan = RelatedFilesFinder(locations: loc).plan(for: app)
        #expect(plan.items.first?.match == .appBundle)
        #expect(plan.items.first?.path == appURL.path)
        #expect(plan.items.first!.size >= 50_000)

        let data = try JSONEncoder().encode(plan)
        #expect(try JSONDecoder().decode(AppRemovalPlan.self, from: data).items == plan.items)

        let trasher = FakeTrasher(trashDir: t.url.appendingPathComponent("FakeTrash"))
        let report = Cleaner(locations: loc, trasher: trasher).moveToTrash(itemIDs: plan.defaultSelection, in: plan)
        #expect(report.skippedCount == 0)
        #expect(report.processedCount == plan.defaultSelection.count)
        #expect(!t.exists("home/Applications/Example.app"))
        #expect(!t.exists("home/Library/Preferences/\(id).plist"))
        #expect(!t.exists("home/Library/Containers/\(id)"))
        // 기본 해제(이름 일치)와 다른 앱의 파일은 그대로
        #expect(t.exists("home/Library/Application Support/Example/settings.json"))
        #expect(t.exists("home/Library/Application Support/\(id).helper/x"))
        #expect(t.exists("home/Library/Preferences/\(id).helper.plist"))
        #expect(t.exists("home/Library/LaunchAgents/\(id).updater.plist"))
        // 보호 폴더 자체는 남아 있다
        #expect(t.exists("home/Library/Preferences"))
    }
}
