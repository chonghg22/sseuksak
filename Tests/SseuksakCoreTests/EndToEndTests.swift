import Foundation
import Testing
@testable import SseuksakCore

/// 가짜 홈 끝-끝 시험: 실제와 비슷한 홈을 만들고 스캔 → 전부 선택 → 정리 · 휴지통 이동 · 앱 제거를 모두 돌린다.
/// 지우거나 옮긴 것이 모두 가짜 홈과 가짜 앱 폴더 안이고, 바깥에 둔 표식 파일이 그대로인지 본다.
@Suite("가짜 홈 끝-끝")
struct EndToEndTests {
    @Test func 기본_볼륨() throws {
        let t = try TempDir()
        try runEndToEnd(base: t.url, homeName: "home")
    }

    @Test func 홈_이름에_공백과_조합형_한글() throws {
        let t = try TempDir()
        // 디스크에는 조합형(NFD)으로 만들고, 코드에는 완성형(NFC)으로 넘긴다
        let nfd = "내 홈 폴더".decomposedStringWithCanonicalMapping
        try FileManager.default.createDirectory(at: t.url.appendingPathComponent(nfd), withIntermediateDirectories: true)
        try runEndToEnd(base: t.url, homeName: "내 홈 폴더".precomposedStringWithCanonicalMapping)
    }

    @Test func 홈이_심볼릭_링크() throws {
        let t = try TempDir()
        try runEndToEnd(base: t.url, homeName: "real-home", homeLinkName: "linked-home")
    }

    @Test func 외장_볼륨의_대소문자_구분_홈() throws {
        let t = try TempDir()
        let image = try DiskImage(in: t, name: "ext", fileSystem: "Case-sensitive APFS", mountAt: "Volumes-ext")
        defer { image.detach() }
        try runEndToEnd(base: image.mountPoint, homeName: "home")
    }
}

/// `base` 아래에 홈 · 앱 폴더 · 바깥 표식을 만들고 끝-끝으로 정리한다.
func runEndToEnd(base: URL, homeName: String, homeLinkName: String? = nil,
                 sourceLocation: SourceLocation = #_sourceLocation) throws {
    let fm = FileManager.default
    @discardableResult
    func file(_ rel: String, _ bytes: Int = 1_000, text: String? = nil) throws -> URL {
        let url = base.appendingPathComponent(rel)
        try fm.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        if let text { try Data(text.utf8).write(to: url) } else { try Data(repeating: 0x62, count: bytes).write(to: url) }
        return url
    }
    func link(_ rel: String, to destination: String) throws {
        let url = base.appendingPathComponent(rel)
        try fm.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try fm.createSymbolicLink(at: url, withDestinationURL: base.appendingPathComponent(destination))
    }
    func app(_ rel: String, name: String, bundleID: String) throws {
        try file("\(rel)/\(name).app/Contents/MacOS/\(name)", 50_000)
        let plist: [String: Any] = ["CFBundleIdentifier": bundleID, "CFBundleShortVersionString": "1.0"]
        let data = try PropertyListSerialization.data(fromPropertyList: plist, format: .xml, options: 0)
        try data.write(to: base.appendingPathComponent("\(rel)/\(name).app/Contents/Info.plist"))
    }

    let h = homeName
    let nfdName = "캐시 폴더".decomposedStringWithCanonicalMapping
    // --- 홈 안: 정크
    try file("\(h)/Library/Caches/com.example.app/data.bin", 20_000)
    try file("\(h)/Library/Caches/com.example.app/sub/more.bin", 10_000)
    try file("\(h)/Library/Caches/com.한글 앱.cache/파일 이름.bin", 5_000)
    try file("\(h)/Library/Caches/\(nfdName)/조합형 파일.bin".decomposedStringWithCanonicalMapping, 5_000)
    try file("\(h)/Library/Caches/Google/Chrome/Default/Cache/blob", 30_000)
    try file("\(h)/Library/Caches/Google/Chrome-headless/tmp", 5_000)
    try file("\(h)/Library/Caches/Homebrew/downloads/pkg.tar.gz", 30_000)
    try file("\(h)/Library/Caches/foo-updater/installer.zip", 15_000)
    try file("\(h)/Library/Caches/CloudKit/db", 1_000) // 빼는 목록
    try file("\(h)/Library/Caches/com.apple.Safari/Cache.db", 4_000)
    try file("\(h)/Library/Logs/App Logs/today.log", 3_000)
    try file("\(h)/Library/Logs/loose.log", 2_000)
    try file("\(h)/.Trash/old photo.jpg", 8_000)
    try file("\(h)/.npm/_cacache/index-v5/aa", 4_000)
    try file("\(h)/.gradle/caches/modules-2/x.jar", 4_000)
    try file("\(h)/.cache/sometool/blob", 4_000)
    try file("\(h)/Library/Developer/Xcode/DerivedData/App-abc/Build/x.o", 4_000)
    try file("\(h)/Library/Containers/com.docker.docker/Data/vms/disk.raw", 60_000)
    // --- 홈 안: 사용자 파일
    try file("\(h)/Documents/important.txt", text: "중요")
    try file("\(h)/Documents/큰 문서.mov", 1_500_000)
    try file("\(h)/Downloads/영화 파일.mov", 2_000_000)
    try file("\(h)/Desktop/notes.txt", text: "메모")
    try file("\(h)/Library/Application Support/com.example.app/db.sqlite", 3_000)
    try file("\(h)/Library/Preferences/com.example.app.plist", 500)
    try file("\(h)/Library/Containers/com.example.app/Data/x", 500)
    try file("\(h)/Library/Application Support/com.example.app.helper/keep", 500) // 다른 앱
    try file("\(h)/Library/Application Support/com.other.app/keep", 500) // 다른 앱
    try app("\(h)/Applications", name: "Personal", bundleID: "com.personal.app")
    try file("\(h)/Library/Caches/com.personal.app/c.bin", 500)
    // --- 홈 밖: 앱 폴더(/Applications 대신)
    try app("Apps", name: "Example", bundleID: "com.example.app")
    // --- 홈 밖: 표식(그대로 남아야 한다)
    try file("outside/marker.txt", text: "바깥 표식")
    try file("outside/dir/nested.txt", text: "바깥 폴더 안")
    try file("outside/big.bin", 2_000_000)
    try file("outside/hard.txt", text: "하드 링크 원본")
    try file("\(h)2/Library/Caches/com.example.app/data.bin", 20_000) // 이름 앞부분이 같은 이웃 홈
    try file("\(h)2/Documents/important.txt", text: "이웃의 문서")
    // --- 홈 안에서 바깥을 가리키는 링크들
    try link("\(h)/Library/Caches/com.linky.app/to-outside", to: "outside")
    try link("\(h)/Library/Caches/com.linky.app/to-marker", to: "outside/marker.txt")
    try link("\(h)/Library/Caches/com.example.app/sub/deep-link", to: "outside/dir")
    try link("\(h)/Library/Logs/to-neighbor", to: "\(h)2")
    try link("\(h)/.Trash/link-to-outside", to: "outside")
    try link("\(h)/Downloads/link-to-big.bin", to: "outside/big.bin")
    try link("\(h)/Library/Application Support/com.example.app/escape", to: "outside")
    try fm.linkItem(at: base.appendingPathComponent("outside/hard.txt"),
                    to: base.appendingPathComponent("\(h)/Library/Caches/com.example.app/hard.txt"))
    if let homeLinkName { try link(homeLinkName, to: h) }

    let outside = base.appendingPathComponent("outside")
    let neighbor = base.appendingPathComponent("\(h)2")
    let outsideBefore = snapshot(outside)
    let neighborBefore = snapshot(neighbor)
    let home = base.appendingPathComponent(homeLinkName ?? h, isDirectory: true)
    let realHome = URL(fileURLWithPath: PathGuard.realPath(base.appendingPathComponent(h).path)!, isDirectory: true)
    let apps = URL(fileURLWithPath: PathGuard.realPath(base.appendingPathComponent("Apps").path)!, isDirectory: true)

    let loc = UserLocations(home: home, applicationFolders: [base.appendingPathComponent("Apps"),
                                                             home.appendingPathComponent("Applications")])
    let trasher = FakeTrasher(trashDir: base.appendingPathComponent("FakeTrash"))
    let cleaner = Cleaner(locations: loc, trasher: trasher)

    // 1. 스마트 스캔: 지울 수 있는 것을 모두 골라 정리
    let junk = try JunkScanner(locations: loc).scan()
    let ids = Set(junk.items.filter(\.isRemovable).map(\.id))
    for expected in ["userCaches:~/Library/Caches/com.example.app", "userCaches:~/Library/Caches/com.한글 앱.cache",
                     "browserCaches:chrome", "browserCaches:safari", "developerCaches:npm", "developerCaches:homebrew",
                     "developerCaches:~/.cache/sometool", "appUpdates:~/Library/Caches/foo-updater",
                     "logs:~/Library/Logs/App Logs", "trash:~/.Trash"] {
        #expect(ids.contains(expected), "\(expected) 없음: \(ids.sorted())", sourceLocation: sourceLocation)
    }
    #expect(ids.contains { $0.hasSuffix(nfdName) || $0.hasSuffix("캐시 폴더") }, "\(ids.sorted())", sourceLocation: sourceLocation)
    let junkReport = cleaner.clean(itemIDs: ids, in: junk)
    #expect(junkReport.skipped.isEmpty, "\(junkReport.skipped)", sourceLocation: sourceLocation)
    #expect(junkReport.processedCount > 10, sourceLocation: sourceLocation)
    #expect(trasher.moved.isEmpty, sourceLocation: sourceLocation) // 정크는 바로 삭제, 휴지통을 쓰지 않는다
    // 다시 스캔하면 지울 것이 없다(빼는 목록 · Docker는 남는다)
    let again = try JunkScanner(locations: loc).scan()
    #expect(again.items.filter(\.isRemovable).isEmpty, "\(again.items.map(\.id))", sourceLocation: sourceLocation)

    // 2. 큰 파일: 찾은 것을 모두 휴지통으로
    let large = try LargeFileScanner(home: loc.home, minimumSize: 1_000_000).scan()
    #expect(Set(large.files.map(\.id)) == ["~/Documents/큰 문서.mov", "~/Downloads/영화 파일.mov"],
            "\(large.files.map(\.id))", sourceLocation: sourceLocation)
    let largeReport = cleaner.moveToTrash(fileIDs: Set(large.files.map(\.id)), in: large)
    #expect(largeReport.processedCount == 2 && largeReport.skipped.isEmpty, "\(largeReport.skipped)", sourceLocation: sourceLocation)

    // 3. 앱 제거: 모든 앱의 모든 항목(이름 일치 포함)을 휴지통으로
    let appList = AppCatalog(locations: loc).listApps()
    #expect(appList.map(\.name).sorted() == ["Example", "Personal"], sourceLocation: sourceLocation)
    for app in appList {
        let plan = RelatedFilesFinder(locations: loc).plan(for: app)
        let report = cleaner.moveToTrash(itemIDs: Set(plan.items.map(\.id)), in: plan)
        #expect(report.skipped.isEmpty, "\(app.name): \(report.skipped)", sourceLocation: sourceLocation)
    }

    // --- 확인: 옮긴 것은 모두 홈이나 앱 폴더 안
    for url in trasher.moved {
        let p = url.path
        #expect(p.hasPrefix(realHome.path + "/") || p.hasPrefix(apps.path + "/"), "밖을 옮김: \(p)", sourceLocation: sourceLocation)
    }
    // --- 확인: 바깥 표식 · 이웃 홈은 그대로
    #expect(snapshot(outside) == outsideBefore, sourceLocation: sourceLocation)
    #expect(snapshot(neighbor) == neighborBefore, sourceLocation: sourceLocation)
    // --- 확인: 보호 폴더 · 정크 루트 · 다른 앱 파일은 남는다
    for rel in ["", "Library", "Library/Caches", "Library/Logs", ".Trash", "Documents", "Downloads", "Desktop",
                "Library/Caches/Google/Chrome", ".npm/_cacache", ".cache",
                "Documents/important.txt", "Desktop/notes.txt", "Library/Caches/CloudKit/db",
                "Library/Containers/com.docker.docker/Data/vms/disk.raw",
                "Library/Application Support/com.example.app.helper/keep", "Library/Application Support/com.other.app/keep"] {
        #expect(fm.fileExists(atPath: realHome.appendingPathComponent(rel).path), "사라짐: ~/\(rel)", sourceLocation: sourceLocation)
    }
    #expect(fm.fileExists(atPath: apps.path), sourceLocation: sourceLocation)
    #expect(!fm.fileExists(atPath: apps.appendingPathComponent("Example.app").path), sourceLocation: sourceLocation)
    #expect(!fm.fileExists(atPath: realHome.appendingPathComponent("Library/Application Support/com.example.app").path),
            sourceLocation: sourceLocation)
}
