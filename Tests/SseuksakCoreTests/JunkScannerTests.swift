import Foundation
import Testing
@testable import SseuksakCore

/// 임시 폴더에 가짜 홈을 만든다.
func makeFakeHome(_ t: TempDir) throws -> UserLocations {
    try t.file("home/Library/Caches/com.example.app/data.bin", bytes: 20_000)
    try t.file("home/Library/Caches/com.example.app/sub/more.bin", bytes: 10_000)
    try t.file("home/Library/Caches/Google/Chrome/Default/Cache/blob", bytes: 50_000)
    try t.file("home/Library/Caches/Google/Chrome-headless/tmp", bytes: 5_000)
    try t.file("home/Library/Caches/Homebrew/downloads/pkg.tar.gz", bytes: 30_000)
    try t.file("home/Library/Caches/ms-playwright/chromium-1/chrome", bytes: 40_000)
    try t.file("home/Library/Caches/foo-updater/installer.zip", bytes: 15_000)
    try t.file("home/Library/Caches/com.example.ShipIt/update.zip", bytes: 15_000)
    try t.file("home/Library/Caches/CloudKit/db", bytes: 1_000) // 빼는 목록
    try t.dir("home/Library/Caches/com.empty.app")
    try t.file("home/Library/Logs/ExampleApp/today.log", bytes: 3_000)
    try t.file("home/Library/Logs/loose.log", bytes: 2_000)
    try t.file("home/.Trash/old-photo.jpg", bytes: 8_000)
    try t.file("home/.npm/_cacache/index-v5/aa", bytes: 4_000)
    try t.file("home/.gradle/caches/modules-2/x.jar", bytes: 4_000)
    try t.file("home/.cache/sometool/blob", bytes: 4_000)
    try t.file("home/Library/Developer/Xcode/DerivedData/App-abc/Build/x.o", bytes: 4_000)
    try t.file("home/Library/Containers/com.docker.docker/Data/vms/disk.raw", bytes: 60_000)
    try t.file("home/Documents/important.txt", bytes: 1_000)
    return UserLocations(home: t.url.appendingPathComponent("home"), applicationFolders: [t.url.appendingPathComponent("Applications")])
}

@Suite("정크 스캔")
struct JunkScannerTests {
    @Test func 분류와_ID와_기본_선택() throws {
        let t = try TempDir()
        let loc = try makeFakeHome(t)
        let result = try JunkScanner(locations: loc).scan()
        let ids = Set(result.items.map(\.id))

        #expect(ids.contains("userCaches:~/Library/Caches/com.example.app"))
        #expect(ids.contains("browserCaches:chrome"))
        #expect(ids.contains("developerCaches:homebrew"))
        #expect(ids.contains("developerCaches:playwright"))
        #expect(ids.contains("developerCaches:npm"))
        #expect(ids.contains("developerCaches:gradle"))
        #expect(ids.contains("developerCaches:xcode-deriveddata"))
        #expect(ids.contains("developerCaches:~/.cache/sometool"))
        #expect(ids.contains("appUpdates:~/Library/Caches/foo-updater"))
        #expect(ids.contains("appUpdates:~/Library/Caches/com.example.ShipIt"))
        #expect(ids.contains("logs:~/Library/Logs/ExampleApp"))
        #expect(ids.contains("logs:~/Library/Logs/loose.log"))
        #expect(ids.contains("trash:~/.Trash"))
        #expect(ids.contains("docker:data"))
        // 다른 분류가 가져간 폴더는 사용자 캐시에 두 번 나오지 않는다
        #expect(!ids.contains("userCaches:~/Library/Caches/Homebrew"))
        #expect(!ids.contains("userCaches:~/Library/Caches/ms-playwright"))
        #expect(!ids.contains("userCaches:~/Library/Caches/foo-updater"))
        // 빼는 목록 · 빈 폴더는 없다
        #expect(!ids.contains("userCaches:~/Library/Caches/CloudKit"))
        #expect(!ids.contains("userCaches:~/Library/Caches/com.empty.app"))
        // ID는 유일하다
        #expect(ids.count == result.items.count)

        // Google 폴더: Chrome은 브라우저 캐시로, 나머지(Chrome-headless)만 사용자 캐시로
        let google = try #require(result.item(id: "userCaches:~/Library/Caches/Google"))
        #expect(google.targets.count == 1)
        #expect(google.targets[0].hasSuffix("/Google/Chrome-headless"))

        // 안전 등급과 기본 선택
        #expect(result.item(id: "userCaches:~/Library/Caches/com.example.app")?.safety == .safe)
        #expect(result.item(id: "developerCaches:playwright")?.safety == .caution)
        #expect(result.item(id: "developerCaches:homebrew")?.safety == .caution)
        #expect(result.item(id: "developerCaches:gradle")?.safety == .caution)
        #expect(result.item(id: "trash:~/.Trash")?.safety == .caution)
        #expect(result.item(id: "docker:data")?.safety == .infoOnly)
        #expect(result.item(id: "docker:data")?.isRemovable == false)
        let selected = result.defaultSelection
        #expect(selected.contains("userCaches:~/Library/Caches/com.example.app"))
        #expect(selected.contains("browserCaches:chrome"))
        #expect(!selected.contains("developerCaches:playwright"))
        #expect(!selected.contains("trash:~/.Trash"))
        #expect(!selected.contains("docker:data"))

        // 주의 항목은 무엇을 잃는지 설명이 있다
        for item in result.items where item.safety == .caution { #expect(item.note?.isEmpty == false) }
    }

    @Test func 용량_계산() throws {
        let t = try TempDir()
        let loc = try makeFakeHome(t)
        let result = try JunkScanner(locations: loc).scan()
        let app = try #require(result.item(id: "userCaches:~/Library/Caches/com.example.app"))
        #expect(app.fileCount == 2)
        // 할당 크기는 실제 바이트 이상이고, 각 파일 할당 크기의 합과 같다
        let files = ["home/Library/Caches/com.example.app/data.bin", "home/Library/Caches/com.example.app/sub/more.bin"]
        let expected = try files.reduce(Int64(0)) { sum, rel in
            let v = try t.url.appendingPathComponent(rel).resourceValues(forKeys: [.totalFileAllocatedSizeKey])
            return sum + Int64(v.totalFileAllocatedSize ?? 0)
        }
        #expect(app.size == expected)
        #expect(app.size >= 30_000)
        #expect(result.totalSize(of: .userCaches) == result.items(in: .userCaches).reduce(0) { $0 + $1.size })
        let docker = try #require(result.item(id: "docker:data"))
        #expect(docker.size >= 60_000)
    }

    @Test func 심볼릭_링크는_따라가지_않고_잰다() throws {
        let t = try TempDir()
        let big = try t.file("outside/huge.bin", bytes: 500_000)
        try t.file("dir/small.bin", bytes: 1_000)
        try t.symlink("dir/link-to-huge", to: big)
        let m = SizeCalculator.measure(t.url.appendingPathComponent("dir"))
        #expect(m.bytes < 100_000)
        #expect(m.fileCount == 2)
    }

    @Test func 결과는_Codable() throws {
        let t = try TempDir()
        let loc = try makeFakeHome(t)
        let result = try JunkScanner(locations: loc).scan()
        let data = try JSONEncoder().encode(result)
        let decoded = try JSONDecoder().decode(JunkScanResult.self, from: data)
        #expect(decoded.items == result.items)
        #expect(decoded.unreadable == result.unreadable)
    }

    @Test func 취소() throws {
        let t = try TempDir()
        let loc = try makeFakeHome(t)
        #expect(throws: CancellationError.self) {
            try JunkScanner(locations: loc).scan(isCancelled: { true })
        }
    }

    @Test func 진행_상황을_알린다() throws {
        let t = try TempDir()
        let loc = try makeFakeHome(t)
        let box = ProgressBox()
        _ = try JunkScanner(locations: loc).scan(progress: { box.add($0) })
        #expect(box.values.count > 3)
        #expect(box.values.last?.fraction == 1)
    }
}

final class ProgressBox: @unchecked Sendable {
    private let lock = NSLock()
    private var _values: [ScanProgress] = []
    func add(_ p: ScanProgress) { lock.lock(); _values.append(p); lock.unlock() }
    var values: [ScanProgress] { lock.lock(); defer { lock.unlock() }; return _values }
}
