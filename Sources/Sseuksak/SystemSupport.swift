import AppKit
import Observation
import SseuksakCore
import SwiftUI

/// macOS 기능 호출 모음(설정 열기, Finder에서 보기, 실행 중인 앱 확인)
enum SystemActions {
    static func openFullDiskAccessSettings() {
        let candidates = [
            "x-apple.systempreferences:com.apple.settings.PrivacySecurity.extension?Privacy_AllFiles",
            "x-apple.systempreferences:com.apple.preference.security?Privacy_AllFiles",
        ]
        for string in candidates {
            if let url = URL(string: string), NSWorkspace.shared.open(url) { return }
        }
    }

    static func revealInFinder(_ urls: [URL]) {
        guard !urls.isEmpty else { return }
        NSWorkspace.shared.activateFileViewerSelecting(urls)
    }

    static func isRunning(bundleIdentifier: String?) -> Bool {
        guard let id = bundleIdentifier else { return false }
        return !NSRunningApplication.runningApplications(withBundleIdentifier: id).isEmpty
    }

    static func appURL(bundleIdentifier: String) -> URL? {
        NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleIdentifier)
    }

    /// 보호된 폴더(휴지통)를 읽을 수 있으면 전체 디스크 접근 권한이 있다고 본다.
    static func hasFullDiskAccess() -> Bool {
        (try? FileManager.default.contentsOfDirectory(atPath: Services.locations.trash.path)) != nil
    }
}

/// 아이콘 캐시
@MainActor
enum IconCache {
    private static var cache: [String: NSImage] = [:]

    static func icon(forPath path: String) -> NSImage {
        if let image = cache[path] { return image }
        let image = NSWorkspace.shared.icon(forFile: path)
        cache[path] = image
        return image
    }
}

@MainActor
@Observable
final class DiskModel {
    var space: DiskSpace?
    var volumeName = "내장 디스크"
    var hasFullDiskAccess = true

    func refresh() {
        let home = Services.locations.home
        space = DiskSpace.forVolume(containing: home)
        if let name = (try? home.resourceValues(forKeys: [.volumeLocalizedNameKey]))?.volumeLocalizedName, !name.isEmpty {
            volumeName = name
        }
        hasFullDiskAccess = SystemActions.hasFullDiskAccess()
    }
}

/// 백그라운드 스캔이 넘기는 일을 모아 두는 상자. 화면은 짧은 간격으로 꺼내 한꺼번에 반영한다
/// (일마다 메인 스레드로 넘기면 순서가 섞이고 화면이 너무 자주 다시 그려진다).
final class EventInbox<Event>: @unchecked Sendable {
    private let lock = NSLock()
    private var events: [Event] = []

    func push(_ event: Event) { lock.lock(); events.append(event); lock.unlock() }

    func drain() -> [Event] {
        lock.lock(); defer { lock.unlock() }
        let out = events
        events.removeAll(keepingCapacity: true)
        return out
    }
}


