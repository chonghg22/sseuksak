// swift-tools-version:5.10
import PackageDescription

let package = Package(
    name: "Sseuksak",
    platforms: [.macOS(.v14)],
    products: [
        .executable(name: "Sseuksak", targets: ["Sseuksak"]),
        .executable(name: "sseuksak-scan", targets: ["sseuksak-scan"]),
        .executable(name: "sseuksak-mcp", targets: ["sseuksak-mcp"]),
        .library(name: "SseuksakCore", targets: ["SseuksakCore"]),
    ],
    targets: [
        // 스캔 · 삭제 로직. Foundation만 쓴다(SwiftUI · AppKit 없음).
        .target(name: "SseuksakCore"),
        // SwiftUI 앱
        .executableTarget(name: "Sseuksak", dependencies: ["SseuksakCore", "SseuksakConnect"]),
        // 읽기 전용 스캔 명령(확인 · 디버그용). 아무것도 지우지 않는다.
        .executableTarget(name: "sseuksak-scan", dependencies: ["SseuksakCore"]),
        // MCP 서버 코어(JSON-RPC · 도구 · 확인 토큰). Foundation과 Core만 쓴다(외부 의존성 없음).
        .target(name: "SseuksakMCP", dependencies: ["SseuksakCore"]),
        // MCP 서버 실행 파일(stdio). AI 앱이 자식 프로세스로 띄운다.
        .executableTarget(name: "sseuksak-mcp", dependencies: ["SseuksakCore", "SseuksakMCP"]),
        // AI 앱 설정에 쓱싹을 넣고 빼는 일(설정 파일 병합 · claude 명령). Foundation만 쓴다.
        .target(name: "SseuksakConnect"),
        .testTarget(name: "SseuksakCoreTests", dependencies: ["SseuksakCore"]),
        .testTarget(name: "SseuksakMCPTests", dependencies: ["SseuksakCore", "SseuksakMCP"]),
        .testTarget(name: "SseuksakConnectTests", dependencies: ["SseuksakConnect"]),
    ]
)
