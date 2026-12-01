import AppKit
import SseuksakCore
import SwiftUI

@main
struct SseuksakApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate
    @State private var smartScan = SmartScanModel()
    @State private var largeFiles = LargeFilesModel()
    @State private var apps = AppsModel()
    @State private var disk = DiskModel()

    var body: some Scene {
        Window(AppIdentity.displayName, id: "main") {
            RootView()
                .environment(smartScan)
                .environment(largeFiles)
                .environment(apps)
                .environment(disk)
                .frame(minWidth: 880, minHeight: 560)
        }
        .defaultSize(width: 1080, height: 720)
        .commands {
            CommandGroup(replacing: .newItem) {}
            CommandGroup(after: .appSettings) {
                Button("전체 디스크 접근 권한 설정 열기…") { SystemActions.openFullDiskAccessSettings() }
            }
        }
    }
}

final class AppDelegate: NSObject, NSApplicationDelegate {
    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { true }
}

/// 앱 전체에서 쓰는 공용 객체
enum Services {
    static let locations = UserLocations.current
    /// 실제 정리기. 지우기 · 휴지통 이동은 모두 이것을 거친다.
    static let cleaner = Cleaner(locations: locations)
}

/// 화면 확인용 실행 인자(읽기 전용 동작만):
/// `-initialSection smartScan|largeFiles|apps`, `-autoScan YES`, `-selectApp <앱 이름>`, `-expand all|developerCaches,…`, `-largeFilesFolder ~/폴더`
enum LaunchOptions {
    static var initialSection: SidebarSection? {
        UserDefaults.standard.string(forKey: "initialSection").flatMap(SidebarSection.init(rawValue:))
    }
    static var autoScan: Bool { UserDefaults.standard.bool(forKey: "autoScan") }
    static var selectApp: String? { UserDefaults.standard.string(forKey: "selectApp") }
    /// 큰 파일을 찾을 폴더(홈 폴더 안만)
    static var largeFilesFolder: URL? {
        guard let path = UserDefaults.standard.string(forKey: "largeFilesFolder") else { return nil }
        let url = URL(fileURLWithPath: (path as NSString).expandingTildeInPath, isDirectory: true)
        let home = Services.locations.home.standardizedFileURL.path
        return url.standardizedFileURL.path.hasPrefix(home + "/") ? url : nil
    }
    /// 펼쳐 둘 분류(쉼표로 구분, `all`이면 모두)
    static var expand: Set<JunkCategory> {
        guard let raw = UserDefaults.standard.string(forKey: "expand") else { return [] }
        if raw == "all" { return Set(JunkCategory.allCases) }
        return Set(raw.split(separator: ",").compactMap { JunkCategory(rawValue: String($0)) })
    }
}
