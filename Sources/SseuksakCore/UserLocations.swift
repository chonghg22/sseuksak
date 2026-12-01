import Foundation

/// 스캔 · 정리에 쓰는 경로 모음.
///
/// 모든 경로는 `home`에서 만들어진다. 앱은 실제 홈 폴더를, 시험은 임시 폴더에 만든
/// 가짜 홈을 넣는다. 사용자 이름이나 절대 경로를 코드에 박아 두지 않는다.
public struct UserLocations: Sendable, Hashable {
    public let home: URL
    /// 앱을 찾는 폴더. 기본은 `/Applications`와 `~/Applications`.
    public let applicationFolders: [URL]

    /// 홈 · 앱 폴더가 심볼릭 링크(또는 링크를 거치는 경로)이면 실제 경로로 바꿔 둔다.
    /// 그래야 그 아래의 캐시 · 로그 경로가 링크 없이 만들어지고, 정리 때 `PathGuard`가 받아들인다.
    /// (`~/Library/Caches` 같은 하위 폴더 자체가 링크이면 그대로 두고, `PathGuard`가 그 루트를 쓰지 않는다.)
    public init(home: URL, applicationFolders: [URL]? = nil) {
        self.home = UserLocations.resolved(home)
        self.applicationFolders = (applicationFolders ?? [
            URL(fileURLWithPath: "/Applications", isDirectory: true),
            self.home.appendingPathComponent("Applications", isDirectory: true),
        ]).map(UserLocations.resolved)
    }

    static func resolved(_ url: URL) -> URL {
        if let real = PathGuard.realPath(url.path) { return URL(fileURLWithPath: real, isDirectory: true) }
        return url.standardizedFileURL
    }

    /// 현재 사용자의 실제 홈 폴더.
    public static var current: UserLocations {
        UserLocations(home: FileManager.default.homeDirectoryForCurrentUser)
    }

    public var library: URL { home.appendingPathComponent("Library", isDirectory: true) }
    public var caches: URL { library.appendingPathComponent("Caches", isDirectory: true) }
    public var logs: URL { library.appendingPathComponent("Logs", isDirectory: true) }
    public var trash: URL { home.appendingPathComponent(".Trash", isDirectory: true) }
    public var npmCache: URL { home.appendingPathComponent(".npm/_cacache", isDirectory: true) }
    public var gradleCaches: URL { home.appendingPathComponent(".gradle/caches", isDirectory: true) }
    public var dotCache: URL { home.appendingPathComponent(".cache", isDirectory: true) }
    public var xcodeDerivedData: URL { library.appendingPathComponent("Developer/Xcode/DerivedData", isDirectory: true) }
    public var simulatorCaches: URL { library.appendingPathComponent("Developer/CoreSimulator/Caches", isDirectory: true) }
    public var safariContainerCaches: URL {
        library.appendingPathComponent("Containers/com.apple.Safari/Data/Library/Caches", isDirectory: true)
    }
    public var dockerData: URL { library.appendingPathComponent("Containers/com.docker.docker/Data", isDirectory: true) }

    /// 정크 정리(바로 삭제)를 허용하는 루트. 이 폴더들 "안"만 지울 수 있고, 폴더 자체는 지울 수 없다.
    public var junkDeleteRoots: [URL] {
        [caches, logs, trash, npmCache, gradleCaches, dotCache, xcodeDerivedData, simulatorCaches, safariContainerCaches]
    }

    /// 휴지통 이동을 허용하는 루트(큰 파일 · 앱 · 앱 관련 파일).
    public var trashRoots: [URL] { [home] + applicationFolders }

    /// 어떤 경우에도 지우거나 옮기지 않는 폴더(그 폴더 자체). 그 안의 항목은 루트 규칙을 따른다.
    public var protectedFolders: [URL] {
        let homeChildren = ["Desktop", "Documents", "Downloads", "Movies", "Music", "Pictures", "Public",
                            "Applications", "Library", ".Trash", ".ssh", ".config"]
            .map { home.appendingPathComponent($0, isDirectory: true) }
        let libraryChildren = ["Application Support", "Caches", "Preferences", "Containers", "Group Containers",
                               "Saved Application State", "Logs", "LaunchAgents", "HTTPStorages", "WebKit",
                               "Cookies", "Application Scripts", "Keychains", "Mail", "Messages", "Mobile Documents",
                               "CloudStorage", "Developer", "Safari", "Fonts"]
            .map { library.appendingPathComponent($0, isDirectory: true) }
        return [home] + homeChildren + libraryChildren + applicationFolders
    }
}

/// 홈 폴더 기준 표시용 경로(`~/Library/Caches/...`). 화면 · 로그 · ID에 절대 경로 대신 쓴다.
public func tildePath(_ url: URL, home: URL) -> String {
    let path = url.standardizedFileURL.path
    let homePath = home.standardizedFileURL.path
    if path == homePath { return "~" }
    if path.hasPrefix(homePath + "/") { return "~" + path.dropFirst(homePath.count) }
    return path
}
