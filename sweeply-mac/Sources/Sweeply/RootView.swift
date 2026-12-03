import AppKit
import SweeplyCore
import SwiftUI

private typealias P = Theme.Palette
private typealias F = Theme.Font

enum SidebarSection: String, Hashable, CaseIterable {
    case smartScan
    case largeFiles
    case apps
    case aiConnect

    var title: String {
        switch self {
        case .smartScan: return "스마트 스캔"
        case .largeFiles: return "큰 파일 찾기"
        case .apps: return "앱 제거"
        case .aiConnect: return "AI 연결"
        }
    }

    var symbol: String {
        switch self {
        case .smartScan: return "sparkles"
        case .largeFiles: return "magnifyingglass"
        case .apps: return "square.grid.2x2"
        case .aiConnect: return "link"
        }
    }
}

/// 창 전체: 직접 그린 사이드바 + 본문. 기본 제목 막대는 숨기고 바탕을 창 전체에 깐다.
struct RootView: View {
    @Environment(AppRouter.self) private var router
    @Environment(DiskModel.self) private var disk
    @Environment(UpdateModel.self) private var update

    var body: some View {
        HStack(spacing: 0) {
            Sidebar()
            VStack(spacing: 0) {
                UpdateBanner()
                ZStack {
                    switch router.section {
                    case .smartScan: SmartScanView().transition(.opacity)
                    case .largeFiles: LargeFilesView().transition(.opacity)
                    case .apps: AppsView().transition(.opacity)
                    case .aiConnect: AIConnectView().transition(.opacity)
                    }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .motion(Theme.Motion.snappy, value: router.section)
            }
            .motion(Theme.Motion.snappy, value: update.bannerVersion?.version.description)
        }
        .background(DeepGlowBackground())
        .foregroundStyle(P.text)
        .tint(P.teal)
        .ignoresSafeArea()
        .background(WindowConfigurator())
        .onAppear {
            disk.refresh()
            update.checkOnLaunch()
        }
    }
}

// MARK: - 사이드바

struct Sidebar: View {
    @Environment(AppRouter.self) private var router

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            // 신호등 단추 자리
            Color.clear.frame(height: 30)
            HStack(spacing: 10) {
                BrandMark(size: 32)
                Text(AppIdentity.displayName).font(F.brand).tracking(-0.4)
            }
            .padding(.horizontal, 6)
            .padding(.top, 26)
            .padding(.bottom, 26)
            .accessibilityElement(children: .combine)
            .accessibilityLabel(AppIdentity.displayName)

            sectionLabel("정리")
            NavItem(section: .smartScan)
            sectionLabel("찾기").padding(.top, 16)
            NavItem(section: .largeFiles)
            NavItem(section: .apps)
            sectionLabel("연결").padding(.top, 16)
            NavItem(section: .aiConnect)
            Spacer(minLength: 16)
            DiskCard()
        }
        .padding(.horizontal, 14)
        .padding(.bottom, 18)
        .frame(width: Theme.Size.sidebarWidth)
        .frame(maxHeight: .infinity)
        .background(Color.white.opacity(0.035))
        .overlay(alignment: .trailing) {
            Rectangle().fill(P.divider).frame(width: 1)
        }
    }

    private func sectionLabel(_ text: String) -> some View {
        Text(text)
            .font(F.sectionLabel)
            .tracking(0.4)
            .foregroundStyle(P.textTertiary)
            .padding(.horizontal, 8)
            .padding(.bottom, 8)
            .accessibilityAddTraits(.isHeader)
    }
}

private struct NavItem: View {
    @Environment(AppRouter.self) private var router
    @Environment(SmartScanModel.self) private var smartScan
    @Environment(LargeFilesModel.self) private var largeFiles
    let section: SidebarSection
    @State private var hovering = false

    private var isOn: Bool { router.section == section }

    var body: some View {
        Button {
            router.section = section
        } label: {
            HStack(spacing: 10) {
                Image(systemName: section.symbol)
                    .font(.system(size: 15, weight: .medium))
                    .foregroundStyle(isOn ? P.teal : P.text.opacity(0.7))
                    .frame(width: 20)
                Text(section.title)
                    .font(isOn ? F.navSelected : F.nav)
                    .foregroundStyle(isOn ? Color.white : P.text.opacity(0.7))
                Spacer(minLength: 4)
                trailing
            }
            .padding(.horizontal, 10)
            .frame(height: 38)
            .background(
                RoundedRectangle(cornerRadius: Theme.Radius.nav, style: .continuous)
                    .fill(Color.white.opacity(isOn ? 0.09 : (hovering ? 0.045 : 0)))
            )
            .overlay(
                RoundedRectangle(cornerRadius: Theme.Radius.nav, style: .continuous)
                    .strokeBorder(Color.white.opacity(isOn ? 0.06 : 0), lineWidth: 1)
            )
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .padding(.bottom, 2)
        .onHover { inside in withAnimation(Theme.Motion.hover) { hovering = inside } }
        .accessibilityLabel(section.title)
        .accessibilityAddTraits(isOn ? .isSelected : [])
    }

    /// 오른쪽 작은 표시: 진행 중이면 돌이, 결과가 있으면 비울 수 있는 용량
    @ViewBuilder
    private var trailing: some View {
        switch section {
        case .smartScan:
            if smartScan.phase == .scanning || smartScan.phase == .cleaning {
                Spinner(size: 11)
            } else if smartScan.phase == .results, smartScan.selectedSize > 0 {
                Text("\(smartScan.selectedSizeIsUpperBound ? "최대 " : "")\(shortBytes(smartScan.selectedSize))")
                    .font(.system(size: 10.5, weight: .bold).monospacedDigit())
                    .foregroundStyle(P.teal)
            }
        case .largeFiles:
            if largeFiles.isScanning { Spinner(size: 11) }
        case .apps, .aiConnect:
            EmptyView()
        }
    }
}

/// 사이드바 아래 디스크 여유 카드
private struct DiskCard: View {
    @Environment(DiskModel.self) private var disk

    var body: some View {
        if let space = disk.space {
            VStack(alignment: .leading, spacing: 0) {
                Text(disk.volumeName)
                    .font(F.caption)
                    .foregroundStyle(P.textSecondary)
                    .lineLimit(1)
                Text("\(shortBytes(space.available)) 여유")
                    .font(F.statValue)
                    .tracking(-0.4)
                    .foregroundStyle(P.text)
                    .padding(.top, 3)
                    .padding(.bottom, 10)
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)
                GeometryReader { geo in
                    ZStack(alignment: .leading) {
                        Capsule().fill(Color.white.opacity(0.1))
                        Capsule()
                            .fill(space.usedFraction > 0.9 ? AnyShapeStyle(LinearGradient(colors: [P.amber, P.coral], startPoint: .leading, endPoint: .trailing)) : AnyShapeStyle(P.accentGradient))
                            .frame(width: max(6, geo.size.width * space.usedFraction))
                    }
                }
                .frame(height: 6)
                .motion(Theme.Motion.spring, value: space.usedFraction)
                Text("전체 \(shortBytes(space.total)) · \(Int((space.usedFraction * 100).rounded()))% 사용")
                    .font(F.caption)
                    .foregroundStyle(P.textSecondary)
                    .padding(.top, 8)
                    .lineLimit(1)
            }
            .padding(14)
            .glassCard(radius: 14)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel("\(disk.volumeName), \(shortBytes(space.available)) 여유, 전체 \(shortBytes(space.total))")
        }
    }
}

// MARK: - 창 설정

/// 창을 제목 막대 없이 바탕이 창 전체에 깔리게 설정한다.
struct WindowConfigurator: NSViewRepresentable {
    func makeNSView(context: Context) -> NSView {
        let view = NSView()
        DispatchQueue.main.async { configure(view.window) }
        return view
    }

    func updateNSView(_ nsView: NSView, context: Context) {}

    private func configure(_ window: NSWindow?) {
        guard let window else { return }
        window.titlebarAppearsTransparent = true
        window.titleVisibility = .hidden
        window.styleMask.insert(.fullSizeContentView)
        window.isOpaque = true
        window.backgroundColor = NSColor(red: 8 / 255, green: 13 / 255, blue: 28 / 255, alpha: 1)
        window.appearance = NSAppearance(named: .darkAqua)
        window.toolbar = nil
        if let size = LaunchOptions.windowSize {
            window.setContentSize(size)
            window.center()
        }
    }
}
