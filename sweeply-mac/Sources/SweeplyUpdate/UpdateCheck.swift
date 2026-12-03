import Foundation

// 새 버전 알림. 기본으로 꺼져 있고, 사용자가 설정에서 켰을 때만
// GitHub Releases의 latest를 익명 GET 한 번으로 읽는다(앱 시작 때, 하루 최대 한 번).
// 내려받기 · 설치는 하지 않는다. 새 버전이 있으면 화면이 배너와 릴리스 페이지 열기 버튼을 보여 준다.

/// x.y.z(앞의 v는 허용). 시험판 꼬리(-beta 등)가 붙은 버전은 받지 않는다.
public struct SemanticVersion: Comparable, CustomStringConvertible, Sendable {
    public let major: Int
    public let minor: Int
    public let patch: Int

    public init?(_ text: String) {
        var raw = text.trimmingCharacters(in: .whitespacesAndNewlines)
        if raw.hasPrefix("v") || raw.hasPrefix("V") { raw.removeFirst() }
        let parts = raw.split(separator: ".", omittingEmptySubsequences: false)
        guard parts.count == 3 else { return nil }
        var numbers: [Int] = []
        for part in parts {
            // 숫자만(앞의 +, 시험판 꼬리, 빈 칸 거부). 터무니없이 긴 값도 거부한다.
            guard !part.isEmpty, part.count <= 6, part.allSatisfy({ $0.isASCII && $0.isNumber }),
                  let n = Int(part) else { return nil }
            numbers.append(n)
        }
        major = numbers[0]; minor = numbers[1]; patch = numbers[2]
    }

    public var description: String { "\(major).\(minor).\(patch)" }

    public static func < (a: Self, b: Self) -> Bool {
        (a.major, a.minor, a.patch) < (b.major, b.minor, b.patch)
    }
}

/// GitHub가 알려 준 최신 릴리스(필요한 것만)
public struct LatestRelease: Equatable, Sendable {
    public let tag: String
    public let draft: Bool
    public let prerelease: Bool
    public init(tag: String, draft: Bool = false, prerelease: Bool = false) {
        self.tag = tag; self.draft = draft; self.prerelease = prerelease
    }
}

/// 최신 릴리스를 읽어 오는 곳. 실제로는 GitHub, 시험에서는 가짜.
public protocol ReleaseSource: Sendable {
    func latestRelease() async throws -> LatestRelease
}

/// 마지막 확인 시각과 그때 본 최신 버전을 두는 곳. 실제로는 UserDefaults, 시험에서는 메모리.
public protocol UpdateStore: AnyObject {
    var isEnabled: Bool { get set }
    var lastAttempt: Date? { get set }
    /// 마지막으로 성공한 확인에서 본 최신 버전(x.y.z)
    var lastSeenLatest: String? { get set }
}

/// 새 버전이 있다
public struct AvailableUpdate: Equatable, Sendable {
    public let version: SemanticVersion
    /// 릴리스 페이지. 응답의 주소를 쓰지 않고 정해 둔 저장소 주소와 확인한 버전으로 만든다.
    public let releasePage: URL
}

public struct UpdateChecker {
    public static let repository = "chonghg22/sweeply"
    public static let latestAPI = URL(string: "https://api.github.com/repos/\(repository)/releases/latest")!
    public static func releasePage(for version: SemanticVersion) -> URL {
        URL(string: "https://github.com/\(repository)/releases/tag/v\(version)")!
    }
    public static let interval: TimeInterval = 24 * 60 * 60

    let source: ReleaseSource
    let store: UpdateStore
    let now: () -> Date

    public init(source: ReleaseSource, store: UpdateStore, now: @escaping () -> Date = Date.init) {
        self.source = source; self.store = store; self.now = now
    }

    /// 앱 시작 때 부른다. 꺼져 있으면 아무것도 하지 않는다(요청도 보내지 않는다).
    /// 마지막 시도에서 하루가 안 지났으면 요청하지 않고 그때 본 버전으로 판단한다.
    /// 네트워크 · 응답 실패는 조용히 넘긴다(nil). 실패해도 시도 시각은 남겨 하루에 한 번만 시도한다.
    /// `force`: 사용자가 방금 켰을 때처럼 하루 제한 없이 한 번 확인한다.
    public func check(currentVersion: String, force: Bool = false) async -> AvailableUpdate? {
        guard store.isEnabled, let current = SemanticVersion(currentVersion) else { return nil }
        let due: Bool = {
            guard !force, let last = store.lastAttempt else { return true }
            let elapsed = now().timeIntervalSince(last)
            return elapsed >= Self.interval || elapsed < 0 // 시계가 뒤로 가면 다시 확인한다
        }()
        if due {
            store.lastAttempt = now()
            if let release = try? await source.latestRelease(), !release.draft, !release.prerelease,
               let latest = SemanticVersion(release.tag) {
                store.lastSeenLatest = latest.description
            }
        }
        guard let seen = store.lastSeenLatest.flatMap(SemanticVersion.init), seen > current else { return nil }
        return AvailableUpdate(version: seen, releasePage: Self.releasePage(for: seen))
    }
}

/// GitHub REST API의 releases/latest를 익명으로 읽는다.
/// 쿠키 · 캐시 · 자격 증명을 쓰지 않는 임시 세션, 정해 둔 주소 하나, 기기 · 사용자 정보 없는 헤더.
public struct GitHubReleaseSource: ReleaseSource {
    public enum Failure: Error { case badStatus(Int), badBody }

    public init() {}

    public func latestRelease() async throws -> LatestRelease {
        let config = URLSessionConfiguration.ephemeral
        config.httpCookieStorage = nil
        config.httpShouldSetCookies = false
        config.urlCredentialStorage = nil
        config.urlCache = nil
        config.requestCachePolicy = .reloadIgnoringLocalCacheData
        config.timeoutIntervalForRequest = 15
        config.timeoutIntervalForResource = 20
        let session = URLSession(configuration: config)
        defer { session.finishTasksAndInvalidate() }

        var request = URLRequest(url: UpdateChecker.latestAPI)
        request.httpMethod = "GET"
        request.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept")
        // GitHub API는 User-Agent를 요구한다. 버전 · 기기 정보는 넣지 않는다.
        request.setValue("Sweeply", forHTTPHeaderField: "User-Agent")
        let (data, response) = try await session.data(for: request)
        let status = (response as? HTTPURLResponse)?.statusCode ?? 0
        guard status == 200 else { throw Failure.badStatus(status) }
        return try Self.parse(data)
    }

    static func parse(_ data: Data) throws -> LatestRelease {
        guard let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let tag = object["tag_name"] as? String else { throw Failure.badBody }
        return LatestRelease(tag: tag, draft: object["draft"] as? Bool ?? false,
                             prerelease: object["prerelease"] as? Bool ?? false)
    }
}

/// UserDefaults에 둔다. 키는 앱 설정 파일(io.github.chonghg22.sweeply.plist)에 남는다.
public final class DefaultsUpdateStore: UpdateStore {
    public static let enabledKey = "checkForUpdates"
    static let lastAttemptKey = "updateCheckLastAttempt"
    static let lastSeenKey = "updateCheckLastSeenLatest"
    let defaults: UserDefaults

    public init(defaults: UserDefaults = .standard) { self.defaults = defaults }

    /// 기본은 꺼짐(값이 없으면 false)
    public var isEnabled: Bool {
        get { defaults.bool(forKey: Self.enabledKey) }
        set { defaults.set(newValue, forKey: Self.enabledKey) }
    }
    public var lastAttempt: Date? {
        get { defaults.object(forKey: Self.lastAttemptKey) as? Date }
        set { defaults.set(newValue, forKey: Self.lastAttemptKey) }
    }
    public var lastSeenLatest: String? {
        get { defaults.string(forKey: Self.lastSeenKey) }
        set { defaults.set(newValue, forKey: Self.lastSeenKey) }
    }
}
