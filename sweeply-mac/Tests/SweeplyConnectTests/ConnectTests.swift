import Foundation
import Testing
@testable import SweeplyConnect

/// 시험마다 새로 만드는 가짜 홈 폴더
final class TempHome {
    let url: URL
    let helper: String

    init() throws {
        url = FileManager.default.temporaryDirectory
            .appendingPathComponent("sweeply-connect-test-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        // 앱 번들 안의 도우미를 흉내 낸다
        let macOS = url.appendingPathComponent("Applications/Sweeply.app/Contents/MacOS")
        try FileManager.default.createDirectory(at: macOS, withIntermediateDirectories: true)
        helper = macOS.appendingPathComponent("sweeply-mcp").path
        try "#!/bin/sh\n".write(toFile: helper, atomically: true, encoding: .utf8)
        chmod(helper, 0o755)
    }

    deinit { try? FileManager.default.removeItem(at: url) }

    func path(_ relative: String) -> URL { url.appendingPathComponent(relative) }

    func write(_ relative: String, _ text: String, mode: mode_t? = nil) throws {
        let file = path(relative)
        try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        try text.write(to: file, atomically: false, encoding: .utf8)
        if let mode { chmod(file.path, mode) }
    }

    func read(_ relative: String) throws -> String { try String(contentsOf: path(relative), encoding: .utf8) }

    func files(in relative: String) throws -> [String] {
        try FileManager.default.contentsOfDirectory(atPath: path(relative).path).sorted()
    }

    func connector(installed: Set<AIClient> = [.claudeDesktop, .cursor], claude: [String] = [],
                   runner: CommandRunner = ProcessRunner()) -> MCPConnector {
        MCPConnector(home: url, helperPath: helper, isAppInstalled: { installed.contains($0) },
                     claudeCandidates: claude, runner: runner,
                     now: { Date(timeIntervalSince1970: 1_800_000_000) })
    }
}

let desktopConfig = "Library/Application Support/Claude/claude_desktop_config.json"
let desktopFolder = "Library/Application Support/Claude"

@Suite("설정 파일 병합")
struct ConfigFileTests {
    @Test func 파일이_없으면_새로_만든다() throws {
        let h = try TempHome()
        let c = h.connector()
        #expect(c.status(.claudeDesktop).state == .notConnected)
        let outcome = c.connect(.claudeDesktop)
        #expect(outcome.ok)
        #expect(outcome.needsRestart)
        #expect(outcome.message.contains("새로 만들어"))
        let root = try OrderedJSON.parse(try h.read(desktopConfig))
        #expect(root["mcpServers"]?["sweeply"]?["command"]?.stringValue == h.path(".local/bin/sweeply-mcp").path)
        #expect(root["mcpServers"]?["sweeply"]?["args"] == .array([]))
        // 새 파일이면 백업이 없다
        #expect(try h.files(in: desktopFolder) == ["claude_desktop_config.json"])
        #expect(c.status(.claudeDesktop).state == .connected)
    }

    @Test func 도우미_링크를_먼저_만든다() throws {
        let h = try TempHome()
        let c = h.connector()
        #expect(c.link.state == .missing)
        let outcome = c.connect(.cursor)
        #expect(outcome.message.contains("링크를 만들었어요"))
        #expect(c.link.state == .ours)
        #expect(try FileManager.default.destinationOfSymbolicLink(atPath: h.path(".local/bin/sweeply-mcp").path) == h.helper)
    }

    @Test func 링크_자리에_다른_파일이_있으면_앱_안의_경로로() throws {
        let h = try TempHome()
        try h.write(".local/bin/sweeply-mcp", "someone else")
        let c = h.connector()
        #expect(c.link.state == .foreign)
        let outcome = c.connect(.claudeDesktop)
        #expect(outcome.ok)
        // 남의 파일은 그대로
        #expect(try h.read(".local/bin/sweeply-mcp") == "someone else")
        let root = try OrderedJSON.parse(try h.read(desktopConfig))
        #expect(root["mcpServers"]?["sweeply"]?["command"]?.stringValue == h.helper)
        #expect(c.status(.claudeDesktop).state == .connected)
    }

    @Test func 빈_파일은_채운다() throws {
        let h = try TempHome()
        try h.write(desktopConfig, "  \n")
        let c = h.connector()
        #expect(c.status(.claudeDesktop).state == .notConnected)
        let outcome = c.connect(.claudeDesktop)
        #expect(outcome.ok)
        #expect(outcome.message.contains("백업: claude_desktop_config.json.sweeply-backup-"))
        #expect(c.status(.claudeDesktop).state == .connected)
    }

    @Test func 깨진_JSON은_손대지_않는다() throws {
        let h = try TempHome()
        let broken = "{\n  \"mcpServers\": {\n    \"a\": {\"command\": \"x\"},\n  }\n}\n"
        try h.write(desktopConfig, broken)
        let c = h.connector()
        let status = c.status(.claudeDesktop)
        guard case .unreadable(let why) = status.state else { Issue.record("상태: \(status)"); return }
        #expect(why.contains("4번째 줄"))
        #expect(!status.canConnect)
        let outcome = c.connect(.claudeDesktop)
        #expect(!outcome.ok)
        #expect(outcome.message.contains("손대지 않았어요"))
        #expect(try h.read(desktopConfig) == broken)
        // 백업도 임시 파일도 남기지 않는다
        #expect(try h.files(in: desktopFolder) == ["claude_desktop_config.json"])
        // 해제도 마찬가지
        #expect(!c.disconnect(.claudeDesktop).ok)
        #expect(try h.read(desktopConfig) == broken)
    }

    @Test func 맨_바깥이_객체가_아니면_손대지_않는다() throws {
        let h = try TempHome()
        try h.write(desktopConfig, "[1, 2]\n")
        let c = h.connector()
        guard case .unreadable = c.status(.claudeDesktop).state else { Issue.record("읽혀 버림"); return }
        #expect(!c.connect(.claudeDesktop).ok)
        #expect(try h.read(desktopConfig) == "[1, 2]\n")
    }

    @Test func mcpServers가_객체가_아니면_손대지_않는다() throws {
        let h = try TempHome()
        try h.write(desktopConfig, "{\"mcpServers\": []}")
        let c = h.connector()
        guard case .unreadable = c.status(.claudeDesktop).state else { Issue.record("읽혀 버림"); return }
        #expect(!c.connect(.claudeDesktop).ok)
        #expect(try h.read(desktopConfig) == "{\"mcpServers\": []}")
    }

    @Test func 다른_서버와_키를_순서_그대로_지킨다() throws {
        let h = try TempHome()
        let original = """
        {
          "zeta": 1.50,
          "mcpServers": {
            "filesystem": {"command": "npx", "args": ["-y", "@modelcontextprotocol/server-filesystem", "/tmp"], "env": {"A": "1e3"}},
            "memory": {"command": "npx", "args": ["x"]}
          },
          "alpha": {"nested": [true, false, null, -0.0e+2, "한글 \\"따옴표\\" \\u00e9 😀"]}
        }
        """
        try h.write(desktopConfig, original)
        let c = h.connector()
        #expect(c.connect(.claudeDesktop).ok)
        let text = try h.read(desktopConfig)
        let root = try OrderedJSON.parse(text)
        let before = try OrderedJSON.parse(original)
        guard case .object(let pairs) = root, case .object(let servers) = try #require(root["mcpServers"]) else {
            Issue.record("모양이 다름"); return
        }
        #expect(pairs.map(\.key) == ["zeta", "mcpServers", "alpha"])
        #expect(servers.map(\.key) == ["filesystem", "memory", "sweeply"])
        #expect(root["zeta"] == .number("1.50"))
        #expect(root["alpha"] == before["alpha"])
        #expect(root["mcpServers"]?["filesystem"] == before["mcpServers"]?["filesystem"])
        #expect(root["mcpServers"]?["memory"] == before["mcpServers"]?["memory"])
        #expect(text.contains("-0.0e+2"))
    }

    @Test func 백업은_원본과_같고_권한을_지킨다() throws {
        let h = try TempHome()
        let original = "{\"mcpServers\": {\"memory\": {\"command\": \"npx\"}}}"
        try h.write(desktopConfig, original, mode: 0o600)
        let c = h.connector()
        let outcome = c.connect(.claudeDesktop)
        #expect(outcome.ok)
        let backup = "claude_desktop_config.json.sweeply-backup-\(MCPConfigFile.stampFormatter.string(from: Date(timeIntervalSince1970: 1_800_000_000)))"
        #expect(outcome.message.contains("백업: \(backup)"))
        #expect(try h.read("\(desktopFolder)/\(backup)") == original)
        var st = stat()
        #expect(stat(h.path(desktopConfig).path, &st) == 0)
        #expect(st.st_mode & 0o777 == 0o600)
        // 임시 파일이 남지 않는다
        #expect(try h.files(in: desktopFolder) == [backup, "claude_desktop_config.json"].sorted())
    }

    @Test func 같은_초에_두_번_써도_백업이_겹치지_않는다() throws {
        let h = try TempHome()
        try h.write(desktopConfig, "{}")
        let c = h.connector()
        #expect(c.connect(.claudeDesktop).ok)
        #expect(c.disconnect(.claudeDesktop).ok)
        let backups = try h.files(in: desktopFolder).filter { $0.contains("sweeply-backup") }
        #expect(backups.count == 2)
        #expect(backups.contains { $0.hasSuffix("-2") })
    }

    @Test func 이미_연결돼_있으면_쓰지_않는다() throws {
        let h = try TempHome()
        let c = h.connector()
        #expect(c.connect(.claudeDesktop).ok)
        let before = try h.read(desktopConfig)
        let outcome = c.connect(.claudeDesktop)
        #expect(outcome.ok)
        #expect(!outcome.needsRestart)
        #expect(outcome.message.contains("이미 연결돼 있어요"))
        #expect(try h.read(desktopConfig) == before)
        #expect(try h.files(in: desktopFolder) == ["claude_desktop_config.json"])
    }

    @Test func 예전_위치의_앱을_가리키면_우리_것으로_보고_바꾼다() throws {
        let h = try TempHome()
        try h.write(desktopConfig, """
        {"mcpServers": {"sweeply": {"command": "/Applications/Sweeply.app/Contents/MacOS/sweeply-mcp", "args": []}}}
        """)
        let c = h.connector()
        #expect(c.status(.claudeDesktop).state == .connected)
        let outcome = c.connect(.claudeDesktop)
        #expect(outcome.ok)
        #expect(outcome.conflict == nil)
        let root = try OrderedJSON.parse(try h.read(desktopConfig))
        #expect(root["mcpServers"]?["sweeply"]?["command"]?.stringValue == h.path(".local/bin/sweeply-mcp").path)
    }

    @Test func 다른_것을_가리키는_같은_이름은_묻고_나서_바꾼다() throws {
        let h = try TempHome()
        let original = "{\"mcpServers\": {\"sweeply\": {\"command\": \"/usr/local/bin/other-tool\"}}}"
        try h.write(desktopConfig, original)
        let c = h.connector()
        #expect(c.status(.claudeDesktop).state == .otherEntry("/usr/local/bin/other-tool"))
        let asked = c.connect(.claudeDesktop)
        #expect(!asked.ok)
        #expect(asked.conflict == "/usr/local/bin/other-tool")
        #expect(try h.read(desktopConfig) == original)
        // 해제는 남의 것이라 거부
        let refused = c.disconnect(.claudeDesktop)
        #expect(!refused.ok)
        #expect(try h.read(desktopConfig) == original)
        // 사용자가 바꾸기로 하면 백업 후 바꾼다
        let replaced = c.connect(.claudeDesktop, replaceOther: true)
        #expect(replaced.ok)
        #expect(replaced.message.contains("'/usr/local/bin/other-tool' 대신"))
        #expect(replaced.message.contains("백업:"))
        #expect(c.status(.claudeDesktop).state == .connected)
    }

    @Test func 링크된_설정은_링크를_두고_원본을_고친다() throws {
        let h = try TempHome()
        try h.write("dotfiles/claude.json", "{\"mcpServers\": {\"memory\": {\"command\": \"npx\"}}}", mode: 0o640)
        try FileManager.default.createDirectory(at: h.path(desktopFolder), withIntermediateDirectories: true)
        try FileManager.default.createSymbolicLink(atPath: h.path(desktopConfig).path,
                                                   withDestinationPath: h.path("dotfiles/claude.json").path)
        let c = h.connector()
        #expect(c.connect(.claudeDesktop).ok)
        // 링크는 그대로 링크
        let dest = try FileManager.default.destinationOfSymbolicLink(atPath: h.path(desktopConfig).path)
        #expect(dest == h.path("dotfiles/claude.json").path)
        let root = try OrderedJSON.parse(try h.read("dotfiles/claude.json"))
        #expect(root["mcpServers"]?["sweeply"] != nil)
        #expect(root["mcpServers"]?["memory"] != nil)
        var st = stat()
        #expect(stat(h.path("dotfiles/claude.json").path, &st) == 0)
        #expect(st.st_mode & 0o777 == 0o640)
        // 백업은 설정이 놓인 폴더에, 원본 폴더에는 임시 파일이 남지 않는다
        #expect(try h.files(in: desktopFolder).contains { $0.hasPrefix("claude_desktop_config.json.sweeply-backup-") })
        #expect(try h.files(in: "dotfiles") == ["claude.json"])
    }

    @Test func 가리키는_곳이_없는_링크는_손대지_않는다() throws {
        let h = try TempHome()
        try FileManager.default.createDirectory(at: h.path(desktopFolder), withIntermediateDirectories: true)
        try FileManager.default.createSymbolicLink(atPath: h.path(desktopConfig).path, withDestinationPath: h.path("nowhere.json").path)
        let c = h.connector()
        guard case .unreadable = c.status(.claudeDesktop).state else { Issue.record("읽혀 버림"); return }
        #expect(!c.connect(.claudeDesktop).ok)
        #expect(!FileManager.default.fileExists(atPath: h.path("nowhere.json").path))
    }

    @Test func 해제는_우리_항목만_빼고_나머지는_둔다() throws {
        let h = try TempHome()
        try h.write(".cursor/mcp.json", """
        {"mcpServers": {"a": {"command": "x"}, "b": {"url": "https://example.com/mcp"}}, "other": true}
        """)
        let c = h.connector()
        #expect(c.connect(.cursor).ok)
        let connected = try OrderedJSON.parse(try h.read(".cursor/mcp.json"))
        #expect(connected["mcpServers"]?["sweeply"]?["type"]?.stringValue == "stdio")
        let outcome = c.disconnect(.cursor)
        #expect(outcome.ok)
        #expect(outcome.message.contains("mcp.json에서 뺐어요"))
        #expect(outcome.message.contains("백업:"))
        let root = try OrderedJSON.parse(try h.read(".cursor/mcp.json"))
        guard case .object(let servers) = try #require(root["mcpServers"]) else { Issue.record("모양"); return }
        #expect(servers.map(\.key) == ["a", "b"])
        #expect(root["other"] == .bool(true))
        #expect(c.status(.cursor).state == .notConnected)
        // 다시 해제해도 쓰지 않는다
        let again = c.disconnect(.cursor)
        #expect(again.ok)
        #expect(!again.needsRestart)
    }

    @Test func 앱도_설정_폴더도_없으면_설치_안_됨() throws {
        let h = try TempHome()
        let c = h.connector(installed: [])
        #expect(c.status(.claudeDesktop).state == .notInstalled)
        #expect(c.status(.cursor).state == .notInstalled)
        // 설정 폴더만 있어도 설치된 것으로 본다
        try FileManager.default.createDirectory(at: h.path(".cursor"), withIntermediateDirectories: true)
        #expect(c.status(.cursor).state == .notConnected)
    }

    @Test func 상태_확인은_아무것도_쓰지_않는다() throws {
        let h = try TempHome()
        let c = h.connector()
        for client in AIClient.allCases { _ = c.status(client) }
        #expect(try h.files(in: ".") == ["Applications"])
    }
}

@Suite("우리 항목 판단")
struct OwnershipTests {
    @Test func 우리_도우미만_우리_것() throws {
        let h = try TempHome()
        let link = HelperLink(home: h.url, helperPath: h.helper)
        func ours(_ command: String) -> Bool { MCPConnector.isOurs(.object([("command", .string(command))]), link: link) }
        #expect(ours(h.path(".local/bin/sweeply-mcp").path))
        #expect(ours(h.helper))
        #expect(ours("/Applications/Sweeply.app/Contents/MacOS/sweeply-mcp"))
        #expect(ours("/Users/someone/.local/bin/sweeply-mcp"))
        #expect(!ours("/usr/local/bin/sweeply-mcp"))
        #expect(!ours("npx"))
        #expect(!ours("/opt/other/sweeply-mcp-fork"))
        #expect(!MCPConnector.isOurs(.object([("url", .string("https://x"))]), link: link))
    }

    @Test func 다른_위치의_앱을_가리키는_링크는_고친다() throws {
        let h = try TempHome()
        let old = "/Applications/Old/Sweeply.app/Contents/MacOS/sweeply-mcp"
        try FileManager.default.createDirectory(at: h.path(".local/bin"), withIntermediateDirectories: true)
        try FileManager.default.createSymbolicLink(atPath: h.path(".local/bin/sweeply-mcp").path, withDestinationPath: old)
        let link = HelperLink(home: h.url, helperPath: h.helper)
        #expect(link.state == .otherInstall(old))
        #expect(try link.ensure())
        #expect(link.state == .ours)
    }
}

@Suite("JSON 읽기 · 쓰기")
struct OrderedJSONTests {
    @Test func 다시_읽어도_같다() throws {
        let text = """
        {"a": [1, -2.5e-3, 0, true, false, null, {}, []], "b": "\\u0000\\t\\n\\"\\\\ \\ud83d\\ude00 é", "a": 2}
        """
        let value = try OrderedJSON.parse(text)
        #expect(try OrderedJSON.parse(value.pretty) == value)
        // 같은 키가 두 번 나와도 둘 다 지키고, 읽을 때는 마지막 것
        #expect(value["a"] == .number("2"))
        #expect(value["b"]?.stringValue == "\u{0}\t\n\"\\ 😀 é")
    }

    @Test(arguments: ["", "{", "{\"a\":}", "[1,]", "{\"a\":1,}", "// x\n{}", "{'a':1}", "01", "1.", "{} {}", "\"\u{01}\"", "nul"])
    func 잘못된_JSON은_거부(_ text: String) {
        #expect(throws: OrderedJSON.ParseError.self) { try OrderedJSON.parse(text) }
    }

    @Test func BOM은_건너뛴다() throws {
        #expect(try OrderedJSON.parse("\u{FEFF}{\"a\": 1}")["a"] == .number("1"))
    }

    @Test func 너무_깊으면_거부() {
        let deep = String(repeating: "[", count: 150) + String(repeating: "]", count: 150)
        #expect(throws: OrderedJSON.ParseError.self) { try OrderedJSON.parse(deep) }
    }
}

@Suite("Claude Code")
struct ClaudeCodeTests {
    /// 받은 인자를 적어 두고, add · remove에 따라 .claude.json을 고치는 가짜 claude
    func fakeClaude(_ h: TempHome, fail: Bool = false) throws -> String {
        let script = """
        #!/bin/sh
        echo "$@" >> "$HOME/claude-args.log"
        echo "PATH=$PATH" >> "$HOME/claude-env.log"
        \(fail ? "echo 'boom' >&2; exit 3" : "")
        f="$HOME/.claude.json"
        [ -f "$f" ] && grep -q mcpServers "$f" || printf '{"numStartups": 3, "mcpServers": {}}' > "$f"
        case "$1 $2" in
          "mcp add") /usr/bin/plutil -replace "mcpServers.$5" -json "{\\"type\\": \\"stdio\\", \\"command\\": \\"$7\\", \\"args\\": [], \\"env\\": {}}" "$f" ;;
          "mcp remove") /usr/bin/plutil -remove "mcpServers.$3" "$f" ;;
        esac
        """
        try h.write("bin/claude", script, mode: 0o755)
        return h.path("bin/claude").path
    }

    @Test func claude_명령으로_등록하고_뺀다() throws {
        let h = try TempHome()
        let claude = try fakeClaude(h)
        let c = h.connector(claude: [h.path("missing/claude").path, claude])
        #expect(c.status(.claudeCode).state == .notConnected)
        #expect(c.status(.claudeCode).canConnect)
        let outcome = c.connect(.claudeCode)
        #expect(outcome.ok, "\(outcome.message)")
        #expect(!outcome.needsRestart)
        #expect(c.status(.claudeCode).state == .connected)
        let link = h.path(".local/bin/sweeply-mcp").path
        #expect(try h.read("claude-args.log") == "mcp add --scope user sweeply -- \(link)\n")
        // GUI 앱에서도 claude 폴더와 흔한 위치가 PATH에 들어간다
        #expect(try h.read("claude-env.log").contains("PATH=\(h.path("bin").path):\(h.path(".local/bin").path):/opt/homebrew/bin"))
        // 다시 눌러도 명령을 또 부르지 않는다
        #expect(c.connect(.claudeCode).message.contains("이미 연결돼 있어요"))
        #expect(try h.read("claude-args.log").split(separator: "\n").count == 1)
        let removed = c.disconnect(.claudeCode)
        #expect(removed.ok)
        #expect(try h.read("claude-args.log").hasSuffix("mcp remove sweeply --scope user\n"))
        #expect(c.status(.claudeCode).state == .notConnected)
    }

    @Test func 다른_것을_가리키면_묻고_나서_지우고_넣는다() throws {
        let h = try TempHome()
        let claude = try fakeClaude(h)
        try h.write(".claude.json", "{\"mcpServers\": {\"sweeply\": {\"command\": \"/opt/x/other\"}}}")
        let c = h.connector(claude: [claude])
        #expect(c.status(.claudeCode).state == .otherEntry("/opt/x/other"))
        let asked = c.connect(.claudeCode)
        #expect(asked.conflict == "/opt/x/other")
        #expect(!FileManager.default.fileExists(atPath: h.path("claude-args.log").path))
        #expect(!c.disconnect(.claudeCode).ok)
        #expect(c.connect(.claudeCode, replaceOther: true).ok)
        let log = try h.read("claude-args.log").split(separator: "\n")
        #expect(log.first == "mcp remove sweeply --scope user")
        #expect(log.last?.hasPrefix("mcp add --scope user sweeply -- ") == true)
    }

    @Test func 명령이_실패하면_알린다() throws {
        let h = try TempHome()
        let claude = try fakeClaude(h, fail: true)
        let c = h.connector(claude: [claude])
        let outcome = c.connect(.claudeCode)
        #expect(!outcome.ok)
        #expect(outcome.message.contains("boom"))
        #expect(outcome.message.contains("직접 설정하기"))
    }

    @Test func claude를_찾지_못하면_복사로_안내하고_파일을_고치지_않는다() throws {
        let h = try TempHome()
        try h.write(".claude.json", "{\"numStartups\": 1}")
        let c = h.connector(claude: [h.path("missing/claude").path])
        let status = c.status(.claudeCode)
        #expect(status.state == .notConnected)
        #expect(!status.canConnect)
        #expect(status.note?.contains("claude 명령을 찾지 못했어요") == true)
        let outcome = c.connect(.claudeCode)
        #expect(!outcome.ok)
        #expect(try h.read(".claude.json") == "{\"numStartups\": 1}")
    }

    @Test func 설정도_명령도_없으면_설치_안_됨() throws {
        let h = try TempHome()
        let c = h.connector(claude: [h.path("missing/claude").path])
        #expect(c.status(.claudeCode).state == .notInstalled)
    }

    @Test func 기본_후보에_공식_설치_위치가_있다() {
        let home = URL(fileURLWithPath: "/h")
        let candidates = ClaudeCodeCLI.defaultCandidates(home: home)
        #expect(candidates.first == "/h/.local/bin/claude")
        #expect(candidates.contains("/opt/homebrew/bin/claude"))
        #expect(candidates.contains("/usr/local/bin/claude"))
        #expect(candidates.contains("/h/.claude/local/claude"))
    }
}

/// 0.1.x(쓱싹)에서 올라온 맥: 예전 이름 `sseuksak`으로 넣은 항목과 `~/.local/bin/sseuksak-mcp` 링크
@Suite("예전 이름에서 옮기기")
struct LegacyMigrationTests {
    let oldServer = "sseuksak"
    let oldHelper = "sseuksak-mcp"

    func oldLink(_ h: TempHome) -> String { h.path(".local/bin/\(oldHelper)").path }

    /// 0.1.x 설치 스크립트가 만든 링크. `target`이 nil이면 옛 앱(지금은 없는 곳)을 가리킨다.
    func makeOldLink(_ h: TempHome, target: String? = nil) throws {
        try FileManager.default.createDirectory(at: h.path(".local/bin"), withIntermediateDirectories: true)
        try FileManager.default.createSymbolicLink(atPath: oldLink(h),
                                                   withDestinationPath: target ?? "/Applications/쓱싹.app/Contents/MacOS/\(oldHelper)")
    }

    @Test func 예전_이름의_항목을_알아본다() throws {
        let h = try TempHome()
        try h.write(desktopConfig, """
        {"mcpServers": {"memory": {"command": "npx"}, "\(oldServer)": {"command": "\(oldLink(h))", "args": []}}}
        """)
        try h.write(".cursor/mcp.json", """
        {"mcpServers": {"\(oldServer)": {"type": "stdio", "command": "/Applications/쓱싹.app/Contents/MacOS/\(oldHelper)", "args": []}}}
        """)
        let c = h.connector()
        #expect(c.status(.claudeDesktop).state == .legacy(oldServer))
        #expect(c.status(.claudeDesktop).canConnect)
        #expect(c.status(.cursor).state == .legacy(oldServer))
        // 상태를 읽기만 해서는 아무것도 바뀌지 않는다
        #expect(try h.files(in: desktopFolder) == ["claude_desktop_config.json"])
    }

    @Test func 같은_이름이라도_다른_것을_가리키면_예전_항목으로_보지_않는다() throws {
        let h = try TempHome()
        try h.write(desktopConfig, "{\"mcpServers\": {\"\(oldServer)\": {\"command\": \"/opt/other/\(oldHelper)\"}}}")
        let c = h.connector()
        #expect(c.status(.claudeDesktop).state == .notConnected)
        #expect(c.connect(.claudeDesktop).ok)
        let root = try OrderedJSON.parse(try h.read(desktopConfig))
        // 남의 항목은 그대로 두고 새 이름만 넣는다
        #expect(root["mcpServers"]?[oldServer]?["command"]?.stringValue == "/opt/other/\(oldHelper)")
        #expect(root["mcpServers"]?["sweeply"] != nil)
    }

    @Test func 연결을_누르면_한_번에_새_이름으로_바꾸고_예전_링크를_지운다() throws {
        let h = try TempHome()
        try makeOldLink(h)
        try h.write(desktopConfig, """
        {"globalShortcut": "", "mcpServers": {"memory": {"command": "npx"}, "\(oldServer)": {"command": "\(oldLink(h))", "args": []}}}
        """, mode: 0o600)
        let c = h.connector()
        let outcome = c.connect(.claudeDesktop)
        #expect(outcome.ok, "\(outcome.message)")
        #expect(outcome.needsRestart)
        #expect(outcome.message.contains("예전 이름 \(oldServer)"))
        #expect(outcome.message.contains("예전 링크 ~/.local/bin/\(oldHelper)"))
        let root = try OrderedJSON.parse(try h.read(desktopConfig))
        guard case .object(let servers)? = root["mcpServers"] else { Issue.record("mcpServers 없음"); return }
        #expect(servers.map(\.key) == ["memory", "sweeply"])
        #expect(root["mcpServers"]?["sweeply"]?["command"]?.stringValue == h.path(".local/bin/sweeply-mcp").path)
        #expect(root["globalShortcut"]?.stringValue == "")
        // 백업은 하나, 권한은 그대로
        #expect(try h.files(in: desktopFolder).filter { $0.contains("sweeply-backup") }.count == 1)
        #expect(try FileManager.default.attributesOfItem(atPath: h.path(desktopConfig).path)[.posixPermissions] as? Int == 0o600)
        // 어느 앱에도 예전 항목이 없으니 예전 링크를 지웠다
        #expect(!FileManager.default.fileExists(atPath: oldLink(h)))
        #expect((try? FileManager.default.destinationOfSymbolicLink(atPath: oldLink(h))) == nil)
        #expect(c.status(.claudeDesktop).state == .connected)
    }

    @Test func 다른_앱에_예전_항목이_남아_있으면_예전_링크를_두고_새_앱을_가리키는_링크도_우리_것이다() throws {
        let h = try TempHome()
        // 0.2.0 설치 스크립트가 예전 링크를 새 앱의 도우미로 돌려 둔 상태
        try makeOldLink(h, target: h.helper)
        let entry = "{\"mcpServers\": {\"\(oldServer)\": {\"command\": \"\(oldLink(h))\"}}}"
        try h.write(desktopConfig, entry)
        try h.write(".cursor/mcp.json", entry)
        let c = h.connector()
        #expect(c.connect(.claudeDesktop).ok)
        #expect(c.status(.cursor).state == .legacy(oldServer))
        #expect(try FileManager.default.destinationOfSymbolicLink(atPath: oldLink(h)) == h.helper)
        let outcome = c.connect(.cursor)
        #expect(outcome.ok)
        #expect(outcome.message.contains("예전 링크"))
        #expect((try? FileManager.default.destinationOfSymbolicLink(atPath: oldLink(h))) == nil)
    }

    @Test func 남의_파일인_예전_링크_자리는_건드리지_않는다() throws {
        let h = try TempHome()
        try h.write(".local/bin/\(oldHelper)", "someone else")
        try h.write(desktopConfig, "{\"mcpServers\": {\"\(oldServer)\": {\"command\": \"\(oldLink(h))\"}}}")
        let c = h.connector()
        #expect(c.connect(.claudeDesktop).ok)
        #expect(try h.read(".local/bin/\(oldHelper)") == "someone else")
    }

    @Test func 연결_해제는_예전_항목도_함께_뺀다() throws {
        let h = try TempHome()
        try h.write(".cursor/mcp.json", """
        {"mcpServers": {"other": {"command": "x"}, "\(oldServer)": {"type": "stdio", "command": "\(oldLink(h))"}}}
        """)
        let c = h.connector()
        let outcome = c.disconnect(.cursor)
        #expect(outcome.ok, "\(outcome.message)")
        #expect(outcome.message.contains("예전 이름 \(oldServer) 포함"))
        let root = try OrderedJSON.parse(try h.read(".cursor/mcp.json"))
        guard case .object(let servers)? = root["mcpServers"] else { Issue.record("mcpServers 없음"); return }
        #expect(servers.map(\.key) == ["other"])
        #expect(c.status(.cursor).state == .notConnected)
    }

    @Test func Claude_Code는_새_이름으로_넣은_뒤_예전_이름을_뺀다() throws {
        let h = try TempHome()
        let claude = try ClaudeCodeTests().fakeClaude(h)
        try makeOldLink(h)
        try h.write(".claude.json", """
        {"numStartups": 3, "mcpServers": {"\(oldServer)": {"type": "stdio", "command": "\(oldLink(h))", "args": [], "env": {}}}}
        """)
        let c = h.connector(claude: [claude])
        #expect(c.status(.claudeCode).state == .legacy(oldServer))
        let outcome = c.connect(.claudeCode)
        #expect(outcome.ok, "\(outcome.message)")
        let log = try h.read("claude-args.log").split(separator: "\n").map(String.init)
        #expect(log == ["mcp add --scope user sweeply -- \(h.path(".local/bin/sweeply-mcp").path)",
                        "mcp remove \(oldServer) --scope user"])
        #expect(c.status(.claudeCode).state == .connected)
        #expect(!FileManager.default.fileExists(atPath: oldLink(h)))
        // 다시 눌러도 명령을 또 부르지 않는다
        #expect(c.connect(.claudeCode).message.contains("이미 연결돼 있어요"))
        #expect(try h.read("claude-args.log").split(separator: "\n").count == 2)
    }

    @Test func 예전_도우미_이름만_예전_항목으로_본다() {
        func legacyOurs(_ command: String) -> Bool {
            MCPConnector.legacyEntries.contains { $0.isOurs(.object([("command", .string(command))])) }
        }
        #expect(legacyOurs("/Users/someone/.local/bin/sseuksak-mcp"))
        #expect(legacyOurs("/Applications/쓱싹.app/Contents/MacOS/sseuksak-mcp"))
        #expect(!legacyOurs("/usr/local/bin/sseuksak-mcp"))
        #expect(!legacyOurs("/Users/someone/.local/bin/sweeply-mcp"))
    }
}
