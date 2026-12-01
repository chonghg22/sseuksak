import Foundation
import Testing
@testable import SseuksakCore

/// 화면이 찾는 대로 보여 주려고 추가한 스캔 콜백(`onEvent`) 시험.
/// 모두 임시 폴더의 가짜 홈에서만 돈다.
final class EventLog<T: Sendable>: @unchecked Sendable {
    private let lock = NSLock()
    private var _events: [T] = []
    func add(_ event: T) { lock.lock(); _events.append(event); lock.unlock() }
    var events: [T] { lock.lock(); defer { lock.unlock() }; return _events }
}

@Suite("스캔 진행 콜백")
struct ScanEventTests {
    @Test func 정크_스캔은_찾은_항목을_모두_넘기고_결과는_같다() throws {
        let t = try TempDir()
        let loc = try makeFakeHome(t)
        let log = EventLog<JunkScanEvent>()
        let withEvents = try JunkScanner(locations: loc).scan(onEvent: { log.add($0) })
        let plain = try JunkScanner(locations: loc).scan()

        let found = log.events.compactMap { if case .found(let item) = $0 { return item } else { return nil } }
        #expect(Set(found.map(\.id)) == Set(withEvents.items.map(\.id)))
        #expect(found.count == withEvents.items.count)
        #expect(Set(plain.items.map(\.id)) == Set(withEvents.items.map(\.id)))
        #expect(plain.items.map(\.size).reduce(0, +) == withEvents.items.map(\.size).reduce(0, +))
    }

    @Test func 정크_스캔은_재기_전에_분류와_진행률을_알린다() throws {
        let t = try TempDir()
        let loc = try makeFakeHome(t)
        let log = EventLog<JunkScanEvent>()
        _ = try JunkScanner(locations: loc).scan(onEvent: { log.add($0) })

        var measured: [(JunkCategory, Double)] = []
        for event in log.events {
            if case .measuring(let category, _, let fraction) = event { measured.append((category, fraction)) }
        }
        #expect(!measured.isEmpty)
        #expect(measured.allSatisfy { $0.1 >= 0 && $0.1 < 1 })
        // 진행률은 줄지 않는다
        #expect(zip(measured, measured.dropFirst()).allSatisfy { $0.1 <= $1.1 })
        #expect(measured.contains { $0.0 == .browserCaches })
        #expect(measured.contains { $0.0 == .docker })

        // 항목마다 '재기 시작'이 '찾음'보다 먼저 온다
        for (index, event) in log.events.enumerated() {
            guard case .found(let item) = event else { continue }
            let before = log.events[..<index]
            #expect(before.contains {
                if case .measuring(let c, let name, _) = $0 { return c == item.category && name == item.name }
                return false
            })
        }
    }

    @Test func 큰_파일_스캔은_찾는_대로_넘기고_결과는_같다() throws {
        let t = try TempDir()
        try t.file("home/Movies/clip.mov", bytes: 3_000_000)
        try t.file("home/Projects/a/disk.img", bytes: 2_000_000)
        try t.file("home/Projects/small.txt", bytes: 10_000)
        try t.file("home/Library/big-in-library.bin", bytes: 4_000_000) // 빼는 폴더
        let home = t.url.appendingPathComponent("home")
        let log = EventLog<LargeFileScanEvent>()
        let result = try LargeFileScanner(home: home, minimumSize: 1_000_000).scan(onEvent: { log.add($0) })
        let plain = try LargeFileScanner(home: home, minimumSize: 1_000_000).scan()

        let found = log.events.compactMap { if case .found(let f) = $0 { return f } else { return nil } }
        #expect(Set(found.map(\.id)) == ["~/Movies/clip.mov", "~/Projects/a/disk.img"])
        #expect(Set(found.map(\.id)) == Set(result.files.map(\.id)))
        #expect(Set(plain.files.map(\.id)) == Set(result.files.map(\.id)))
    }

    @Test func 큰_파일_스캔은_바로_아래_폴더에_들어갈_때_알리고_빼는_폴더는_알리지_않는다() throws {
        let t = try TempDir()
        try t.file("home/Documents/x.bin", bytes: 1_000)
        try t.file("home/Movies/deep/y.bin", bytes: 1_000)
        try t.file("home/Library/z.bin", bytes: 1_000)
        let home = t.url.appendingPathComponent("home")
        let log = EventLog<LargeFileScanEvent>()
        _ = try LargeFileScanner(home: home, minimumSize: 1_000_000).scan(onEvent: { log.add($0) })

        let entered = log.events.compactMap { if case .enteringFolder(let u) = $0 { return u.lastPathComponent } else { return nil } }
        #expect(Set(entered) == ["Documents", "Movies"])
    }

    @Test func 큰_파일_스캔은_확인한_수를_늘려_가며_알린다() throws {
        let t = try TempDir()
        for i in 0..<600 { try t.file("home/Projects/many/f\(i).txt", bytes: 10) }
        let home = t.url.appendingPathComponent("home")
        let log = EventLog<LargeFileScanEvent>()
        _ = try LargeFileScanner(home: home, minimumSize: 1_000_000).scan(onEvent: { log.add($0) })

        let checked = log.events.compactMap { if case .checked(let n) = $0 { return n } else { return nil } }
        #expect(checked == [250, 500])
    }

    @Test func 접근을_묻는_폴더는_데스크탑_문서_다운로드() throws {
        let t = try TempDir()
        let home = t.url.appendingPathComponent("home")
        let folders = LargeFileScanner.permissionPromptFolders(home: home)
        #expect(folders.map(\.lastPathComponent) == ["Desktop", "Documents", "Downloads"])
        #expect(folders.allSatisfy { $0.path.hasPrefix(home.standardizedFileURL.path + "/") })
    }
}
