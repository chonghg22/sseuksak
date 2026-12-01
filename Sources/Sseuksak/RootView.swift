import SseuksakCore
import SwiftUI

enum SidebarSection: String, Hashable, CaseIterable {
    case smartScan
    case largeFiles
    case apps

    var title: String {
        switch self {
        case .smartScan: return "스마트 스캔"
        case .largeFiles: return "큰 파일 찾기"
        case .apps: return "앱 제거"
        }
    }

    var symbol: String {
        switch self {
        case .smartScan: return "sparkles"
        case .largeFiles: return "doc.viewfinder"
        case .apps: return "square.grid.2x2"
        }
    }
}

struct RootView: View {
    @State private var selection: SidebarSection? = LaunchOptions.initialSection ?? .smartScan
    @Environment(DiskModel.self) private var disk

    var body: some View {
        NavigationSplitView {
            List(selection: $selection) {
                Section("정리") {
                    row(.smartScan)
                }
                Section("찾기") {
                    row(.largeFiles)
                    row(.apps)
                }
            }
            .navigationSplitViewColumnWidth(min: 200, ideal: 220, max: 280)
            .safeAreaInset(edge: .bottom) {
                SidebarFooter()
                    .padding(12)
            }
        } detail: {
            switch selection ?? .smartScan {
            case .smartScan: SmartScanView()
            case .largeFiles: LargeFilesView()
            case .apps: AppsView()
            }
        }
        .onAppear { disk.refresh() }
    }

    private func row(_ section: SidebarSection) -> some View {
        Label(section.title, systemImage: section.symbol).tag(section)
    }
}

/// 사이드바 아래: 디스크 사용량과 권한 안내
struct SidebarFooter: View {
    @Environment(DiskModel.self) private var disk

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            if let space = disk.space {
                VStack(alignment: .leading, spacing: 6) {
                    HStack {
                        Image(systemName: "internaldrive")
                            .foregroundStyle(.secondary)
                        Text("내장 디스크").font(.callout.weight(.medium))
                        Spacer()
                    }
                    ProgressView(value: space.usedFraction)
                        .tint(space.usedFraction > 0.9 ? .red : .accentColor)
                    Text("\(formatBytes(space.available)) 남음 · 전체 \(formatBytes(space.total))")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
            if !disk.hasFullDiskAccess {
                Button {
                    SystemActions.openFullDiskAccessSettings()
                } label: {
                    Label("전체 디스크 접근 권한 주기", systemImage: "lock.shield")
                        .font(.caption)
                }
                .buttonStyle(.link)
                .help("휴지통 · Safari 캐시 같은 보호된 폴더를 읽으려면 권한이 필요합니다.")
            }
        }
        .padding(10)
        .background(.quaternary.opacity(0.5), in: RoundedRectangle(cornerRadius: 8))
    }
}
