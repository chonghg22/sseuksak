// swift-tools-version:5.10
import PackageDescription

// 저장소 하나, 패키지 하나. 코드는 폴더별로 나뉘고 이 파일이 각 폴더를 가리킨다.
// 루트에서 `swift build` · `swift test` 한 번으로 전부 빌드 · 시험한다.
//   sweeply-core  검사 · 삭제 엔진
//   sweeply-mac   맥 앱(SwiftUI)과 AI 앱 연결 설정
//   sweeply-cli   검사 CLI와 MCP 서버
let package = Package(
    name: "Sweeply",
    platforms: [.macOS(.v14)],
    products: [
        .executable(name: "Sweeply", targets: ["Sweeply"]),
        .executable(name: "sweeply-scan", targets: ["sweeply-scan"]),
        .executable(name: "sweeply-mcp", targets: ["sweeply-mcp"]),
        .library(name: "SweeplyCore", targets: ["SweeplyCore"]),
    ],
    targets: [
        // 검사 · 삭제 엔진. Foundation만 쓴다(SwiftUI · AppKit 없음).
        .target(name: "SweeplyCore", path: "sweeply-core/Sources/SweeplyCore"),
        .testTarget(name: "SweeplyCoreTests", dependencies: ["SweeplyCore"], path: "sweeply-core/Tests/SweeplyCoreTests"),

        // SwiftUI 앱
        .executableTarget(name: "Sweeply", dependencies: ["SweeplyCore", "SweeplyConnect", "SweeplyUpdate"], path: "sweeply-mac/Sources/Sweeply"),
        // AI 앱 설정에 Sweeply를 넣고 빼는 일(설정 파일 병합 · claude 명령). Foundation과 Core(이름 상수)만 쓴다.
        .target(name: "SweeplyConnect", dependencies: ["SweeplyCore"], path: "sweeply-mac/Sources/SweeplyConnect"),
        .testTarget(name: "SweeplyConnectTests", dependencies: ["SweeplyConnect"], path: "sweeply-mac/Tests/SweeplyConnectTests"),
        // 새 버전 알림(기본 꺼짐, 켜면 GitHub Releases latest를 익명 GET 하루 최대 한 번). Foundation만 쓴다.
        .target(name: "SweeplyUpdate", path: "sweeply-mac/Sources/SweeplyUpdate"),
        .testTarget(name: "SweeplyUpdateTests", dependencies: ["SweeplyUpdate"], path: "sweeply-mac/Tests/SweeplyUpdateTests"),

        // 읽기 전용 검사 명령(확인 · 디버그용). 아무것도 지우지 않는다.
        .executableTarget(name: "sweeply-scan", dependencies: ["SweeplyCore"], path: "sweeply-cli/Sources/sweeply-scan"),
        // MCP 서버 코어(JSON-RPC · 도구 · 확인 토큰). Foundation과 Core만 쓴다(외부 의존성 없음).
        .target(name: "SweeplyMCP", dependencies: ["SweeplyCore"], path: "sweeply-cli/Sources/SweeplyMCP"),
        // MCP 서버 실행 파일(stdio). AI 앱이 자식 프로세스로 띄운다.
        .executableTarget(name: "sweeply-mcp", dependencies: ["SweeplyCore", "SweeplyMCP"], path: "sweeply-cli/Sources/sweeply-mcp"),
        .testTarget(name: "SweeplyMCPTests", dependencies: ["SweeplyCore", "SweeplyMCP"], path: "sweeply-cli/Tests/SweeplyMCPTests"),
    ]
)
