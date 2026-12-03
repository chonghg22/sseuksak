import AppKit
import SweeplyUpdate
import SwiftUI

private typealias P = Theme.Palette
private typealias F = Theme.Font

/// 새 버전 알림 상태. 기본으로 꺼져 있고, 켜 두었을 때만 앱 시작 때(하루 최대 한 번) GitHub에 묻는다.
@Observable
@MainActor
final class UpdateModel {
    private(set) var available: AvailableUpdate?
    /// 이번 실행에서 배너를 닫았다
    var dismissed = false
    var isEnabled: Bool {
        didSet {
            guard isEnabled != oldValue else { return }
            store.isEnabled = isEnabled
            if isEnabled { check(force: true) } else { available = nil }
        }
    }
    private let store = DefaultsUpdateStore()

    init() {
        isEnabled = store.isEnabled
    }

    /// 지금 앱 버전(Info.plist). 화면 확인용 `-updateCurrentVersion x.y.z`가 있으면 그 값으로 바꿔 판단한다.
    private var currentVersion: String? {
        LaunchOptions.updateCurrentVersion
            ?? Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String
    }

    func checkOnLaunch() {
        // 화면 확인용 버전을 줬으면 하루 제한 없이 한 번 확인한다(꺼져 있으면 여전히 묻지 않는다)
        check(force: LaunchOptions.updateCurrentVersion != nil)
    }

    private func check(force: Bool) {
        guard let current = currentVersion else { return }
        let checker = UpdateChecker(source: GitHubReleaseSource(), store: store)
        Task {
            let result = await checker.check(currentVersion: current, force: force)
            self.available = self.isEnabled ? result : nil
        }
    }

    var bannerVersion: AvailableUpdate? { dismissed ? nil : available }
}

/// 본문 위에 뜨는 "새 버전" 배너
struct UpdateBanner: View {
    @Environment(UpdateModel.self) private var update

    var body: some View {
        if let available = update.bannerVersion {
            NoticeCard(tone: .info, symbol: "arrow.down.circle",
                       title: "새 버전 \(available.version)",
                       message: "설치 스크립트를 다시 실행하면 바뀌어요. 자동으로 내려받지 않아요.",
                       onClose: { update.dismissed = true }) {
                Button("릴리스 페이지 열기") { NSWorkspace.shared.open(available.releasePage) }
                    .buttonStyle(GhostButtonStyle(prominent: true))
            }
            .padding(.horizontal, 24)
            .padding(.top, 14)
            .transition(.move(edge: .top).combined(with: .opacity))
        }
    }
}

/// 설정 창(⌘,)
struct SettingsView: View {
    @Environment(UpdateModel.self) private var update

    var body: some View {
        @Bindable var update = update
        Form {
            Section {
                Toggle("새 버전 확인", isOn: $update.isEnabled)
                Text("켜면 앱을 시작할 때 하루 최대 한 번 GitHub(api.github.com)에 Sweeply의 최신 릴리스 번호만 물어봐요. 사용자 정보는 보내지 않고, 내려받거나 설치하지 않아요. 끄면 아무 요청도 보내지 않아요.")
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            } header: {
                Text("업데이트")
            }
        }
        .formStyle(.grouped)
        .frame(width: 460)
        .fixedSize(horizontal: false, vertical: true)
        .preferredColorScheme(.dark)
    }
}
