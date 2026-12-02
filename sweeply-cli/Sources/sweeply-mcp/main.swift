import Foundation
import SweeplyCore
import SweeplyMCP

// Sweeply MCP 서버(stdio). AI 앱이 이 프로그램을 자식 프로세스로 띄우고 표준 입출력으로 주고받는다.
//
//   sweeply-mcp              서버로 실행(표준 입력이 닫히면 끝난다)
//   sweeply-mcp --version    버전
//   sweeply-mcp --help       도움말
//
// 표준 출력에는 프로토콜 메시지만 쓴다. 기록은 표준 오류로.

let arguments = Array(CommandLine.arguments.dropFirst())
if arguments.contains("--version") {
    print(ServerInfo.version)
    exit(0)
}
if arguments.contains("--help") || arguments.contains("-h") {
    print("""
    \(AppIdentity.mcpHelperName) \(ServerInfo.version) — \(AppIdentity.displayName) MCP 서버(stdio)

    AI 앱(Claude Desktop · Claude Code · Cursor 등)의 MCP 설정에 이 실행 파일을 등록한다.
    직접 실행하면 표준 입력에서 JSON-RPC 메시지를 기다린다.
    지우는 도구는 미리보기 → 확인 토큰 → macOS 확인 창을 거쳐야만 실행된다.
    """)
    exit(0)
}
if let unknown = arguments.first {
    FileHandle.standardError.write(Data("알 수 없는 옵션: \(unknown) (--help)\n".utf8))
    exit(2)
}

var environment = MCPEnvironment.live()

#if DEBUG
// 디버그 빌드 전용 시험 장치. 릴리스 빌드(swift build -c release)에는 들어가지 않는다.
//   SWEEPLY_MCP_DEBUG_FAKE_HOME=<이름에 sweeply-fake-home이 든 폴더>  가짜 홈 · 가짜 휴지통
//   SWEEPLY_MCP_DEBUG_CONFIRM=approve|cancel                       가짜 확인자(가짜 홈일 때만)
//   SWEEPLY_MCP_DEBUG_DIALOG_TIMEOUT=<초>                           실제 확인 창의 제한 시간
let debugEnv = ProcessInfo.processInfo.environment
if let fakePath = debugEnv["SWEEPLY_MCP_DEBUG_FAKE_HOME"] {
    let fake = URL(fileURLWithPath: fakePath, isDirectory: true).standardizedFileURL
    let realHome = FileManager.default.homeDirectoryForCurrentUser.standardizedFileURL.path
    guard fake.lastPathComponent.contains("sweeply-fake-home"), fake.path != realHome,
          !realHome.hasPrefix(fake.path + "/"), FileManager.default.fileExists(atPath: fake.path) else {
        FileHandle.standardError.write(Data("가짜 홈으로 쓸 수 없는 폴더: \(fakePath)\n".utf8))
        exit(2)
    }
    let locations = UserLocations(home: fake, applicationFolders: [fake.appendingPathComponent("Applications", isDirectory: true)])
    environment.locations = locations
    environment.cleaner = Cleaner(locations: locations, trasher: FolderTrasher(folder: locations.home.appendingPathComponent(".FakeTrash", isDirectory: true)))
    switch debugEnv["SWEEPLY_MCP_DEBUG_CONFIRM"] {
    case "approve"?: environment.confirmer = FixedConfirmer(.approved)
    case "cancel"?: environment.confirmer = FixedConfirmer(.cancelled)
    default: break
    }
    StdioTransport.logToStandardError("디버그: 가짜 홈 \(fake.lastPathComponent)")
}
if let seconds = debugEnv["SWEEPLY_MCP_DEBUG_DIALOG_TIMEOUT"].flatMap(Double.init) {
    environment.confirmationTimeout = seconds
}
#endif

let server = MCPServer(environment: environment)
server.log = { StdioTransport.logToStandardError($0) }
StdioTransport(server: server).run()
