import Foundation
import SweeplyCore

/// 서버가 바깥 세상과 닿는 곳을 모은다. 실제 실행은 `MCPEnvironment.live()`를 쓰고,
/// 시험은 가짜 홈 · 가짜 휴지통 · 가짜 확인자 · 가짜 시계를 넣는다.
public struct MCPEnvironment: Sendable {
    public var locations: UserLocations
    /// 지우기 · 휴지통 이동은 모두 이것을 거친다(`PathGuard` 검사).
    public var cleaner: Cleaner
    public var simctl: (any Simctl)?
    /// 지우기 직전에 사람에게 묻는다.
    public var confirmer: Confirmer
    /// 앱 번들 경로(실제 경로)를 받아 그 안의 프로그램이 실행 중인지 알려 준다.
    public var isAppRunning: @Sendable (String) -> Bool
    public var now: @Sendable () -> Date
    /// 스캔 결과 · 제거 계획을 들고 있는 시간
    public var scanLifetime: TimeInterval
    /// 미리보기 토큰이 살아 있는 시간
    public var tokenLifetime: TimeInterval
    /// 확인 창을 기다리는 시간(누르지 않으면 취소)
    public var confirmationTimeout: TimeInterval
    /// 사람이 확인 창에서 취소한 뒤 다음 확인 창을 띄우지 않는 시간(창을 연달아 띄우는 것을 막는다)
    public var cancelCooldown: TimeInterval

    public init(locations: UserLocations, cleaner: Cleaner, confirmer: Confirmer,
                isAppRunning: @escaping @Sendable (String) -> Bool = RunningApps.isRunning(appPath:),
                now: @escaping @Sendable () -> Date = { Date() },
                scanLifetime: TimeInterval = 30 * 60, tokenLifetime: TimeInterval = 5 * 60,
                confirmationTimeout: TimeInterval = 40, cancelCooldown: TimeInterval = 10,
                simctl: (any Simctl)? = nil) {
        self.locations = locations
        self.cleaner = cleaner
        self.simctl = simctl
        self.confirmer = confirmer
        self.isAppRunning = isAppRunning
        self.now = now
        self.scanLifetime = scanLifetime
        self.tokenLifetime = tokenLifetime
        self.confirmationTimeout = confirmationTimeout
        self.cancelCooldown = cancelCooldown
    }

    /// 실제 사용자 환경: 실제 홈, 시스템 휴지통, macOS 확인 창.
    public static func live() -> MCPEnvironment {
        let locations = UserLocations.current
        let cleaner = Cleaner(locations: locations)
        cleaner.appLeftovers = .live()
        return MCPEnvironment(locations: locations, cleaner: cleaner, confirmer: DialogConfirmer())
    }
}

/// 서버 정보
public enum ServerInfo {
    public static let name = AppIdentity.mcpServerName
    public static let title = AppIdentity.displayName
    /// 앱 번들에 넣을 때 VERSION 파일과 맞춘다.
    public static let version = "0.2.0"
}

/// 같은 사용자의 프로세스 실행 파일 경로로 실행 중인 앱을 찾는다(AppKit 없이).
public enum RunningApps {
    /// 지금 보이는 프로세스들의 실행 파일 경로
    public static func executablePaths() -> [String] {
        let estimate = proc_listallpids(nil, 0)
        guard estimate > 0 else { return [] }
        var pids = [pid_t](repeating: 0, count: Int(estimate) + 256)
        let count = proc_listallpids(&pids, Int32(pids.count * MemoryLayout<pid_t>.size))
        guard count > 0 else { return [] }
        var buffer = [CChar](repeating: 0, count: 4 * Int(MAXPATHLEN))
        var paths: [String] = []
        for pid in pids.prefix(Int(count)) where pid > 0 {
            let n = proc_pidpath(pid, &buffer, UInt32(buffer.count))
            if n > 0 { paths.append(String(cString: buffer)) }
        }
        return paths
    }

    /// 앱 번들 안의 프로그램(본체 · 도우미)이 하나라도 실행 중이면 true
    public static func isRunning(appPath: String, among paths: [String]) -> Bool {
        let candidates = [appPath, PathGuard.unlinkedRealPath(appPath) ?? appPath, realPath(appPath) ?? appPath]
        let prefixes = Set(candidates.map { $0.hasSuffix("/") ? $0 : $0 + "/" }.map { $0.lowercased() })
        return paths.contains { path in prefixes.contains { path.lowercased().hasPrefix($0) } }
    }

    @Sendable public static func isRunning(appPath: String) -> Bool {
        isRunning(appPath: appPath, among: executablePaths())
    }

    static func realPath(_ path: String) -> String? {
        guard let resolved = realpath(path, nil) else { return nil }
        defer { free(resolved) }
        return String(cString: resolved)
    }
}

/// 휴지통 대신 폴더로 옮기는 휴지통(가짜 홈 시험용). 실제 휴지통을 건드리지 않는다.
public struct FolderTrasher: Trasher {
    public let folder: URL
    public init(folder: URL) { self.folder = folder }

    public func moveToTrash(_ url: URL) throws {
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        var dest = folder.appendingPathComponent(url.lastPathComponent)
        if FileManager.default.fileExists(atPath: dest.path) {
            dest = folder.appendingPathComponent("\(UUID().uuidString.prefix(8))-\(url.lastPathComponent)")
        }
        try FileManager.default.moveItem(at: url, to: dest)
    }
}
