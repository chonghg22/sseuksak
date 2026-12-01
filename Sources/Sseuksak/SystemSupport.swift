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
    var hasFullDiskAccess = true

    func refresh() {
        space = DiskSpace.forVolume(containing: Services.locations.home)
        hasFullDiskAccess = SystemActions.hasFullDiskAccess()
    }
}

// MARK: - 공용 화면 조각

/// 안전 등급 표시
struct SafetyBadge: View {
    let safety: Safety

    var body: some View {
        Text(safety.title)
            .font(.caption2.weight(.semibold))
            .padding(.horizontal, 6)
            .padding(.vertical, 2)
            .foregroundStyle(color)
            .background(color.opacity(0.15), in: Capsule())
            .help(help)
    }

    private var color: Color {
        switch safety {
        case .safe: return .green
        case .caution: return .orange
        case .infoOnly: return .blue
        }
    }

    private var help: String {
        switch safety {
        case .safe: return "지워도 저절로 다시 만들어집니다."
        case .caution: return "지우면 다시 내려받아야 하거나 되돌릴 수 없습니다."
        case .infoOnly: return "보여 주기만 하고 지우지 않습니다."
        }
    }
}

/// 세 가지 상태(전체 · 일부 · 없음) 체크 상자
struct TriStateCheckbox: View {
    enum State { case on, mixed, off }
    let state: State
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: 15))
                .foregroundStyle(state == .off ? Color.secondary : Color.accentColor)
                .frame(width: 18, height: 18)
        }
        .buttonStyle(.plain)
        .accessibilityLabel(state == .on ? "선택됨" : state == .mixed ? "일부 선택됨" : "선택 안 됨")
    }

    private var symbol: String {
        switch state {
        case .on: return "checkmark.square.fill"
        case .mixed: return "minus.square.fill"
        case .off: return "square"
        }
    }
}

/// 전체 디스크 접근 권한 안내
struct PermissionBanner: View {
    let paths: [String]

    var body: some View {
        HStack(alignment: .top, spacing: 10) {
            Image(systemName: "lock.shield")
                .font(.title3)
                .foregroundStyle(.orange)
            VStack(alignment: .leading, spacing: 4) {
                Text("권한이 없어 일부 폴더를 건너뛰었습니다")
                    .font(.callout.weight(.semibold))
                Text(paths.prefix(4).joined(separator: ", ") + (paths.count > 4 ? " 외 \(paths.count - 4)곳" : ""))
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(2)
                Text("시스템 설정 › 개인정보 보호 및 보안 › 전체 디스크 접근 권한에서 쓱싹을 켜면 읽을 수 있습니다.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            Spacer()
            Button("설정 열기") { SystemActions.openFullDiskAccessSettings() }
        }
        .padding(12)
        .background(Color.orange.opacity(0.08), in: RoundedRectangle(cornerRadius: 10))
        .overlay(RoundedRectangle(cornerRadius: 10).strokeBorder(Color.orange.opacity(0.25)))
    }
}

/// 정리 결과 안내
struct ReportBanner: View {
    let title: String
    let report: CleanReport
    let onClose: () -> Void
    @State private var showSkipped = false

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 10) {
                Image(systemName: report.skippedCount == 0 ? "checkmark.circle.fill" : "exclamationmark.circle.fill")
                    .font(.title2)
                    .foregroundStyle(report.skippedCount == 0 ? .green : .orange)
                VStack(alignment: .leading, spacing: 2) {
                    Text(title).font(.headline)
                    Text(detail).font(.callout).foregroundStyle(.secondary)
                }
                Spacer()
                if report.skippedCount > 0 {
                    Button(showSkipped ? "건너뜀 숨기기" : "건너뜀 \(report.skippedCount)개 보기") { showSkipped.toggle() }
                }
                Button {
                    onClose()
                } label: {
                    Image(systemName: "xmark")
                }
                .buttonStyle(.borderless)
                .accessibilityLabel("닫기")
            }
            if showSkipped {
                ScrollView {
                    VStack(alignment: .leading, spacing: 3) {
                        ForEach(Array(report.skipped.enumerated()), id: \.offset) { _, entry in
                            HStack(alignment: .firstTextBaseline) {
                                Text(entry.reason).foregroundStyle(.orange).frame(width: 140, alignment: .leading)
                                Text(entry.path).foregroundStyle(.secondary).lineLimit(1).truncationMode(.middle)
                            }
                            .font(.caption)
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
                .frame(maxHeight: 140)
            }
        }
        .padding(12)
        .background(.background.secondary, in: RoundedRectangle(cornerRadius: 10))
        .overlay(RoundedRectangle(cornerRadius: 10).strokeBorder(.separator))
    }

    private var detail: String {
        var parts: [String] = []
        if report.freedBytes > 0 { parts.append("\(formatBytes(report.freedBytes)) 확보") }
        if report.trashedBytes > 0 { parts.append("\(formatBytes(report.trashedBytes)) 휴지통으로 이동") }
        parts.append("\(report.processedCount)개 처리")
        if report.skippedCount > 0 { parts.append("건너뜀 \(report.skippedCount)개") }
        return parts.joined(separator: " · ")
    }
}

extension View {
    /// 둥근 카드 배경
    func card() -> some View {
        padding(14)
            .background(.background.secondary, in: RoundedRectangle(cornerRadius: 12))
            .overlay(RoundedRectangle(cornerRadius: 12).strokeBorder(.separator.opacity(0.6)))
    }
}
