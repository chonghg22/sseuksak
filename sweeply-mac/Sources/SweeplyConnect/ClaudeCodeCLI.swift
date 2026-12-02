import Foundation

/// 명령을 실행한다. 실제는 `ProcessRunner`, 시험은 가짜를 넣을 수 있다.
public protocol CommandRunner: Sendable {
    func run(_ executable: String, _ arguments: [String], environment: [String: String], timeout: TimeInterval) -> CommandResult
}

public struct CommandResult: Equatable, Sendable {
    public var status: Int32
    public var output: String
    public var error: String
    public init(status: Int32, output: String, error: String) {
        self.status = status
        self.output = output
        self.error = error
    }
}

public struct ProcessRunner: CommandRunner {
    public init() {}

    public func run(_ executable: String, _ arguments: [String], environment: [String: String], timeout: TimeInterval) -> CommandResult {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: executable)
        process.arguments = arguments
        process.environment = environment
        process.standardInput = FileHandle.nullDevice
        let out = Pipe()
        let err = Pipe()
        process.standardOutput = out
        process.standardError = err
        let done = DispatchSemaphore(value: 0)
        process.terminationHandler = { _ in done.signal() }
        do { try process.run() } catch {
            return CommandResult(status: -1, output: "", error: error.localizedDescription)
        }
        // 출력은 따로 읽어 둔다(파이프가 차서 멈추지 않게)
        let outBox = DataBox(), errBox = DataBox()
        let group = DispatchGroup()
        for (pipe, box) in [(out, outBox), (err, errBox)] {
            group.enter()
            DispatchQueue.global().async {
                box.data = pipe.fileHandleForReading.readDataToEndOfFile()
                group.leave()
            }
        }
        if done.wait(timeout: .now() + timeout) == .timedOut {
            process.terminate()
            _ = done.wait(timeout: .now() + 3)
            return CommandResult(status: -2, output: "", error: "시간 초과(\(Int(timeout))초)")
        }
        _ = group.wait(timeout: .now() + 3)
        return CommandResult(status: process.terminationStatus,
                             output: String(data: outBox.data, encoding: .utf8) ?? "",
                             error: String(data: errBox.data, encoding: .utf8) ?? "")
    }

    final class DataBox: @unchecked Sendable { var data = Data() }
}

/// Claude Code: `claude` 명령으로 등록 · 해제한다(설정 파일을 직접 고치지 않는다).
///
/// GUI 앱은 셸의 PATH를 물려받지 않으므로 흔한 설치 위치를 직접 찾는다.
/// 상태는 사용자 범위 설정(`~/.claude.json`의 `mcpServers`)을 읽어 판단한다(읽기만).
public struct ClaudeCodeCLI: Sendable {
    public let home: URL
    /// `claude`를 찾을 경로(앞에서부터)
    public let candidates: [String]
    public let serverName: String
    public let isOurs: @Sendable (OrderedJSON) -> Bool
    /// 예전 이름으로 넣은 우리 항목(연결하면 새 이름으로 옮기고, 해제하면 함께 뺀다)
    public let legacy: [MCPConfigFile.LegacyEntry]
    public let runner: CommandRunner

    public init(home: URL, candidates: [String]? = nil, serverName: String,
                isOurs: @escaping @Sendable (OrderedJSON) -> Bool, legacy: [MCPConfigFile.LegacyEntry] = [],
                runner: CommandRunner = ProcessRunner()) {
        self.home = home
        self.candidates = candidates ?? ClaudeCodeCLI.defaultCandidates(home: home)
        self.serverName = serverName
        self.isOurs = isOurs
        self.legacy = legacy
        self.runner = runner
    }

    /// 공식 설치 방법별 위치: 기본 설치 프로그램(~/.local/bin), Homebrew(/opt/homebrew · /usr/local), npm 전역 설치,
    /// 예전 로컬 설치(~/.claude/local).
    public static func defaultCandidates(home: URL) -> [String] {
        let h = home.path
        return [
            "\(h)/.local/bin/claude",
            "/opt/homebrew/bin/claude",
            "/usr/local/bin/claude",
            "\(h)/.claude/local/claude",
            "\(h)/.npm-global/bin/claude",
            "\(h)/.volta/bin/claude",
            "\(h)/.bun/bin/claude",
        ]
    }

    /// 실행할 수 있는 `claude`
    public var executable: String? {
        candidates.first { FileManager.default.isExecutableFile(atPath: $0) }
    }

    /// 사용자 범위 설정 파일
    public var configURL: URL { home.appendingPathComponent(".claude.json") }

    public var isInstalled: Bool { executable != nil || FileManager.default.fileExists(atPath: configURL.path) }

    /// 지금 상태(읽기만). 예전 이름의 우리 항목이 있으면 `.legacy`
    public func status() -> MCPConfigFile.Status {
        MCPConfigFile(url: configURL, serverName: serverName, isOurs: isOurs, legacy: legacy).status()
    }

    /// 새 이름 항목만 본 상태(예전 이름은 보지 않는다)
    private func currentStatus() -> MCPConfigFile.Status {
        MCPConfigFile(url: configURL, serverName: serverName, isOurs: isOurs).status()
    }

    /// 들어 있는 예전 이름의 우리 항목들(읽기만)
    func legacyNames() -> [String] {
        let file = MCPConfigFile(url: configURL, serverName: serverName, isOurs: isOurs, legacy: legacy)
        guard case .success(let root?) = file.read() else { return [] }
        return file.legacyNames(in: root)
    }

    /// 예전 이름의 우리 항목을 `claude mcp remove`로 뺀다. 뺀 것이 있으면 한 줄 설명.
    private func removeLegacy(_ claude: String) -> Result<String?, Failure> {
        let names = legacyNames()
        guard !names.isEmpty else { return .success(nil) }
        for name in names {
            if case .failure(let f) = run(claude, ["mcp", "remove", name, "--scope", "user"]) { return .failure(f) }
        }
        return .success("예전 이름(\(names.joined(separator: ", "))) 항목을 뺐어요.")
    }

    public enum Failure: Error, Equatable, Sendable, CustomStringConvertible {
        case notFound
        case otherEntry(String)
        case notOurs(String)
        case commandFailed(String)

        public var description: String {
            switch self {
            case .notFound: return "claude 명령을 찾지 못했어요."
            case .otherEntry(let what): return "이미 '\(what)'을(를) 가리키는 항목이 있어요."
            case .notOurs(let what): return "'\(what)'을(를) 가리키는 항목이라 지우지 않았어요."
            case .commandFailed(let why): return "claude 명령이 실패했어요: \(why)"
            }
        }
    }

    /// `claude mcp add --scope user <이름> -- <명령>`. 같은 이름의 다른 항목이 있으면 `replaceOther`일 때만 먼저 지운다.
    public func connect(command: String, replaceOther: Bool = false) -> Result<String, Failure> {
        guard let claude = executable else { return .failure(.notFound) }
        var added = true
        switch currentStatus() {
        case .connected:
            let current = MCPConfigFile(url: configURL, serverName: serverName, isOurs: isOurs).readEntry()
            if current?["command"]?.stringValue == command {
                added = false
            } else {
                // 우리 항목이지만 경로가 다르다: 지우고 다시 넣는다
                if case .failure(let f) = run(claude, ["mcp", "remove", serverName, "--scope", "user"]) { return .failure(f) }
            }
        case .otherEntry(let what):
            guard replaceOther else { return .failure(.otherEntry(what)) }
            if case .failure(let f) = run(claude, ["mcp", "remove", serverName, "--scope", "user"]) { return .failure(f) }
        default: break
        }
        var lines: [String] = []
        if added {
            if case .failure(let f) = run(claude, ["mcp", "add", "--scope", "user", serverName, "--", command]) { return .failure(f) }
            lines.append("claude mcp add --scope user로 등록했어요.")
        }
        // 새 이름으로 넣은 뒤에 예전 이름을 뺀다(중간에 실패해도 연결이 끊기지 않게)
        switch removeLegacy(claude) {
        case .success(let text?): lines.append(text)
        case .success(nil): break
        case .failure(let f): return .failure(f)
        }
        return .success(lines.isEmpty ? "이미 연결돼 있어요." : lines.joined(separator: " "))
    }

    /// 우리 항목일 때만 `claude mcp remove <이름> --scope user`
    public func disconnect() -> Result<String, Failure> {
        let hasLegacy = !legacyNames().isEmpty
        var lines: [String] = []
        switch currentStatus() {
        case .connected:
            guard let claude = executable else { return .failure(.notFound) }
            if case .failure(let f) = run(claude, ["mcp", "remove", serverName, "--scope", "user"]) { return .failure(f) }
            lines.append("claude mcp remove로 뺐어요.")
        case .otherEntry(let what):
            if !hasLegacy { return .failure(.notOurs(what)) }
        default: break
        }
        if hasLegacy {
            guard let claude = executable else { return .failure(.notFound) }
            switch removeLegacy(claude) {
            case .success(let text?): lines.append(text)
            case .success(nil): break
            case .failure(let f): return .failure(f)
            }
        }
        return .success(lines.isEmpty ? "등록돼 있지 않아요." : lines.joined(separator: " "))
    }

    private func run(_ claude: String, _ arguments: [String]) -> Result<String, Failure> {
        // GUI 앱의 PATH에는 Homebrew 등이 없다. npm으로 설치한 claude는 node가 필요하므로 흔한 위치를 넣는다.
        let dir = (claude as NSString).deletingLastPathComponent
        let path = [dir, "\(home.path)/.local/bin", "/opt/homebrew/bin", "/usr/local/bin", "/usr/bin", "/bin", "/usr/sbin", "/sbin"]
        var environment: [String: String] = [
            "HOME": home.path,
            "PATH": path.joined(separator: ":"),
            "LANG": "en_US.UTF-8",
        ]
        let current = ProcessInfo.processInfo.environment
        for key in ["USER", "LOGNAME", "TMPDIR", "SHELL"] { environment[key] = current[key] }
        let result = runner.run(claude, arguments, environment: environment, timeout: 60)
        guard result.status == 0 else {
            let message = (result.error.isEmpty ? result.output : result.error).trimmingCharacters(in: .whitespacesAndNewlines)
            return .failure(.commandFailed(String(message.prefix(300)).isEmpty ? "종료 코드 \(result.status)" : String(message.prefix(300))))
        }
        return .success(result.output)
    }
}

extension MCPConfigFile {
    /// 지금 들어 있는 우리 이름의 항목(읽기만)
    func readEntry() -> OrderedJSON? {
        guard case .success(let root?) = read() else { return nil }
        return root["mcpServers"]?[serverName]
    }
}
