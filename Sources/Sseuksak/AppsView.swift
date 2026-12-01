import AppKit
import SseuksakCore
import SwiftUI

private typealias P = Theme.Palette
private typealias F = Theme.Font

/// 앱 제거: 왼쪽 앱 목록, 오른쪽 고른 앱의 큰 아이콘 · 전체 용량 · 딸린 파일
struct AppsView: View {
    @Environment(AppsModel.self) private var model

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            ScreenHeader(title: "앱 제거", subtitle: "앱과 딸린 파일을 함께 휴지통으로 옮겨요 · 되돌릴 수 있어요") {
                Button { model.reload() } label: { Label("새로 고침", systemImage: "arrow.clockwise") }
                    .buttonStyle(GhostButtonStyle())
                    .disabled(model.isRemoving)
                    .help("앱 목록 새로 고침 (⌘R)")
            }
            GeometryReader { geo in
                HStack(alignment: .top, spacing: geo.size.width < 800 ? 16 : 20) {
                    AppListPanel()
                        .frame(width: geo.size.width < 800 ? 240 : 290)
                    detail
                        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
                }
            }
        }
        .mainContainer(maxWidth: 1280)
        .onAppear { model.load() }
    }

    @ViewBuilder
    private var detail: some View {
        if let app = model.selectedApp {
            AppDetail(app: app)
        } else {
            VStack(spacing: 12) {
                if let report = model.lastReport {
                    NoticeCard(tone: report.skippedCount == 0 ? .success : .warning,
                               symbol: report.skippedCount == 0 ? "checkmark" : "exclamationmark",
                               title: "\(shortBytes(report.trashedBytes))를 휴지통으로 옮겼어요",
                               message: (report.skippedCount == 0 ? "휴지통에서 되돌릴 수 있어요." : "건너뜀 \(report.skippedCount)개 · \(report.skipped.first?.reason ?? "")")
                                   + report.notes.map { " " + $0 }.joined(),
                               onClose: { withMotion { model.lastReport = nil } })
                }
                EmptyStateView(symbol: "square.grid.2x2", color: P.violet, title: "제거할 앱을 골라 주세요",
                               message: "앱을 고르면 설정 · 캐시 · 지원 파일처럼 함께 지울 수 있는 파일을 찾아 보여 드려요.")
            }
        }
    }
}

// MARK: - 왼쪽: 앱 목록

private struct AppListPanel: View {
    @Environment(AppsModel.self) private var model

    var body: some View {
        @Bindable var model = model
        VStack(spacing: 0) {
            GlassSearchField(placeholder: "앱 검색", text: $model.search)
                .padding(12)
            HStack {
                Text(model.isLoading && model.apps.isEmpty ? "앱을 찾는 중" : "앱 \(model.filteredApps.count)개")
                    .font(F.sectionLabel).tracking(0.3).foregroundStyle(P.textTertiary)
                Spacer()
                Text("크기").font(F.sectionLabel).foregroundStyle(P.textTertiary)
            }
            .padding(.horizontal, 18)
            .padding(.bottom, 6)
            ScrollView {
                LazyVStack(spacing: 2) {
                    ForEach(model.filteredApps) { app in
                        AppRow(app: app)
                    }
                }
                .padding(.horizontal, 8)
                .padding(.bottom, 8)
            }
            .scrollIndicators(.automatic)
            .overlay {
                if model.isLoading && model.apps.isEmpty {
                    Spinner(size: 20)
                } else if !model.search.isEmpty && model.filteredApps.isEmpty {
                    Text("'\(model.search)'에 맞는 앱이 없어요").font(F.body).foregroundStyle(P.textSecondary)
                }
            }
            Text("/System의 기본 앱은 목록에 없어요")
                .font(.system(size: 10.5))
                .foregroundStyle(P.textTertiary)
                .padding(.vertical, 10)
        }
        .frame(maxHeight: .infinity)
        .glassCard(radius: Theme.Radius.panel)
    }
}

private struct AppRow: View {
    @Environment(AppsModel.self) private var model
    let app: AppInfo
    @State private var hovering = false

    var body: some View {
        let isOn = model.selectedAppID == app.id
        Button {
            model.select(app.id)
        } label: {
            HStack(spacing: 10) {
                Image(nsImage: IconCache.icon(forPath: app.path))
                    .resizable()
                    .interpolation(.high)
                    .frame(width: 30, height: 30)
                Text(app.name)
                    .font(isOn ? F.bodyStrong : F.body)
                    .foregroundStyle(isOn ? Color.white : P.text.opacity(0.82))
                    .lineLimit(1)
                Spacer(minLength: 6)
                if let size = model.sizes[app.id] {
                    Text(shortBytes(size)).font(F.caption.monospacedDigit()).foregroundStyle(P.textSecondary)
                } else {
                    Text("…").font(F.caption).foregroundStyle(P.textTertiary)
                }
            }
            .padding(.horizontal, 9)
            .frame(height: 42)
            .background(
                RoundedRectangle(cornerRadius: 11, style: .continuous)
                    .fill(Color.white.opacity(isOn ? 0.09 : (hovering ? 0.045 : 0)))
            )
            .overlay(
                RoundedRectangle(cornerRadius: 11, style: .continuous)
                    .strokeBorder(isOn ? P.teal.opacity(0.4) : .clear, lineWidth: 1)
            )
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { inside in withAnimation(Theme.Motion.hover) { hovering = inside } }
        .accessibilityLabel("\(app.name), \(model.sizes[app.id].map(shortBytes) ?? "크기 재는 중")")
        .accessibilityAddTraits(isOn ? .isSelected : [])
    }
}

// MARK: - 오른쪽: 고른 앱

private struct AppDetail: View {
    @Environment(AppsModel.self) private var model
    let app: AppInfo
    @State private var confirmRemove = false
    @State private var isRunning = false

    var body: some View {
        VStack(spacing: 14) {
            header
            if isRunning {
                NoticeCard(tone: .warning, symbol: "exclamationmark.triangle",
                           title: "\(app.name)이(가) 실행 중이에요",
                           message: "먼저 앱을 종료한 뒤 제거하세요. 실행 중에는 옮기지 않아요.") {
                    Button("다시 확인") { withMotion { refreshRunning() } }
                        .buttonStyle(GhostButtonStyle())
                }
                .transition(.opacity)
            }
            if let report = model.lastReport {
                NoticeCard(tone: report.skippedCount == 0 ? .success : .warning,
                           symbol: report.skippedCount == 0 ? "checkmark" : "exclamationmark",
                           title: "\(shortBytes(report.trashedBytes))를 휴지통으로 옮겼어요",
                           message: report.skippedCount == 0 ? nil : "건너뜀 \(report.skippedCount)개 · \(report.skipped.first?.reason ?? "")",
                           onClose: { withMotion { model.lastReport = nil } })
            }
            if model.isPlanning {
                HStack(spacing: 10) {
                    Spinner(size: 14)
                    Text("딸린 파일을 찾는 중이에요").font(F.body).foregroundStyle(P.textSecondary)
                    Spacer()
                }
                .padding(16)
                .glassCard()
                Spacer(minLength: 0)
            } else if let plan = model.plan {
                ScrollView {
                    VStack(alignment: .leading, spacing: 10) {
                        RemovalGroups(plan: plan)
                        if app.bundleIdentifier == nil {
                            Text("번들 ID를 읽지 못해 딸린 파일은 찾지 않았어요.").font(F.caption).foregroundStyle(P.textSecondary)
                        }
                        if plan.items.contains(where: { $0.match == .appName }) {
                            Label("'이름 일치'는 폴더 이름이 앱 이름과 같아서 찾은 것이에요. 다른 앱의 파일일 수 있어 기본으로 고르지 않았어요.",
                                  systemImage: "info.circle")
                                .font(F.caption)
                                .foregroundStyle(P.textSecondary)
                                .padding(.horizontal, 4)
                        }
                    }
                    .padding(.bottom, 4)
                }
                .scrollIndicators(.automatic)
                footer
            }
        }
        .onAppear { refreshRunning() }
        .onChange(of: app.id) { _, _ in refreshRunning() }
        .sheet(isPresented: $confirmRemove) {
            TrashConfirmSheet(
                title: model.planSelection.contains(app.id) ? "\(app.name)을(를) 휴지통으로 옮길까요?" : "\(app.name)의 딸린 파일을 옮길까요?",
                bytes: model.selectedSize,
                names: model.selectedItems.map { $0.match == .appBundle ? "\(app.name).app" : "\($0.kind) · \(($0.id as NSString).lastPathComponent)" },
                notes: [
                    (.neutral, "arrow.uturn.backward", "휴지통에서 되돌릴 수 있어요. 관리자 권한이 필요한 항목은 건너뛰어요."),
                ] + (model.selectedItems.contains { $0.match == .appName }
                     ? [(.warning, "exclamationmark.triangle.fill", "'이름 일치' 항목이 들어 있어요. 다른 앱의 파일이 아닌지 확인하세요.")] : []),
                onCancel: { confirmRemove = false },
                onConfirm: {
                    confirmRemove = false
                    refreshRunning()
                    if !isRunning { model.moveSelectionToTrash() }
                }
            )
        }
    }

    private func finderButton(iconOnly: Bool) -> some View {
        Button { SystemActions.revealInFinder([app.url]) } label: {
            if iconOnly { Image(systemName: "folder") } else { Label("Finder에서 보기", systemImage: "folder") }
        }
        .buttonStyle(GhostButtonStyle(height: 40))
        .help("Finder에서 보기")
        .accessibilityLabel("Finder에서 보기")
    }

    private func refreshRunning() {
        isRunning = SystemActions.isRunning(bundleIdentifier: app.bundleIdentifier)
    }

    private var header: some View {
        HStack(spacing: 20) {
            ZStack {
                Image(nsImage: IconCache.icon(forPath: app.path))
                    .resizable()
                    .frame(width: 84, height: 84)
                    .blur(radius: 22)
                    .opacity(0.55)
                Image(nsImage: IconCache.icon(forPath: app.path))
                    .resizable()
                    .interpolation(.high)
                    .frame(width: 84, height: 84)
            }
            .accessibilityHidden(true)
            .frame(width: 84, height: 84)
            VStack(alignment: .leading, spacing: 5) {
                Text(app.name).font(.system(size: 22, weight: .heavy)).tracking(-0.4).foregroundStyle(P.text).lineLimit(1)
                    .minimumScaleFactor(0.75)
                Text([app.version.map { "버전 \($0)" }, app.bundleIdentifier].compactMap { $0 }.joined(separator: " · "))
                    .font(F.rowSubtitle)
                    .foregroundStyle(P.textSecondary)
                    .lineLimit(1)
                    .textSelection(.enabled)
                Text(app.id).font(F.itemDetail).foregroundStyle(P.textTertiary).lineLimit(1).truncationMode(.middle)
            }
            .layoutPriority(1)
            Spacer(minLength: 10)
            VStack(alignment: .trailing, spacing: 2) {
                Text("모두 합쳐").font(F.caption).foregroundStyle(P.textSecondary)
                if let plan = model.plan {
                    CountingBytes(bytes: Double(plan.totalSize), numberFont: .system(size: 30, weight: .heavy).monospacedDigit(),
                                  unitFont: .system(size: 14, weight: .bold), tracking: -1)
                        .motion(Theme.Motion.reveal, value: plan.totalSize)
                } else {
                    Spinner(size: 16).frame(height: 40)
                }
            }
        }
        .padding(20)
        .glassCard(radius: Theme.Radius.panel)
    }

    private var footer: some View {
        let count = model.selectedItems.count
        return HStack(spacing: 14) {
            VStack(alignment: .leading, spacing: 1) {
                Text(count == 0 ? "옮길 항목을 골라 주세요" : "\(count)개 고름").font(F.caption).foregroundStyle(P.textSecondary)
                CountingBytes(bytes: Double(model.selectedSize), numberFont: .system(size: 22, weight: .heavy).monospacedDigit(),
                              unitFont: .system(size: 12, weight: .bold), tracking: -0.6)
                    .opacity(count == 0 ? 0.4 : 1)
                    .motion(Theme.Motion.spring, value: model.selectedSize)
            }
            Spacer(minLength: 8)
            ViewThatFits(in: .horizontal) {
                finderButton(iconOnly: false)
                finderButton(iconOnly: true)
            }
            Button {
                refreshRunning()
                if !isRunning { confirmRemove = true }
            } label: {
                Label(model.isRemoving ? "옮기는 중…" : "휴지통으로 이동", systemImage: "trash")
            }
            .buttonStyle(PrimaryButtonStyle(height: 44, font: .system(size: 14.5, weight: .heavy)))
            .frame(width: 200)
            .disabled(model.planSelection.isEmpty || model.isPlanning || model.isRemoving || isRunning)
            .help(isRunning ? "앱을 종료한 뒤 옮길 수 있어요" : "옮기기 전에 확인 창을 띄워요")
        }
        .padding(.horizontal, 18)
        .padding(.vertical, 12)
        .glassCard(radius: Theme.Radius.panel)
    }
}

/// 앱 번들과 딸린 파일을 종류별로 묶어 보여 준다
private struct RemovalGroups: View {
    @Environment(AppsModel.self) private var model
    let plan: AppRemovalPlan

    var body: some View {
        VStack(spacing: 0) {
            ForEach(Array(plan.items.enumerated()), id: \.element.id) { index, item in
                RemovalRow(item: item, appName: plan.app.name, appPath: plan.app.path)
                if index < plan.items.count - 1 {
                    Rectangle().fill(P.divider).frame(height: 1).padding(.leading, 62)
                }
            }
        }
        .padding(.vertical, 4)
        .glassCard()
    }
}

private struct RemovalRow: View {
    @Environment(AppsModel.self) private var model
    let item: RemovalItem
    let appName: String
    let appPath: String
    @State private var hovering = false

    var body: some View {
        let isOn = model.planSelection.contains(item.id)
        let look = look
        HStack(spacing: 12) {
            if item.match == .appBundle {
                Image(nsImage: IconCache.icon(forPath: appPath)).resizable().frame(width: 34, height: 34)
            } else {
                IconChip(symbol: look.symbol, color: look.color, size: 34)
            }
            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 6) {
                    Text(item.match == .appBundle ? "앱 본체" : item.kind).font(F.bodyStrong).foregroundStyle(P.text.opacity(isOn ? 0.95 : 0.7))
                    if item.match == .appName { Badge(text: "이름 일치", tone: .warning) }
                }
                Text(item.id).font(F.itemDetail).foregroundStyle(P.textTertiary).lineLimit(1).truncationMode(.middle)
                    .textSelection(.enabled)
            }
            .layoutPriority(1)
            Spacer(minLength: 8)
            Button { SystemActions.revealInFinder([URL(fileURLWithPath: item.path)]) } label: { Image(systemName: "folder") }
                .buttonStyle(IconButtonStyle())
                .opacity(hovering ? 1 : 0)
                .accessibilityLabel("Finder에서 보기")
            Text(shortBytes(item.size)).font(F.itemSize).foregroundStyle(P.text.opacity(isOn ? 0.85 : 0.5))
                .frame(minWidth: 64, alignment: .trailing)
            RoundCheck(isOn: isOn, label: item.match == .appBundle ? "\(appName) 앱 본체" : item.kind) { model.toggle(item) }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 9)
        .background(Color.white.opacity(hovering ? 0.03 : 0))
        .contentShape(Rectangle())
        .onTapGesture { withMotion(Theme.Motion.snappy) { model.toggle(item) } }
        .onHover { hovering = $0 }
    }

    private var look: (symbol: String, color: Color) {
        let kind = item.kind
        if kind.contains("캐시") { return ("shippingbox", P.amber) }
        if kind.contains("환경설정") { return ("slider.horizontal.3", P.blueSoft) }
        if kind.contains("컨테이너") { return ("cube", P.violet) }
        if kind.contains("로그") { return ("doc.text", P.coral) }
        if kind.contains("지원") { return ("folder", P.teal) }
        if kind.contains("상태") { return ("rectangle.on.rectangle", P.slate) }
        if kind.contains("실행") || kind.contains("Launch") { return ("bolt", P.rose) }
        if kind.contains("웹") || kind.contains("쿠키") || kind.contains("네트워크") { return ("globe", P.blueText) }
        if kind.contains("스크립트") { return ("terminal", P.slate) }
        return ("doc", P.slate)
    }
}
