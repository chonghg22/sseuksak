import Foundation

/// 설치된 앱 하나
public struct AppInfo: Codable, Identifiable, Sendable, Hashable {
    /// 앱 번들 경로(`~/…` 또는 `/Applications/…`). 목록 안에서 유일하다.
    public let id: String
    public let path: String
    public let name: String
    public let bundleIdentifier: String?
    public let version: String?

    public var url: URL { URL(fileURLWithPath: path) }
}

/// `/Applications`, `~/Applications`의 앱 목록. 시스템 앱(`/System` 아래를 가리키는 것)은 뺀다.
public struct AppCatalog: Sendable {
    public let folders: [URL]
    public let home: URL

    public init(locations: UserLocations) {
        folders = locations.applicationFolders
        home = locations.home
    }

    public init(folders: [URL], home: URL) {
        self.folders = folders
        self.home = home
    }

    public func listApps() -> [AppInfo] {
        var apps: [AppInfo] = []
        var seen = Set<String>()
        for folder in folders {
            guard case .entries(let entries) = DirectoryListing.children(of: folder, includeHidden: false) else { continue }
            for entry in entries {
                if entry.pathExtension == "app" {
                    if let app = makeApp(entry), seen.insert(app.path).inserted { apps.append(app) }
                } else if DirectoryListing.isRealDirectory(entry),
                          case .entries(let inner) = DirectoryListing.children(of: entry, includeHidden: false) {
                    // 한 단계 아래 폴더(예: /Applications/Utilities, 회사 이름 폴더)
                    for app in inner where app.pathExtension == "app" {
                        if let info = makeApp(app), seen.insert(info.path).inserted { apps.append(info) }
                    }
                }
            }
        }
        return apps.sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
    }

    /// 경로 하나로 앱 정보를 만든다. 시스템 앱 · 링크 · 이 앱 자신이면 nil.
    public func makeApp(_ url: URL) -> AppInfo? {
        // 심볼릭 링크(예: Safari → /System/Cryptexes/…)와 시스템 영역의 앱은 뺀다
        guard DirectoryListing.isRealDirectory(url) else { return nil }
        if let real = PathGuard.realPath(url.path), real.hasPrefix("/System/") { return nil }
        let infoURL = url.appendingPathComponent("Contents/Info.plist")
        let info = (try? Data(contentsOf: infoURL)).flatMap {
            try? PropertyListSerialization.propertyList(from: $0, format: nil) as? [String: Any]
        } ?? [:]
        let bundleID = info["CFBundleIdentifier"] as? String
        if bundleID == AppIdentity.bundleIdentifier { return nil }
        let version = (info["CFBundleShortVersionString"] as? String) ?? (info["CFBundleVersion"] as? String)
        let name = url.deletingPathExtension().lastPathComponent
        return AppInfo(id: tildePath(url, home: home), path: url.path, name: name,
                       bundleIdentifier: bundleID, version: version)
    }
}

/// 앱 제거 때 함께 옮길 수 있는 항목(앱 번들 자신 포함)
public struct RemovalItem: Codable, Identifiable, Sendable, Hashable {
    public enum Match: String, Codable, Sendable {
        /// 앱 번들 자체
        case appBundle
        /// 번들 ID가 정확히 일치
        case bundleIdentifier
        /// 폴더 이름이 앱 이름과 정확히 일치(확인 필요 — 기본 해제)
        case appName
    }

    /// 홈 기준 경로. 계획 안에서 유일하다.
    public let id: String
    public let path: String
    /// 무엇인지(예: "앱 지원 파일")
    public let kind: String
    public let match: Match
    public var size: Int64

    public var isSelectedByDefault: Bool { match != .appName }
}

/// 앱 하나를 제거할 계획: 앱 번들과 관련 파일 목록
public struct AppRemovalPlan: Codable, Sendable {
    public var app: AppInfo
    public var items: [RemovalItem]

    public func item(id: String) -> RemovalItem? { items.first { $0.id == id } }
    public var defaultSelection: Set<String> { Set(items.filter(\.isSelectedByDefault).map(\.id)) }
    public var totalSize: Int64 { items.reduce(0) { $0 + $1.size } }
}

/// 번들 ID로 `~/Library` 아래의 관련 파일을 찾는다.
///
/// 번들 ID가 "정확히" 맞는 이름만 잡는다. `com.example.app`을 찾을 때 `com.example.app.helper`나
/// `com.example.application`은 잡지 않는다(다른 앱의 파일일 수 있다).
public struct RelatedFilesFinder: Sendable {
    public let library: URL
    public let home: URL

    public init(locations: UserLocations) {
        library = locations.library
        home = locations.home
    }

    public init(library: URL, home: URL) {
        self.library = library
        self.home = home
    }

    enum Pattern {
        /// 이름이 번들 ID와 같다
        case exact
        /// 번들 ID + 접미사(예: ".plist")
        case suffix(String)
        /// Preferences/ByHost: `<id>.<UUID 또는 16진수>.plist`
        case byHost
        /// Group Containers: `group.<id>` 또는 `<팀ID 10자>.<id>`
        case groupContainer
        /// 앱 이름과 같은 폴더(기본 해제)
        case appName
    }

    struct Place {
        var folder: String
        var kind: String
        var patterns: [Pattern]
    }

    static let places: [Place] = [
        Place(folder: "Application Support", kind: "앱 지원 파일", patterns: [.exact, .appName]),
        Place(folder: "Caches", kind: "캐시", patterns: [.exact]),
        Place(folder: "Preferences", kind: "환경설정", patterns: [.suffix(".plist")]),
        Place(folder: "Preferences/ByHost", kind: "환경설정(기기별)", patterns: [.byHost]),
        Place(folder: "Containers", kind: "컨테이너", patterns: [.exact]),
        Place(folder: "Group Containers", kind: "그룹 컨테이너", patterns: [.groupContainer]),
        Place(folder: "Saved Application State", kind: "창 상태", patterns: [.suffix(".savedState")]),
        Place(folder: "Logs", kind: "로그", patterns: [.exact, .appName]),
        Place(folder: "LaunchAgents", kind: "자동 실행 항목", patterns: [.suffix(".plist")]),
        Place(folder: "HTTPStorages", kind: "네트워크 저장소", patterns: [.exact, .suffix(".binarycookies")]),
        Place(folder: "WebKit", kind: "웹 데이터", patterns: [.exact]),
        Place(folder: "Cookies", kind: "쿠키", patterns: [.suffix(".binarycookies")]),
        Place(folder: "Application Scripts", kind: "앱 스크립트", patterns: [.exact]),
    ]

    /// 번들 ID로 쓸 수 있는 문자열인지(영문 · 숫자 · `.` · `-`, 점 하나 이상)
    static func isValidBundleID(_ id: String) -> Bool {
        guard id.count >= 3, id.contains("."), !id.hasPrefix("."), !id.hasSuffix("."), !id.contains("..") else { return false }
        return id.allSatisfy { $0.isASCII && ($0.isLetter || $0.isNumber || $0 == "." || $0 == "-" || $0 == "_") }
    }

    static func matches(_ name: String, pattern: Pattern, bundleID: String, appName: String?) -> Bool {
        func same(_ a: String, _ b: String) -> Bool { a.caseInsensitiveCompare(b) == .orderedSame }
        switch pattern {
        case .exact:
            return same(name, bundleID)
        case .suffix(let suffix):
            return same(name, bundleID + suffix)
        case .byHost:
            let prefix = bundleID + "."
            guard name.lowercased().hasPrefix(prefix.lowercased()), name.lowercased().hasSuffix(".plist") else { return false }
            let middle = name.dropFirst(prefix.count).dropLast(".plist".count)
            // 기기 식별자만 허용: UUID(8-4-4-4-12) 또는 12자 이상 16진수. 점이 들어가면 다른 번들 ID다.
            let hex = CharacterSet(charactersIn: "0123456789abcdefABCDEF-")
            return middle.count >= 12 && !middle.contains(".") && middle.unicodeScalars.allSatisfy { hex.contains($0) }
        case .groupContainer:
            if same(name, "group." + bundleID) { return true }
            let parts = name.split(separator: ".", maxSplits: 1).map(String.init)
            guard parts.count == 2, parts[0].count == 10,
                  parts[0].allSatisfy({ $0.isASCII && ($0.isUppercase || $0.isNumber) }) else { return false }
            return same(parts[1], bundleID)
        case .appName:
            guard let appName, appName.count >= 3 else { return false }
            return same(name, appName)
        }
    }

    /// 앱의 제거 계획을 만든다. 크기도 잰다(읽기만).
    public func plan(for app: AppInfo, isCancelled: () -> Bool = { false }) -> AppRemovalPlan {
        var items: [RemovalItem] = []
        let appSize = SizeCalculator.measure(app.url, isCancelled: isCancelled).bytes
        items.append(RemovalItem(id: app.id, path: app.path, kind: "앱", match: .appBundle, size: appSize))
        for file in relatedFiles(bundleID: app.bundleIdentifier, appName: app.name, isCancelled: isCancelled) {
            items.append(file)
        }
        return AppRemovalPlan(app: app, items: items)
    }

    /// 번들 ID(와 앱 이름)로 관련 파일을 찾는다.
    public func relatedFiles(bundleID: String?, appName: String?, isCancelled: () -> Bool = { false }) -> [RemovalItem] {
        guard let bundleID, RelatedFilesFinder.isValidBundleID(bundleID) else { return [] }
        var results: [RemovalItem] = []
        var seen = Set<String>()
        for place in RelatedFilesFinder.places {
            let folder = library.appendingPathComponent(place.folder, isDirectory: true)
            guard case .entries(let entries) = DirectoryListing.children(of: folder) else { continue }
            for entry in entries {
                let name = entry.lastPathComponent
                for pattern in place.patterns where RelatedFilesFinder.matches(name, pattern: pattern, bundleID: bundleID, appName: appName) {
                    guard seen.insert(entry.path).inserted else { break }
                    let match: RemovalItem.Match
                    if case .appName = pattern { match = .appName } else { match = .bundleIdentifier }
                    let size = SizeCalculator.measure(entry, isCancelled: isCancelled).bytes
                    results.append(RemovalItem(id: tildePath(entry, home: home), path: entry.path,
                                               kind: place.kind, match: match, size: size))
                    break
                }
            }
        }
        return results
    }
}
