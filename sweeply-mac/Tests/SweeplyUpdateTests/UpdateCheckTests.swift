import Foundation
import Testing
@testable import SweeplyUpdate

private final class FakeSource: ReleaseSource, @unchecked Sendable {
    enum Reply { case release(LatestRelease), failure }
    private let lock = NSLock()
    private var reply: Reply
    private(set) var calls = 0
    init(_ reply: Reply) { self.reply = reply }
    func set(_ reply: Reply) { lock.withLock { self.reply = reply } }
    private func next() -> Reply { lock.withLock { calls += 1; return reply } }
    func latestRelease() async throws -> LatestRelease {
        switch next() {
        case .release(let r): return r
        case .failure: throw URLError(.notConnectedToInternet)
        }
    }
}

private final class MemoryStore: UpdateStore {
    var isEnabled: Bool
    var lastAttempt: Date?
    var lastSeenLatest: String?
    init(enabled: Bool = true) { isEnabled = enabled }
}

private final class Clock: @unchecked Sendable {
    var date = Date(timeIntervalSince1970: 1_800_000_000)
    func advance(hours: Double) { date += hours * 3600 }
}

@Suite("새 버전 알림")
struct UpdateCheckTests {
    @Test(arguments: [
        ("0.4.0", "0.2.0", true), ("v0.4.0", "0.3.9", true), ("0.10.0", "0.9.0", true),
        ("1.0.0", "0.99.99", true), ("0.2.1", "0.2.0", true),
        ("0.2.0", "0.2.0", false), ("v0.2.0", "0.4.0", false), ("0.9.0", "0.10.0", false),
    ])
    func comparesNumerically(_ a: String, _ b: String, _ greater: Bool) throws {
        let x = try #require(SemanticVersion(a)), y = try #require(SemanticVersion(b))
        #expect((x > y) == greater)
    }

    @Test(arguments: ["", "0.4", "0.4.0.1", "0.4.0-beta", "0.4.x", "v", "1..0", "+1.0.0", "0.4.0 ", "１.0.0", "9999999.0.0"])
    func rejectsWhatIsNotPlainXYZ(_ text: String) {
        if text == "0.4.0 " { #expect(SemanticVersion(text)?.description == "0.4.0"); return } // 앞뒤 공백만 허용
        #expect(SemanticVersion(text) == nil)
    }

    @Test func offByDefaultSendsNothing() async {
        let defaults = UserDefaults(suiteName: "sweeply-update-test-\(UUID())")!
        let store = DefaultsUpdateStore(defaults: defaults)
        #expect(store.isEnabled == false)
        let source = FakeSource(.release(LatestRelease(tag: "v9.0.0")))
        let result = await UpdateChecker(source: source, store: store).check(currentVersion: "0.4.0")
        #expect(result == nil)
        #expect(source.calls == 0)
        #expect(store.lastAttempt == nil)
    }

    @Test func showsNewerVersionWithFixedReleasePage() async throws {
        let source = FakeSource(.release(LatestRelease(tag: "v0.5.0")))
        let result = try #require(await UpdateChecker(source: source, store: MemoryStore()).check(currentVersion: "0.4.0"))
        #expect(result.version.description == "0.5.0")
        #expect(result.releasePage.absoluteString == "https://github.com/chonghg22/sweeply/releases/tag/v0.5.0")
    }

    @Test(arguments: ["v0.4.0", "v0.3.0", "nightly", "v0.5.0-rc1"])
    func noBannerWhenNotNewerOrUnreadable(_ tag: String) async {
        let source = FakeSource(.release(LatestRelease(tag: tag)))
        #expect(await UpdateChecker(source: source, store: MemoryStore()).check(currentVersion: "0.4.0") == nil)
    }

    @Test func ignoresDraftsAndPrereleases() async {
        let store = MemoryStore()
        let source = FakeSource(.release(LatestRelease(tag: "v0.5.0", prerelease: true)))
        #expect(await UpdateChecker(source: source, store: store).check(currentVersion: "0.4.0") == nil)
        source.set(.release(LatestRelease(tag: "v0.5.0", draft: true)))
        #expect(await UpdateChecker(source: source, store: store).check(currentVersion: "0.4.0", force: true) == nil)
        #expect(store.lastSeenLatest == nil)
    }

    @Test func networkFailureIsSilentAndStillCountsAsTodaysAttempt() async {
        let clock = Clock()
        let store = MemoryStore()
        let source = FakeSource(.failure)
        let checker = UpdateChecker(source: source, store: store, now: { clock.date })
        #expect(await checker.check(currentVersion: "0.4.0") == nil)
        #expect(source.calls == 1)
        #expect(store.lastAttempt == clock.date)
        clock.advance(hours: 5)
        source.set(.release(LatestRelease(tag: "v0.5.0")))
        #expect(await checker.check(currentVersion: "0.4.0") == nil) // 하루가 안 지나 다시 묻지 않는다
        #expect(source.calls == 1)
        clock.advance(hours: 20)
        #expect(await checker.check(currentVersion: "0.4.0")?.version.description == "0.5.0")
        #expect(source.calls == 2)
    }

    @Test func atMostOncePerDayButKeepsShowingWhatItSaw() async {
        let clock = Clock()
        let store = MemoryStore()
        let source = FakeSource(.release(LatestRelease(tag: "v0.5.0")))
        let checker = UpdateChecker(source: source, store: store, now: { clock.date })
        #expect(await checker.check(currentVersion: "0.4.0") != nil)
        clock.advance(hours: 3)
        #expect(await checker.check(currentVersion: "0.4.0")?.version.description == "0.5.0") // 다시 켜도 배너는 남는다
        #expect(source.calls == 1)
        // 새 버전을 설치하면(현재 버전이 같아지면) 배너가 사라진다
        #expect(await checker.check(currentVersion: "0.5.0") == nil)
        #expect(source.calls == 1)
    }

    @Test func failureKeepsLastSeenVersion() async {
        let clock = Clock()
        let store = MemoryStore()
        let source = FakeSource(.release(LatestRelease(tag: "v0.5.0")))
        let checker = UpdateChecker(source: source, store: store, now: { clock.date })
        _ = await checker.check(currentVersion: "0.4.0")
        clock.advance(hours: 25)
        source.set(.failure)
        #expect(await checker.check(currentVersion: "0.4.0")?.version.description == "0.5.0")
        #expect(source.calls == 2)
    }

    @Test func forceChecksRightAwayAndClockGoingBackRechecks() async {
        let clock = Clock()
        let store = MemoryStore()
        let source = FakeSource(.release(LatestRelease(tag: "v0.4.0")))
        let checker = UpdateChecker(source: source, store: store, now: { clock.date })
        _ = await checker.check(currentVersion: "0.4.0")
        source.set(.release(LatestRelease(tag: "v0.4.1")))
        #expect(await checker.check(currentVersion: "0.4.0", force: true)?.version.description == "0.4.1")
        clock.advance(hours: -2)
        _ = await checker.check(currentVersion: "0.4.0")
        #expect(source.calls == 3)
    }

    @Test func unknownCurrentVersionSendsNothing() async {
        let source = FakeSource(.release(LatestRelease(tag: "v0.5.0")))
        #expect(await UpdateChecker(source: source, store: MemoryStore()).check(currentVersion: "dev") == nil)
        #expect(source.calls == 0)
    }

    @Test func parsesGitHubResponseAndRejectsOthers() throws {
        let body = #"{"tag_name":"v0.4.0","draft":false,"prerelease":false,"html_url":"https://evil.example/"}"#
        #expect(try GitHubReleaseSource.parse(Data(body.utf8)) == LatestRelease(tag: "v0.4.0"))
        #expect(throws: GitHubReleaseSource.Failure.self) { try GitHubReleaseSource.parse(Data("<html>".utf8)) }
        #expect(throws: GitHubReleaseSource.Failure.self) { try GitHubReleaseSource.parse(Data(#"{"message":"API rate limit exceeded"}"#.utf8)) }
    }

    @Test func requestTargetsOnlyTheFixedEndpoint() {
        #expect(UpdateChecker.latestAPI.absoluteString == "https://api.github.com/repos/chonghg22/sweeply/releases/latest")
        #expect(UpdateChecker.latestAPI.query == nil)
    }
}
