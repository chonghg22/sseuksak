import Foundation
import SweeplyCore

/// 우리 MCP 서버를 붙일 수 있는 AI 앱
public enum AIClient: String, CaseIterable, Sendable, Identifiable {
    case claudeDesktop
    case claudeCode
    case cursor

    public var id: String { rawValue }

    public var name: String {
        switch self {
        case .claudeDesktop: return "Claude Desktop"
        case .claudeCode: return "Claude Code"
        case .cursor: return "Cursor"
        }
    }

    /// macOS 번들 ID(설치 여부 확인용). Claude Code는 명령줄 프로그램이라 없다.
    public var bundleIdentifier: String? {
        switch self {
        case .claudeDesktop: return "com.anthropic.claudefordesktop"
        case .claudeCode: return nil
        case .cursor: return "com.todesktop.230313mzl4w4u92"
        }
    }
}

/// `~/.local/bin/<도우미 이름>` 링크(설정에 공백 없는 짧은 경로를 쓰려고 둔다)
public struct HelperLink: Sendable {
    public let linkURL: URL
    /// 링크가 가리킬 도우미(이 앱 번들 안)
    public let helperPath: String

    public init(home: URL, helperPath: String) {
        linkURL = home.appendingPathComponent(".local/bin/\(MCPConnector.helperName)")
        self.helperPath = helperPath
    }

    public enum State: Equatable, Sendable {
        /// 이 앱의 도우미를 가리킨다
        case ours
        /// 다른 위치의 우리 도우미를 가리킨다
        case otherInstall(String)
        /// 우리 것이 아닌 것이 있다(건드리지 않는다)
        case foreign
        case missing
    }

    public var state: State {
        let path = linkURL.path
        if let target = try? FileManager.default.destinationOfSymbolicLink(atPath: path) {
            let resolved = URL(fileURLWithPath: target, relativeTo: linkURL.deletingLastPathComponent()).standardizedFileURL.path
            if resolved == URL(fileURLWithPath: helperPath).standardizedFileURL.path { return .ours }
            if MCPConnector.isHelperBundlePath(resolved) { return .otherInstall(resolved) }
            return .foreign
        }
        var st = stat()
        return lstat(path, &st) == 0 ? .foreign : .missing
    }

    /// 링크를 만든다(없을 때, 또는 다른 위치의 우리 도우미를 가리킬 때만). 만들었으면 true.
    @discardableResult
    public func ensure() throws -> Bool {
        let fm = FileManager.default
        switch state {
        case .ours: return false
        case .foreign: throw LinkError.foreign
        case .otherInstall: try fm.removeItem(at: linkURL)
        case .missing: break
        }
        try fm.createDirectory(at: linkURL.deletingLastPathComponent(), withIntermediateDirectories: true)
        try fm.createSymbolicLink(atPath: linkURL.path, withDestinationPath: helperPath)
        return true
    }

    public enum LinkError: Error { case foreign }
}

/// AI 앱마다 연결 상태를 읽고, 버튼을 눌렀을 때 연결 · 해제한다. 화면과 떼어 시험할 수 있다.
public struct MCPConnector: Sendable {
    public static let serverName = AppIdentity.mcpServerName
    public static let helperName = AppIdentity.mcpHelperName

    public let home: URL
    public let link: HelperLink
    /// 앱 번들이 설치돼 있는지(설정 폴더가 없어도 앱이 있으면 설치된 것으로 본다)
    public let isAppInstalled: @Sendable (AIClient) -> Bool
    public let claudeCode: ClaudeCodeCLI
    public let now: @Sendable () -> Date

    public init(home: URL, helperPath: String,
                isAppInstalled: @escaping @Sendable (AIClient) -> Bool = { _ in false },
                claudeCandidates: [String]? = nil, runner: CommandRunner = ProcessRunner(),
                now: @escaping @Sendable () -> Date = { Date() }) {
        self.home = home
        link = HelperLink(home: home, helperPath: helperPath)
        self.isAppInstalled = isAppInstalled
        let link = self.link
        claudeCode = ClaudeCodeCLI(home: home, candidates: claudeCandidates, serverName: MCPConnector.serverName,
                                   isOurs: { MCPConnector.isOurs($0, link: link) }, legacy: MCPConnector.legacyEntries,
                                   runner: runner)
        self.now = now
    }

    // MARK: 우리 항목인지

    /// 우리 앱 번들 안의 도우미 경로인지(이름을 주지 않으면 지금 이름)
    public static func isHelperBundlePath(_ path: String, helperName: String = helperName) -> Bool {
        path.hasSuffix(".app/Contents/MacOS/\(helperName)")
    }

    /// 항목의 명령이 우리 도우미(링크 또는 앱 안)를 가리키면 우리 것
    public static func isOurs(_ entry: OrderedJSON, link: HelperLink) -> Bool {
        if let command = entry["command"]?.stringValue, command == link.linkURL.path || command == link.helperPath { return true }
        return isOurs(entry, helperName: helperName)
    }

    /// 항목의 명령이 이 이름의 도우미(`~/.local/bin`의 링크 또는 앱 번들 안)를 가리키는지
    static func isOurs(_ entry: OrderedJSON, helperName: String) -> Bool {
        guard let command = entry["command"]?.stringValue, (command as NSString).lastPathComponent == helperName else { return false }
        if isHelperBundlePath(command, helperName: helperName) { return true }
        if command.hasSuffix("/.local/bin/\(helperName)") { return true }
        if let real = MCPConfigFile.realPath(command), isHelperBundlePath(real, helperName: helperName) { return true }
        return false
    }

    public func isOurs(_ entry: OrderedJSON) -> Bool { MCPConnector.isOurs(entry, link: link) }

    // MARK: 예전 이름(0.1.x 쓱싹)

    /// 예전 이름으로 넣은 우리 항목: 예전 서버 이름이고, 명령이 예전 도우미를 가리키는 것
    public static let legacyEntries: [MCPConfigFile.LegacyEntry] = AppIdentity.legacy.map { old in
        MCPConfigFile.LegacyEntry(name: old.mcpServerName, isOurs: { MCPConnector.isOurs($0, helperName: old.mcpHelperName) })
    }

    /// 예전 이름의 도우미 링크(`~/.local/bin/sseuksak-mcp` 등)
    public var legacyLinkURLs: [URL] {
        AppIdentity.legacy.map { home.appendingPathComponent(".local/bin/\($0.mcpHelperName)") }
    }

    /// 예전 링크가 우리 것인지: 링크이고, 예전 · 지금 이름의 앱 번들 안 도우미를 가리킨다(가리키는 곳이 없어도).
    static func isOurLegacyLink(_ url: URL) -> Bool {
        guard let target = try? FileManager.default.destinationOfSymbolicLink(atPath: url.path) else { return false }
        let names = [helperName] + AppIdentity.legacy.map(\.mcpHelperName)
        return names.contains { isHelperBundlePath(target, helperName: $0) }
    }

    /// 어느 AI 앱에도 예전 이름의 항목이 남지 않았으면 예전 링크를 지운다. 지운 링크 이름들.
    /// 읽을 수 없는 설정이 있으면 남은 항목이 있을 수 있으므로 지우지 않는다.
    func removeLegacyLinksIfUnused() -> [String] {
        let links = legacyLinkURLs.filter { MCPConnector.isOurLegacyLink($0) }
        guard !links.isEmpty else { return [] }
        for client in AIClient.allCases {
            switch client {
            case .claudeCode:
                switch claudeCode.status() {
                case .legacy, .unreadable: return []
                default: break
                }
            case .claudeDesktop, .cursor:
                switch file(client).status() {
                case .legacy, .unreadable: return []
                default: break
                }
            }
        }
        return links.compactMap { url in
            (try? FileManager.default.removeItem(at: url)) != nil ? "~/.local/bin/\(url.lastPathComponent)" : nil
        }
    }

    // MARK: 설정 위치 · 항목

    public func configURL(_ client: AIClient) -> URL {
        switch client {
        case .claudeDesktop: return home.appendingPathComponent("Library/Application Support/Claude/claude_desktop_config.json")
        case .claudeCode: return claudeCode.configURL
        case .cursor: return home.appendingPathComponent(".cursor/mcp.json")
        }
    }

    /// 설정 파일 위치를 사람에게 보여 주는 글(`~/…`)
    public func configDisplay(_ client: AIClient) -> String {
        let path = configURL(client).path
        return path.hasPrefix(home.path + "/") ? "~" + path.dropFirst(home.path.count) : path
    }

    /// 설정에 넣을 명령: 링크가 이 앱을 가리키면 링크(한글 · 공백 없는 경로), 아니면 앱 안의 도우미
    public var commandPath: String { link.state == .ours ? link.linkURL.path : link.helperPath }

    public func entry(_ client: AIClient, command: String) -> OrderedJSON {
        switch client {
        case .cursor:
            // Cursor 문서: stdio 서버는 type · command(필수) · args
            return .object([("type", .string("stdio")), ("command", .string(command)), ("args", .array([]))])
        default:
            return .object([("command", .string(command)), ("args", .array([]))])
        }
    }

    func file(_ client: AIClient) -> MCPConfigFile {
        MCPConfigFile(url: configURL(client), serverName: MCPConnector.serverName, isOurs: { MCPConnector.isOurs($0, link: link) },
                      legacy: MCPConnector.legacyEntries, now: now)
    }

    // MARK: 상태

    public enum State: Equatable, Sendable {
        case notInstalled
        case notConnected
        case connected
        /// 같은 이름의 항목이 다른 것을 가리킨다
        case otherEntry(String)
        /// 예전 이름(그 이름)으로 연결돼 있다. '연결'을 누르면 새 이름으로 바꾼다.
        case legacy(String)
        /// 설정 파일을 읽을 수 없다
        case unreadable(String)
    }

    public struct Status: Equatable, Sendable {
        public var state: State
        /// 버튼으로 연결할 수 있는지(Claude Code는 claude 명령을 찾아야 한다)
        public var canConnect: Bool
        /// 덧붙일 설명(예: claude 명령을 찾지 못함)
        public var note: String?
    }

    /// 지금 상태. 설정 파일을 읽기만 한다.
    public func status(_ client: AIClient) -> Status {
        switch client {
        case .claudeCode:
            guard claudeCode.isInstalled else { return Status(state: .notInstalled, canConnect: false, note: nil) }
            let found = claudeCode.executable != nil
            return Status(state: MCPConnector.state(claudeCode.status()), canConnect: found,
                          note: found ? nil : "claude 명령을 찾지 못했어요. 아래 '직접 설정하기'의 명령을 터미널에서 실행하세요.")
        case .claudeDesktop, .cursor:
            let folder = configURL(client).deletingLastPathComponent()
            var isDir: ObjCBool = false
            let installed = isAppInstalled(client) || (FileManager.default.fileExists(atPath: folder.path, isDirectory: &isDir) && isDir.boolValue)
            guard installed else { return Status(state: .notInstalled, canConnect: false, note: nil) }
            let state = MCPConnector.state(file(client).status())
            if case .unreadable = state {
                return Status(state: state, canConnect: false, note: "설정 파일을 고쳐 JSON으로 읽히게 하거나 '직접 설정하기'로 넣으세요.")
            }
            return Status(state: state, canConnect: true, note: nil)
        }
    }

    static func state(_ status: MCPConfigFile.Status) -> State {
        switch status {
        case .missing, .notConnected: return .notConnected
        case .connected: return .connected
        case .otherEntry(let what): return .otherEntry(what)
        case .legacy(let name): return .legacy(name)
        case .unreadable(let why): return .unreadable(why)
        }
    }

    // MARK: 연결 · 해제(버튼을 눌렀을 때만)

    public struct Outcome: Equatable, Sendable {
        public var ok: Bool
        /// 무엇을 했는지 한 줄(백업 파일 이름 포함)
        public var message: String
        /// 같은 이름의 다른 항목이 있어 묻는 중이면 그 항목(덮어쓰기 전에 알린다)
        public var conflict: String?
        /// 앱을 다시 켜야 적용된다
        public var needsRestart: Bool

        public init(ok: Bool, message: String, conflict: String? = nil, needsRestart: Bool = false) {
            self.ok = ok
            self.message = message
            self.conflict = conflict
            self.needsRestart = needsRestart
        }
    }

    /// 연결한다. 도우미 링크가 없으면 먼저 만든다. 같은 이름의 다른 항목은 `replaceOther`일 때만 바꾼다.
    public func connect(_ client: AIClient, replaceOther: Bool = false) -> Outcome {
        var notes: [String] = []
        do {
            if try link.ensure() { notes.append("~/.local/bin/\(MCPConnector.helperName) 링크를 만들었어요") }
        } catch {
            notes.append("~/.local/bin/\(MCPConnector.helperName)에 다른 파일이 있어 앱 안의 도우미 경로로 넣었어요")
        }
        let command = commandPath
        switch client {
        case .claudeCode:
            switch claudeCode.connect(command: command, replaceOther: replaceOther) {
            case .success(let text):
                return Outcome(ok: true, message: (notes + [text] + legacyLinkNotes()).joined(separator: " · "), conflict: nil,
                               needsRestart: false)
            case .failure(.otherEntry(let what)):
                return Outcome(ok: false, message: "이미 '\(what)'을(를) 가리키는 \(MCPConnector.serverName) 항목이 있어요.", conflict: what, needsRestart: false)
            case .failure(let failure):
                return Outcome(ok: false, message: failure.description + " '직접 설정하기'의 명령을 쓰세요.", conflict: nil, needsRestart: false)
            }
        case .claudeDesktop, .cursor:
            let name = configURL(client).lastPathComponent
            switch file(client).connect(entry: entry(client, command: command), replaceOther: replaceOther) {
            case .success(let change):
                guard change.wrote else {
                    return Outcome(ok: true, message: (notes + ["이미 연결돼 있어요"]).joined(separator: " · "), conflict: nil,
                                   needsRestart: false)
                }
                var text = change.createdFile ? "\(name)을(를) 새로 만들어 넣었어요" : "\(name)에 넣었어요"
                if let replaced = change.replaced { text += "('\(replaced)' 대신)" }
                if !change.removedLegacy.isEmpty { text += "(예전 이름 \(change.removedLegacy.joined(separator: ", ")) 항목을 바꿔서)" }
                if let backup = change.backupName { text += " · 백업: \(backup)" }
                return Outcome(ok: true, message: (notes + [text] + legacyLinkNotes()).joined(separator: " · "), conflict: nil,
                               needsRestart: true)
            case .failure(.otherEntry(let what)):
                return Outcome(ok: false, message: "이미 '\(what)'을(를) 가리키는 \(MCPConnector.serverName) 항목이 있어요.", conflict: what, needsRestart: false)
            case .failure(let failure):
                return Outcome(ok: false, message: failure.description + " '직접 설정하기'로 넣을 수 있어요.", conflict: nil, needsRestart: false)
            }
        }
    }

    /// 예전 링크를 지웠으면 그 설명
    private func legacyLinkNotes() -> [String] {
        let removed = removeLegacyLinksIfUnused()
        return removed.isEmpty ? [] : ["예전 링크 \(removed.joined(separator: ", "))을(를) 지웠어요"]
    }

    /// 우리 항목만 뺀다(그 항목의 명령이 우리 도우미를 가리킬 때만). 예전 이름의 우리 항목도 함께 뺀다.
    public func disconnect(_ client: AIClient) -> Outcome {
        switch client {
        case .claudeCode:
            switch claudeCode.disconnect() {
            case .success(let text):
                return Outcome(ok: true, message: ([text] + legacyLinkNotes()).joined(separator: " · "), conflict: nil, needsRestart: false)
            case .failure(let failure): return Outcome(ok: false, message: failure.description, conflict: nil, needsRestart: false)
            }
        case .claudeDesktop, .cursor:
            let name = configURL(client).lastPathComponent
            switch file(client).disconnect() {
            case .success(let change):
                guard change.wrote else { return Outcome(ok: true, message: "연결돼 있지 않아요", conflict: nil, needsRestart: false) }
                var text = "\(name)에서 뺐어요"
                if !change.removedLegacy.isEmpty { text += "(예전 이름 \(change.removedLegacy.joined(separator: ", ")) 포함)" }
                if let backup = change.backupName { text += " · 백업: \(backup)" }
                return Outcome(ok: true, message: ([text] + legacyLinkNotes()).joined(separator: " · "), conflict: nil, needsRestart: true)
            case .failure(let failure):
                return Outcome(ok: false, message: failure.description, conflict: nil, needsRestart: false)
            }
        }
    }
}
