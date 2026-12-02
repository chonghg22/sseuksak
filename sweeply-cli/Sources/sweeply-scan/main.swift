import Foundation
import SweeplyCore

// 읽기 전용 스캔 명령. 아무것도 지우거나 옮기지 않는다.
//
//   sweeply-scan junk [--json]
//   sweeply-scan large [--min-mb 100] [--json]
//   sweeply-scan apps [--json]
//   sweeply-scan related <앱 경로> [--json]

let args = Array(CommandLine.arguments.dropFirst())
let json = args.contains("--json")
let command = args.first ?? "junk"
let locations = UserLocations.current

func printJSON<T: Encodable>(_ value: T) {
    let encoder = JSONEncoder()
    encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
    encoder.dateEncodingStrategy = .iso8601
    if let data = try? encoder.encode(value), let text = String(data: data, encoding: .utf8) { print(text) }
}

func option(_ name: String) -> String? {
    guard let i = args.firstIndex(of: name), i + 1 < args.count else { return nil }
    return args[i + 1]
}

switch command {
case "junk":
    let start = Date()
    let result = try JunkScanner(locations: locations).scan()
    if json { printJSON(result); break }
    if let disk = DiskSpace.forVolume(containing: locations.home) {
        print("디스크: 전체 \(formatBytes(disk.total)) · 사용 \(formatBytes(disk.used)) · 여유 \(formatBytes(disk.available))")
    }
    for category in JunkCategory.allCases {
        let items = result.items(in: category)
        guard !items.isEmpty else { continue }
        print("\n[\(category.title)] \(formatBytes(result.totalSize(of: category))) · \(items.count)개")
        for item in items.prefix(12) {
            print("  \(item.safety.title)  \(formatBytes(item.size).padding(toLength: 10, withPad: " ", startingAt: 0))  \(item.name)")
        }
        if items.count > 12 { print("  … 외 \(items.count - 12)개") }
    }
    print("\n기본 선택 합계: \(formatBytes(result.items.filter { result.defaultSelection.contains($0.id) }.reduce(0) { $0 + $1.size }))")
    if !result.unreadable.isEmpty { print("권한이 없어 건너뜀: \(result.unreadable.joined(separator: ", "))") }
    print(String(format: "걸린 시간: %.1f초", Date().timeIntervalSince(start)))

case "large":
    let mb = Int64(option("--min-mb") ?? "100") ?? 100
    let start = Date()
    let result = try LargeFileScanner(home: locations.home, minimumSize: mb * 1_000_000).scan()
    if json { printJSON(result); break }
    for file in result.files.prefix(30) { print("\(formatBytes(file.size).padding(toLength: 10, withPad: " ", startingAt: 0))  \(file.id)") }
    print("\(result.files.count)개 · 합계 \(formatBytes(result.files.reduce(0) { $0 + $1.size }))")
    if !result.unreadable.isEmpty { print("권한이 없어 건너뜀: \(result.unreadable.count)곳") }
    print(String(format: "걸린 시간: %.1f초", Date().timeIntervalSince(start)))

case "apps":
    let apps = AppCatalog(locations: locations).listApps()
    if json { printJSON(apps); break }
    for app in apps { print("\(app.name)  \(app.bundleIdentifier ?? "-")") }
    print("\(apps.count)개")

case "related":
    guard args.count >= 2 else { print("앱 경로를 주세요"); exit(2) }
    let url = URL(fileURLWithPath: args[1])
    guard let app = AppCatalog(locations: locations).makeApp(url) else { print("앱을 읽지 못함"); exit(1) }
    let plan = RelatedFilesFinder(locations: locations).plan(for: app)
    if json { printJSON(plan); break }
    for item in plan.items { print("\(item.isSelectedByDefault ? "[x]" : "[ ]") \(item.kind)  \(formatBytes(item.size))  \(item.id)") }

default:
    print("사용법: \(AppIdentity.slug)-scan junk|large|apps|related <앱> [--json]")
    exit(2)
}
