import Foundation
import SweeplyCore

/// `{"mcpServers": {"이름": {...}}}` 모양의 설정 파일(Claude Desktop · Cursor)에 서버 항목 하나를 넣고 빼는 일.
///
/// 남의 앱 설정이므로 조심한다.
/// - 사용자가 버튼을 눌렀을 때만 쓴다(`status`는 읽기만 한다).
/// - 쓰기 전에 같은 폴더에 백업을 남기고, 임시 파일에 쓴 뒤 바꿔치기한다(중간에 끊겨도 원본이 깨지지 않는다).
/// - 다른 키 · 다른 서버 항목 · 키 순서 · 숫자 표기 · 파일 권한을 지킨다. 설정 파일이 심볼릭 링크면 링크는 두고 가리키는 파일을 고친다.
/// - 없는 파일은 새로 만들고 빈 파일은 채운다. JSON으로 읽히지 않으면 손대지 않는다.
public struct MCPConfigFile: Sendable {
    public let url: URL
    public let serverName: String
    /// 이 항목이 우리 것(우리 도우미를 가리킴)인지
    public let isOurs: @Sendable (OrderedJSON) -> Bool
    /// 예전 이름으로 넣은 우리 항목. 연결하면 새 이름으로 옮기고, 해제하면 함께 뺀다.
    public let legacy: [LegacyEntry]
    public let now: @Sendable () -> Date

    public init(url: URL, serverName: String, isOurs: @escaping @Sendable (OrderedJSON) -> Bool,
                legacy: [LegacyEntry] = [], now: @escaping @Sendable () -> Date = { Date() }) {
        self.url = url
        self.serverName = serverName
        self.isOurs = isOurs
        self.legacy = legacy
        self.now = now
    }

    /// 예전 이름과 그 이름의 항목이 우리 것인지 가리는 방법
    public struct LegacyEntry: Sendable {
        public let name: String
        public let isOurs: @Sendable (OrderedJSON) -> Bool
        public init(name: String, isOurs: @escaping @Sendable (OrderedJSON) -> Bool) {
            self.name = name
            self.isOurs = isOurs
        }
    }

    public enum Status: Equatable, Sendable {
        /// 파일이 없다
        case missing
        /// 우리 항목이 없다
        case notConnected
        /// 우리 항목이 있다
        case connected
        /// 같은 이름의 항목이 다른 것을 가리킨다
        case otherEntry(String)
        /// 예전 이름으로 넣은 우리 항목이 있다(그 이름). 새 이름 항목이 있어도 이것을 먼저 알린다.
        case legacy(String)
        /// JSON으로 읽을 수 없거나 모양이 다르다
        case unreadable(String)
    }

    public enum Failure: Error, Equatable, Sendable, CustomStringConvertible {
        case unreadable(String)
        /// 같은 이름의 항목이 다른 것을 가리켜 덮어쓰지 않았다(`replaceOther: true`로 다시 부른다)
        case otherEntry(String)
        /// 지우려는 항목이 우리 것이 아니다
        case notOurs(String)
        case writeFailed(String)

        public var description: String {
            switch self {
            case .unreadable(let why): return "설정 파일을 JSON으로 읽을 수 없어 손대지 않았어요(\(why))."
            case .otherEntry(let what): return "이미 '\(what)'을(를) 가리키는 항목이 있어요."
            case .notOurs(let what): return "'\(what)'을(를) 가리키는 항목이라 지우지 않았어요."
            case .writeFailed(let why): return "설정 파일을 쓰지 못했어요(\(why))."
            }
        }
    }

    public struct Change: Equatable, Sendable {
        /// 바뀐 것이 없으면 false(이미 연결됨 · 이미 없음)
        public var wrote: Bool
        /// 만든 백업 파일 이름(새로 만든 파일이면 nil)
        public var backupName: String?
        /// 새로 만든 파일인지
        public var createdFile: Bool
        /// 덮어쓴 예전 항목의 요약
        public var replaced: String?
        /// 함께 뺀 예전 이름의 우리 항목
        public var removedLegacy: [String] = []
    }

    // MARK: 읽기

    /// 지금 상태(읽기만 한다)
    public func status() -> Status {
        switch read() {
        case .failure(let failure):
            if case .unreadable(let why) = failure { return .unreadable(why) }
            return .unreadable(failure.description)
        case .success(nil): return .missing
        case .success(let root?):
            if let name = legacyNames(in: root).first { return .legacy(name) }
            guard let entry = root["mcpServers"]?[serverName] else { return .notConnected }
            return isOurs(entry) ? .connected : .otherEntry(MCPConfigFile.summary(entry))
        }
    }

    /// 들어 있는 예전 이름의 우리 항목들(다른 것을 가리키는 같은 이름 항목은 빼고)
    func legacyNames(in root: OrderedJSON) -> [String] {
        legacy.compactMap { old in
            guard old.name != serverName, let entry = root["mcpServers"]?[old.name], old.isOurs(entry) else { return nil }
            return old.name
        }
    }

    /// 항목의 요약(명령 · 주소)
    public static func summary(_ entry: OrderedJSON) -> String {
        if let command = entry["command"]?.stringValue { return command }
        if let url = entry["url"]?.stringValue { return url }
        return "알 수 없는 설정"
    }

    /// 파일 내용(없으면 nil). 빈 파일은 빈 객체로 본다.
    func read() -> Result<OrderedJSON?, Failure> {
        let fm = FileManager.default
        var st = stat()
        guard lstat(url.path, &st) == 0 else { return .success(nil) }
        if (st.st_mode & S_IFMT) == S_IFLNK, MCPConfigFile.realPath(url.path) == nil {
            return .failure(.unreadable("설정 파일이 가리키는 곳이 없는 링크"))
        }
        guard let data = fm.contents(atPath: url.path) else { return .failure(.unreadable("읽기 권한 없음")) }
        guard let text = String(data: data, encoding: .utf8) else { return .failure(.unreadable("UTF-8 글이 아님")) }
        if text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { return .success(.object([])) }
        let root: OrderedJSON
        do { root = try OrderedJSON.parse(text) } catch { return .failure(.unreadable("\(error)")) }
        guard root.isObject else { return .failure(.unreadable("맨 바깥이 객체({ })가 아님")) }
        if let servers = root["mcpServers"], !servers.isObject {
            return .failure(.unreadable("mcpServers가 객체가 아님"))
        }
        return .success(root)
    }

    // MARK: 쓰기

    /// 항목을 넣는다. 같은 이름의 다른 항목이 있으면 `replaceOther`가 true일 때만 바꾼다.
    public func connect(entry: OrderedJSON, replaceOther: Bool = false) -> Result<Change, Failure> {
        let root: OrderedJSON
        var created = false
        switch read() {
        case .failure(let failure): return .failure(failure)
        case .success(nil):
            root = .object([])
            created = true
        case .success(let existing?): root = existing
        }
        var replaced: String?
        let oldNames = legacyNames(in: root)
        if let current = root["mcpServers"]?[serverName] {
            if oldNames.isEmpty, current == entry || isOurs(current) && current["command"] == entry["command"] {
                return .success(Change(wrote: false, backupName: nil, createdFile: false, replaced: nil))
            }
            if !isOurs(current) {
                guard replaceOther else { return .failure(.otherEntry(MCPConfigFile.summary(current))) }
                replaced = MCPConfigFile.summary(current)
            }
        }
        // 예전 이름의 우리 항목은 빼고 새 이름으로 넣는다(한 번에 쓴다: 백업도 하나)
        var servers = root["mcpServers"] ?? .object([])
        for name in oldNames { servers = servers.removing(name) }
        servers = servers.setting(serverName, entry)
        let updated = root.setting("mcpServers", servers)
        return write(updated, created: created).map {
            Change(wrote: true, backupName: $0, createdFile: created, replaced: replaced, removedLegacy: oldNames)
        }
    }

    /// 우리 항목만 뺀다. 다른 것을 가리키는 같은 이름의 항목은 지우지 않는다.
    public func disconnect() -> Result<Change, Failure> {
        let root: OrderedJSON
        switch read() {
        case .failure(let failure): return .failure(failure)
        case .success(nil): return .success(Change(wrote: false, backupName: nil, createdFile: false, replaced: nil))
        case .success(let existing?): root = existing
        }
        guard var servers = root["mcpServers"] else {
            return .success(Change(wrote: false, backupName: nil, createdFile: false, replaced: nil))
        }
        // 예전 이름의 우리 항목도 함께 뺀다
        let oldNames = legacyNames(in: root)
        for name in oldNames { servers = servers.removing(name) }
        var removedCurrent = false
        if let current = servers[serverName] {
            if isOurs(current) {
                servers = servers.removing(serverName)
                removedCurrent = true
            } else if oldNames.isEmpty {
                return .failure(.notOurs(MCPConfigFile.summary(current)))
            }
        }
        guard removedCurrent || !oldNames.isEmpty else {
            return .success(Change(wrote: false, backupName: nil, createdFile: false, replaced: nil))
        }
        let updated = root.setting("mcpServers", servers)
        return write(updated, created: false).map {
            Change(wrote: true, backupName: $0, createdFile: false, replaced: nil, removedLegacy: oldNames)
        }
    }

    /// 백업을 남기고 임시 파일에 쓴 뒤 바꿔치기한다. 만든 백업 파일 이름을 돌려준다.
    private func write(_ root: OrderedJSON, created: Bool) -> Result<String?, Failure> {
        let fm = FileManager.default
        // 링크면 가리키는 파일을 고친다(링크는 그대로)
        let target: URL
        if created {
            target = url
            do { try fm.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true) } catch {
                return .failure(.writeFailed("폴더를 만들 수 없음"))
            }
        } else {
            guard let real = MCPConfigFile.realPath(url.path) else { return .failure(.writeFailed("파일을 찾을 수 없음")) }
            target = URL(fileURLWithPath: real)
        }
        var mode: mode_t = 0o644
        var st = stat()
        if !created, stat(target.path, &st) == 0 { mode = st.st_mode & 0o7777 }

        // 1. 백업(설정 파일이 놓인 폴더에)
        var backupName: String?
        if !created {
            let stamp = MCPConfigFile.stampFormatter.string(from: now())
            var name = "\(url.lastPathComponent).\(AppIdentity.slug)-backup-\(stamp)"
            var n = 2
            while fm.fileExists(atPath: url.deletingLastPathComponent().appendingPathComponent(name).path) {
                name = "\(url.lastPathComponent).\(AppIdentity.slug)-backup-\(stamp)-\(n)"
                n += 1
            }
            do {
                try fm.copyItem(at: target, to: url.deletingLastPathComponent().appendingPathComponent(name))
            } catch {
                return .failure(.writeFailed("백업을 만들 수 없음: \(error.localizedDescription)"))
            }
            backupName = name
        }

        // 2. 같은 폴더의 임시 파일에 쓰고 3. 바꿔치기
        let tmp = target.deletingLastPathComponent().appendingPathComponent(".\(target.lastPathComponent).\(AppIdentity.slug)-\(UUID().uuidString).tmp")
        let data = Array(root.pretty.utf8)
        let fd = open(tmp.path, O_WRONLY | O_CREAT | O_EXCL, mode)
        guard fd >= 0 else { return .failure(.writeFailed("임시 파일을 만들 수 없음")) }
        var ok = true
        var offset = 0
        while offset < data.count {
            let n = data[offset...].withUnsafeBytes { Darwin.write(fd, $0.baseAddress, $0.count) }
            if n > 0 { offset += n } else if n < 0, errno == EINTR { continue } else { ok = false; break }
        }
        if ok { ok = fsync(fd) == 0 }
        if ok { ok = fchmod(fd, mode) == 0 }
        close(fd)
        guard ok, rename(tmp.path, target.path) == 0 else {
            unlink(tmp.path)
            return .failure(.writeFailed("쓰기 실패"))
        }
        return .success(backupName)
    }

    static let stampFormatter: DateFormatter = {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.dateFormat = "yyyyMMdd-HHmmss"
        return f
    }()

    static func realPath(_ path: String) -> String? {
        guard let resolved = realpath(path, nil) else { return nil }
        defer { free(resolved) }
        return String(cString: resolved)
    }
}
