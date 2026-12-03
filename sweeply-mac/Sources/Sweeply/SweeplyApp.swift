import AppKit
import SweeplyCore
import SwiftUI

@main
struct SweeplyApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate
    @State private var router = AppRouter()
    @State private var smartScan = SmartScanModel()
    @State private var largeFiles = LargeFilesModel()
    @State private var apps = AppsModel()
    @State private var disk = DiskModel()
    @State private var aiConnect = AIConnectModel()
    @State private var update = UpdateModel()

    var body: some Scene {
        Window(AppIdentity.displayName, id: "main") {
            RootView()
                .environment(router)
                .environment(smartScan)
                .environment(largeFiles)
                .environment(apps)
                .environment(disk)
                .environment(aiConnect)
                .environment(update)
                .frame(minWidth: Theme.Size.windowMin.width, minHeight: Theme.Size.windowMin.height)
                .preferredColorScheme(.dark)
        }
        .windowStyle(.hiddenTitleBar)
        .defaultSize(width: Theme.Size.windowDefault.width, height: Theme.Size.windowDefault.height)
        .commands {
            CommandGroup(replacing: .newItem) {}
            CommandGroup(after: .appSettings) {
                Button("전체 디스크 접근 권한 설정 열기…") { SystemActions.openFullDiskAccessSettings() }
            }
            CommandMenu("이동") {
                ForEach(Array(SidebarSection.allCases.enumerated()), id: \.element) { index, section in
                    Button(section.title) { router.section = section }
                        .keyboardShortcut(KeyEquivalent(Character("\(index + 1)")), modifiers: .command)
                }
                Divider()
                Button(rescanTitle) { rescan() }
                    .keyboardShortcut("r", modifiers: .command)
            }
        }

        Settings {
            SettingsView().environment(update)
        }
    }

    private var rescanTitle: String {
        switch router.section {
        case .smartScan: return "다시 스캔"
        case .largeFiles: return "큰 파일 다시 찾기"
        case .apps: return "앱 목록 새로 고침"
        case .aiConnect: return "연결 상태 새로 고침"
        }
    }

    /// ⌘R: 보고 있는 화면을 다시 스캔한다(지우는 작업 중에는 하지 않는다)
    private func rescan() {
        switch router.section {
        case .smartScan:
            guard smartScan.phase != .cleaning else { return }
            smartScan.startScan()
        case .largeFiles:
            guard !largeFiles.isTrashing else { return }
            largeFiles.scan()
        case .apps:
            guard !apps.isRemoving else { return }
            apps.reload()
        case .aiConnect:
            aiConnect.refresh()
        }
    }
}

final class AppDelegate: NSObject, NSApplicationDelegate {
    func applicationWillFinishLaunching(_ notification: Notification) {
        // 앱 전체를 어두운 모드로 고정한다(딥 글로우 테마)
        NSApp.appearance = NSAppearance(named: .darkAqua)
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { true }
}

/// 사이드바에서 고른 화면
@MainActor
@Observable
final class AppRouter {
    var section: SidebarSection = LaunchOptions.initialSection ?? .smartScan
}

/// 앱 전체에서 쓰는 공용 객체
enum Services {
    static let locations: UserLocations = {
        if let fake = LaunchOptions.fakeHome {
            return UserLocations(home: fake, applicationFolders: [fake.appendingPathComponent("Applications", isDirectory: true)])
        }
        return UserLocations.current
    }()

    /// 시뮬레이터 런타임 목록 · 삭제(`xcrun simctl`). 가짜 홈으로 띄웠을 때는 가짜 홈 안의
    /// `.sweeply-simctl/*.json`을 읽기만 하고, 지우는 명령은 늘 거부한다(실제 런타임을 건드리지 않는다).
    static let simctl: (any Simctl)? = {
        if let fake = LaunchOptions.fakeHome {
            return FixtureSimctl(folder: fake.appendingPathComponent(".sweeply-simctl", isDirectory: true))
        }
        return SystemSimctl()
    }()

    /// 실제 정리기. 지우기 · 휴지통 이동은 모두 이것을 거친다.
    /// 가짜 홈으로 띄웠을 때는 실제 휴지통 대신 가짜 홈 안의 휴지통 폴더로 옮긴다.
    static let cleaner: Cleaner = {
        if LaunchOptions.fakeHome != nil {
            return Cleaner(locations: locations, trasher: FolderTrasher(folder: locations.trash), simctl: simctl)
        }
        let cleaner = Cleaner(locations: locations, simctl: simctl)
        cleaner.appLeftovers = .live()
        return cleaner
    }()
}

/// 가짜 홈 화면 확인용 simctl: 저장해 둔 JSON을 돌려줄 뿐 아무것도 지우지 않는다.
struct FixtureSimctl: Simctl {
    let folder: URL

    func run(_ command: SimctlCommand) throws -> Data {
        let name: String
        switch command {
        case .runtimes: name = "runtimes"
        case .matches: name = "matches"
        case .devices: name = "devices"
        case .sdks: name = "sdks"
        case .deleteRuntime, .deleteUnavailable:
            throw CocoaError(.featureUnsupported, userInfo: [NSLocalizedDescriptionKey: "가짜 홈 확인 모드에서는 지우지 않음"])
        }
        return try Data(contentsOf: folder.appendingPathComponent("\(name).json"))
    }
}

/// 가짜 홈 확인용 휴지통: 가짜 홈의 `.Trash` 폴더로 옮긴다(실제 휴지통을 건드리지 않는다).
struct FolderTrasher: Trasher {
    let folder: URL

    func moveToTrash(_ url: URL) throws {
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        var dest = folder.appendingPathComponent(url.lastPathComponent)
        if FileManager.default.fileExists(atPath: dest.path) {
            dest = folder.appendingPathComponent("\(UUID().uuidString.prefix(8))-\(url.lastPathComponent)")
        }
        try FileManager.default.moveItem(at: url, to: dest)
    }
}

/// 화면 확인용 실행 인자. 모두 읽기 전용이거나 가짜 홈 안에서만 동작한다.
///
/// - `-initialSection smartScan|largeFiles|apps|aiConnect`
/// - `-autoScan YES`: 화면을 열면 바로 스캔(읽기만)
/// - `-selectApp <앱 이름>`, `-expand all|developerCaches,…`, `-largeFilesFolder ~/폴더`
/// - `-windowSize 1120x720`: 창 크기
/// - `-fakeHome <폴더>`: 이름에 `sweeply-fake-home`이 든 폴더를 홈으로 쓴다(시험용 가짜 홈)
/// - `-previewState cleaning|done|largeFilesWaiting`: 지우지 않고 그 상태 화면만 보여 준다
/// - `-previewSheet confirm`: 스캔이 끝나면 정리 확인 시트를 띄운다(지우려면 직접 눌러야 한다)
/// - `-previewSelect simulatorRuntimes,…`: 가짜 홈에서만, 그 분류의 항목을 미리 골라 둔다(지우지 않는다)
/// - `-previewSimulatorResult 최대,잰값`: 가짜 홈에서만, 완료 화면에 시뮬레이터 정리 결과를 넣는다(지우지 않는다)
/// - `-updateCurrentVersion 0.1.0`: 새 버전 확인을 이 버전 기준으로, 하루 제한 없이 한 번 한다(켜 두었을 때만)
enum LaunchOptions {
    private static var defaults: UserDefaults { .standard }

    static var initialSection: SidebarSection? {
        defaults.string(forKey: "initialSection").flatMap(SidebarSection.init(rawValue:))
    }
    static var autoScan: Bool { defaults.bool(forKey: "autoScan") }
    static var selectApp: String? { defaults.string(forKey: "selectApp") }
    static var previewState: String? { defaults.string(forKey: "previewState") }
    static var previewSheet: String? { defaults.string(forKey: "previewSheet") }
    /// `-previewSimulatorResult 8840000000,1000000000`: 가짜 홈의 `-previewState done`에서 시뮬레이터 정리 결과(최대치, 잰 값)를 보여 준다
    static var previewSimulatorResult: (Int64, Int64)? {
        guard fakeHome != nil, let raw = defaults.string(forKey: "previewSimulatorResult") else { return nil }
        let parts = raw.split(separator: ",").compactMap { Int64($0) }
        guard parts.count == 2, parts.allSatisfy({ $0 >= 0 }) else { return nil }
        return (parts[0], parts[1])
    }
    /// 새 버전 확인에서 지금 버전 대신 쓸 값(x.y.z). 배너 확인용. 확인이 꺼져 있으면 여전히 묻지 않는다.
    static var updateCurrentVersion: String? { defaults.string(forKey: "updateCurrentVersion") }

    /// 큰 파일을 찾을 폴더(홈 폴더 안만)
    static var largeFilesFolder: URL? {
        guard let path = defaults.string(forKey: "largeFilesFolder") else { return nil }
        let home = Services.locations.home.standardizedFileURL.path
        let expanded = path.hasPrefix("~") ? home + path.dropFirst() : path
        let url = URL(fileURLWithPath: expanded, isDirectory: true)
        return url.standardizedFileURL.path.hasPrefix(home + "/") ? url : nil
    }

    /// 펼쳐 둘 분류(쉼표로 구분, `all`이면 모두)
    static var expand: Set<JunkCategory> {
        guard let raw = defaults.string(forKey: "expand") else { return [] }
        if raw == "all" { return Set(JunkCategory.allCases) }
        return Set(raw.split(separator: ",").compactMap { JunkCategory(rawValue: String($0)) })
    }

    static var windowSize: CGSize? {
        guard let raw = defaults.string(forKey: "windowSize") else { return nil }
        let parts = raw.split(separator: "x").compactMap { Double($0) }
        guard parts.count == 2 else { return nil }
        return CGSize(width: parts[0], height: parts[1])
    }

    /// 시험용 가짜 홈. 실제 홈이나 그 위 폴더는 받지 않는다.
    static let fakeHome: URL? = {
        guard let path = UserDefaults.standard.string(forKey: "fakeHome") else { return nil }
        let url = URL(fileURLWithPath: (path as NSString).expandingTildeInPath, isDirectory: true).standardizedFileURL
        let realHome = FileManager.default.homeDirectoryForCurrentUser.standardizedFileURL.path
        guard url.lastPathComponent.contains("sweeply-fake-home"),
              url.path != realHome, !realHome.hasPrefix(url.path + "/"),
              FileManager.default.fileExists(atPath: url.path) else { return nil }
        return url
    }()
}
