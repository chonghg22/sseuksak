import Foundation
import Testing
@testable import SweeplyCore
@testable import SweeplyMCP

/// 시험마다 임시 폴더 아래에 가짜 홈을 만든다. 실제 홈 · 실제 휴지통 · 실제 확인 창은 쓰지 않는다.
///
///     <임시>/sweeply-tests-…/
///       home/                     가짜 홈(정크 · 큰 파일 · 앱)
///       outside/marker.txt        바깥 표식(그대로 남아야 한다)
///       FakeTrash/                휴지통 대신
final class FakeHome {
    let base: URL
    let home: URL
    let outside: URL
    let trash: URL
    let clock = TestClock()
    let confirmer: RecordingConfirmer
    var running: Set<String> = []
    private(set) var server: MCPServer!

    init(confirm outcome: ConfirmationOutcome = .approved, running: Set<String> = [], simctl: (any Simctl)? = nil,
         freeSpace: (@Sendable () -> Int64?)? = nil) throws {
        let tmp = FileManager.default.temporaryDirectory
            .appendingPathComponent("sweeply-tests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: tmp, withIntermediateDirectories: true)
        base = URL(fileURLWithPath: PathGuard.realPath(tmp.path)!, isDirectory: true)
        precondition(base.path.contains("sweeply-tests-"), "임시 폴더가 아닙니다")
        home = base.appendingPathComponent("home", isDirectory: true)
        outside = base.appendingPathComponent("outside", isDirectory: true)
        trash = base.appendingPathComponent("FakeTrash", isDirectory: true)
        confirmer = RecordingConfirmer(outcome)
        self.running = running

        try build()

        let locations = UserLocations(home: home, applicationFolders: [home.appendingPathComponent("Applications", isDirectory: true)])
        var cleaner = Cleaner(locations: locations, trasher: FolderTrasher(folder: trash), simctl: simctl)
        cleaner.freeSpace = freeSpace
        let runningBox = RunningBox(running)
        runningBoxRef = runningBox
        let clock = self.clock
        let environment = MCPEnvironment(
            locations: locations, cleaner: cleaner, confirmer: confirmer,
            isAppRunning: { path in runningBox.contains((path as NSString).lastPathComponent) },
            now: { clock.now }, simctl: simctl)
        server = MCPServer(environment: environment)
    }

    private var runningBoxRef: RunningBox?
    func setRunning(_ names: Set<String>) { runningBoxRef?.set(names) }

    deinit { try? FileManager.default.removeItem(at: base) }

    @discardableResult
    func file(_ relative: String, bytes: Int = 4_000, in root: URL? = nil) throws -> URL {
        let url = (root ?? home).appendingPathComponent(relative)
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data(repeating: 0x61, count: bytes).write(to: url)
        return url
    }

    func exists(_ relative: String, in root: URL? = nil) -> Bool {
        var st = stat()
        return lstat((root ?? home).appendingPathComponent(relative).path, &st) == 0
    }

    private func build() throws {
        // 바깥 표식
        try file("marker.txt", bytes: 10, in: outside)
        // 안전: 사용자 캐시 · 로그
        try file("Library/Caches/com.example.app/cache.bin", bytes: 50_000)
        try file("Library/Caches/com.other.tool/data.bin", bytes: 20_000)
        try FileManager.default.createSymbolicLink(at: home.appendingPathComponent("Library/Caches/com.other.tool/escape"),
                                                   withDestinationURL: outside)
        try file("Library/Logs/ExampleLogs/run.log", bytes: 8_000)
        // 주의: npm 캐시 · 휴지통
        try file(".npm/_cacache/content/blob", bytes: 30_000)
        try file(".Trash/old.txt", bytes: 5_000)
        // 안내만: Docker
        try file("Library/Containers/com.docker.docker/Data/disk.img", bytes: 12_000)
        // 큰 파일(기준 1MB로 찾는다)
        try file("Movies/big.mov", bytes: 3_000_000)
        try file("Downloads/installer.dmg", bytes: 2_000_000)
        try file("Documents/small.txt", bytes: 1_000)
        // 앱과 관련 파일
        try file("Applications/Example.app/Contents/MacOS/Example", bytes: 40_000)
        let plist: [String: Any] = ["CFBundleIdentifier": "com.example.app", "CFBundleShortVersionString": "1.2"]
        let data = try PropertyListSerialization.data(fromPropertyList: plist, format: .xml, options: 0)
        try data.write(to: home.appendingPathComponent("Applications/Example.app/Contents/Info.plist"))
        try file("Library/Application Support/com.example.app/state.db", bytes: 9_000)
        try file("Library/Preferences/com.example.app.plist", bytes: 500)
        try file("Library/Application Support/Example/legacy.dat", bytes: 7_000)
        try file("Library/Application Support/com.example.app.helper/keep.dat", bytes: 700)
    }

    // MARK: 주고받기

    /// 이전 규격 초기화
    func initialize(client: String = "Test Client", version: String = "2025-11-25") throws -> JSONValue {
        try request("initialize", ["protocolVersion": .string(version), "capabilities": [:],
                                   "clientInfo": ["name": .string(client), "version": "1.0"]])
    }

    private var nextID: Int64 = 1

    /// 요청 하나를 보내고 답을 받는다.
    func request(_ method: String, _ params: JSONValue? = nil, modern: Bool = false, client: String = "Modern Client") throws -> JSONValue {
        nextID += 1
        var p = params ?? [:]
        if modern {
            p = p.setting("_meta", [
                "io.modelcontextprotocol/protocolVersion": "2026-07-28",
                "io.modelcontextprotocol/clientCapabilities": [:],
                "io.modelcontextprotocol/clientInfo": ["name": .string(client), "version": "1.0"],
            ])
        }
        let message: JSONValue = ["jsonrpc": "2.0", "id": .int(nextID), "method": .string(method), "params": p]
        let line = try #require(server.handleLine(message.serialized))
        #expect(!line.contains("\n"))
        return try JSONValue.parse(line)
    }

    /// 도구를 부르고 결과(result)를 돌려준다.
    func call(_ name: String, _ arguments: JSONValue = [:], modern: Bool = false) throws -> JSONValue {
        let response = try request("tools/call", ["name": .string(name), "arguments": arguments], modern: modern)
        return try #require(response["result"], "result 없음: \(response.serialized)")
    }

    /// 도구 결과의 구조화 결과(오류면 실패)
    func structured(_ name: String, _ arguments: JSONValue = [:], modern: Bool = false) throws -> JSONValue {
        let result = try call(name, arguments, modern: modern)
        #expect(result["isError"] == false, "오류: \(result.serialized)")
        let structured = try #require(result["structuredContent"])
        // 글 결과는 구조화 결과를 그대로 직렬화한 것
        let text = try #require(result["content"]?.arrayValue?.first?["text"]?.stringValue)
        #expect(try JSONValue.parse(text) == structured)
        return structured
    }

    /// 오류 결과의 글
    func errorText(_ name: String, _ arguments: JSONValue = [:]) throws -> String {
        let result = try call(name, arguments)
        #expect(result["isError"] == true, "오류가 아님: \(result.serialized)")
        return result["content"]?.arrayValue?.first?["text"]?.stringValue ?? ""
    }

    // MARK: 스캔 도우미

    func scanJunk() throws -> JSONValue { try structured("scan_junk", ["limit": 1000]) }

    /// 정크 스캔에서 이름으로 항목 ID 찾기
    func junkID(_ scan: JSONValue, name: String) throws -> String {
        let items = try #require(scan["items"]?.arrayValue)
        let item = try #require(items.first { $0["name"]?.stringValue == name }, "\(name) 없음")
        return try #require(item["id"]?.stringValue)
    }

    func ids(_ values: [String]) -> JSONValue { .array(values.map { .string($0) }) }

    /// 바깥 표식과 가짜 홈 밖이 그대로인지
    func expectOutsideUntouched(sourceLocation: SourceLocation = #_sourceLocation) {
        #expect(exists("marker.txt", in: outside), sourceLocation: sourceLocation)
        let contents = (try? FileManager.default.contentsOfDirectory(atPath: outside.path)) ?? []
        #expect(contents == ["marker.txt"], sourceLocation: sourceLocation)
    }
}

final class RunningBox: @unchecked Sendable {
    private let lock = NSLock()
    private var names: Set<String>
    init(_ names: Set<String>) { self.names = names }
    func set(_ new: Set<String>) { lock.lock(); names = new; lock.unlock() }
    func contains(_ name: String) -> Bool { lock.lock(); defer { lock.unlock() }; return names.contains(name) }
}

final class TestClock: @unchecked Sendable {
    private let lock = NSLock()
    private var value = Date(timeIntervalSince1970: 1_800_000_000)
    var now: Date { lock.lock(); defer { lock.unlock() }; return value }
    func advance(_ seconds: TimeInterval) { lock.lock(); value += seconds; lock.unlock() }
}

/// 받은 확인 요청을 적어 두고 정해진 답을 하는 확인자
final class RecordingConfirmer: Confirmer, @unchecked Sendable {
    private let lock = NSLock()
    private var _requests: [ConfirmationRequest] = []
    private var _outcome: ConfirmationOutcome
    init(_ outcome: ConfirmationOutcome) { _outcome = outcome }

    var requests: [ConfirmationRequest] { lock.lock(); defer { lock.unlock() }; return _requests }
    func set(_ outcome: ConfirmationOutcome) { lock.lock(); _outcome = outcome; lock.unlock() }

    func confirm(_ request: ConfirmationRequest) -> ConfirmationOutcome {
        lock.lock(); defer { lock.unlock() }
        _requests.append(request)
        return _outcome
    }
}
