// swift-tools-version:5.10
import PackageDescription

let package = Package(
    name: "Sseuksak",
    platforms: [.macOS(.v14)],
    products: [
        .executable(name: "Sseuksak", targets: ["Sseuksak"]),
        .executable(name: "sseuksak-scan", targets: ["sseuksak-scan"]),
        .library(name: "SseuksakCore", targets: ["SseuksakCore"]),
    ],
    targets: [
        // 스캔 · 삭제 로직. Foundation만 쓴다(SwiftUI · AppKit 없음).
        .target(name: "SseuksakCore"),
        // SwiftUI 앱
        .executableTarget(name: "Sseuksak", dependencies: ["SseuksakCore"]),
        // 읽기 전용 스캔 명령(확인 · 디버그용). 아무것도 지우지 않는다.
        .executableTarget(name: "sseuksak-scan", dependencies: ["SseuksakCore"]),
        .testTarget(name: "SseuksakCoreTests", dependencies: ["SseuksakCore"]),
    ]
)
