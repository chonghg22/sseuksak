import Foundation

/// 지우거나 옮기기 전에 경로를 검사한다.
///
/// 규칙
/// - 절대 경로여야 하고 `..` 성분이 없어야 한다.
/// - 부모 폴더의 심볼릭 링크를 모두 풀어 표준화한 경로가 허용 루트 "안"에 있어야 한다.
///   (항목 자체가 심볼릭 링크이면 따라가지 않는다 — 링크만 지운다.)
/// - 허용 루트는 검사할 때마다 다시 확인하고, 루트 경로 어딘가에 심볼릭 링크가 있으면 그 루트를 쓰지 않는다.
///   (예: `~/.cache`가 `~/Documents/Projects`를 가리키면 그 안을 "캐시"로 보고 지우게 된다.)
/// - 허용 루트 자체, 홈 폴더, `/`, `/System`, `/Library`, `/Applications` 같은 보호 폴더는 거부한다.
/// - 시스템 영역(`/System`, `/usr`, `/bin`, `/sbin`, `/private/etc` …) 아래는 무조건 거부한다.
public struct PathGuard: Sendable {
    public enum Rejection: Error, Equatable, Sendable, CustomStringConvertible {
        case notAbsolute
        case invalidComponent
        case notFound
        case outsideAllowedRoots
        case isAllowedRoot
        case protectedPath
        case systemArea

        public var description: String {
            switch self {
            case .notAbsolute: return "절대 경로가 아님"
            case .invalidComponent: return "경로에 '..' 같은 성분이 있음"
            case .notFound: return "항목이 없음"
            case .outsideAllowedRoots: return "허용된 폴더 밖"
            case .isAllowedRoot: return "허용 루트 자체는 지울 수 없음"
            case .protectedPath: return "보호된 폴더"
            case .systemArea: return "시스템 영역"
            }
        }
    }

    /// 허용 루트로 받은 경로(표준화만 한 것).
    private let rootCandidates: [String]
    private let protectedPaths: Set<String>

    /// 지금 쓸 수 있는 허용 루트. 있는 폴더이고 경로 어디에도 심볼릭 링크가 없는 것만.
    /// 디스크 상태를 그때그때 읽는다(앱을 켠 뒤에 생긴 폴더, 바뀐 링크도 반영).
    public var allowedRoots: [String] { rootCandidates.compactMap(PathGuard.unlinkedRealPath) }

    static let alwaysProtected = ["/", "/System", "/Library", "/Applications", "/Users", "/private", "/var",
                                  "/etc", "/tmp", "/usr", "/bin", "/sbin", "/opt", "/Volumes", "/cores", "/dev"]
    static let systemPrefixes = ["/System/", "/usr/", "/bin/", "/sbin/", "/private/etc/", "/private/var/db/",
                                 "/Library/Apple/", "/dev/"]

    /// - Parameters:
    ///   - allowedRoots: 이 폴더들 안만 허용한다. 없는 폴더와 링크를 거치는 폴더는 무시한다.
    ///   - protected: 그 폴더 자체를 거부할 목록(홈 폴더 등).
    public init(allowedRoots: [URL], protected: [URL] = []) {
        rootCandidates = allowedRoots.compactMap { PathGuard.lexicalPath($0.path) }
        var set = Set(PathGuard.alwaysProtected.map { $0.lowercased() })
        for url in protected {
            set.insert(url.standardizedFileURL.path.lowercased())
            if let real = PathGuard.realPath(url.path) { set.insert(real.lowercased()) }
        }
        protectedPaths = set
    }

    /// 검사를 통과하면 표준화한 경로를, 아니면 거부 사유를 돌려준다.
    public func check(_ url: URL) -> Result<String, Rejection> {
        guard url.isFileURL else { return .failure(.notAbsolute) }
        let raw = url.path
        guard raw.hasPrefix("/") else { return .failure(.notAbsolute) }

        let components = raw.split(separator: "/", omittingEmptySubsequences: true).map(String.init)
        if components.contains("..") { return .failure(.invalidComponent) }
        let cleaned = components.filter { $0 != "." }
        guard let last = cleaned.last else { return .failure(.protectedPath) } // "/"

        // 항목 자체는 따라가지 않는다(lstat). 없으면 거부.
        var st = stat()
        guard lstat(raw, &st) == 0 else { return .failure(.notFound) }

        let parentRaw = "/" + cleaned.dropLast().joined(separator: "/")
        guard let parentReal = PathGuard.realPath(parentRaw) else { return .failure(.notFound) }
        let canonical = parentReal == "/" ? "/" + last : parentReal + "/" + last

        let roots = allowedRoots
        let lower = canonical.lowercased()
        if PathGuard.systemPrefixes.contains(where: { lower.hasPrefix($0.lowercased()) }) {
            return .failure(.systemArea)
        }
        if roots.contains(where: { $0.lowercased() == lower }) { return .failure(.isAllowedRoot) }
        if protectedPaths.contains(lower) { return .failure(.protectedPath) }
        guard roots.contains(where: { canonical.hasPrefix($0 == "/" ? "/" : $0 + "/") }) else {
            return .failure(.outsideAllowedRoots)
        }
        return .success(canonical)
    }

    /// 경로 어디에도 심볼릭 링크가 없으면 디스크에 적힌 표기의 경로를, 아니면(또는 없으면) nil.
    /// 대소문자나 유니코드 정규화(조합형 · 완성형)만 다른 것은 링크로 보지 않는다.
    public static func unlinkedRealPath(_ path: String) -> String? {
        // standardizedFileURL은 /private/var를 /var로 바꾸므로 쓰지 않는다
        guard let standardized = lexicalPath(path), let real = realPath(standardized) else { return nil }
        // Swift 문자열 비교는 정규화 차이를 같게 본다
        guard real.lowercased() == standardized.lowercased() else { return nil }
        return real
    }

    /// 디스크를 읽지 않고 `.`과 빈 성분만 걷어 낸 절대 경로. `..`가 있거나 절대 경로가 아니면 nil.
    static func lexicalPath(_ path: String) -> String? {
        guard path.hasPrefix("/") else { return nil }
        let parts = path.split(separator: "/", omittingEmptySubsequences: true).filter { $0 != "." }
        if parts.contains("..") { return nil }
        return "/" + parts.joined(separator: "/")
    }

    /// `realpath(3)`로 심볼릭 링크와 `..`를 모두 푼 경로. 없으면 nil.
    static func realPath(_ path: String) -> String? {
        guard let resolved = realpath(path, nil) else { return nil }
        defer { free(resolved) }
        return String(cString: resolved)
    }
}
