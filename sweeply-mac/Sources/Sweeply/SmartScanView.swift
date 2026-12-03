import AppKit
import SweeplyCore
import SwiftUI

private typealias P = Theme.Palette
private typealias F = Theme.Font

/// 스마트 스캔: 왼쪽 큰 링 + 실행 버튼, 오른쪽 분류 카드 줄.
/// 상태(시작 전 · 스캔 중 · 결과 · 정리 중 · 완료)마다 같은 자리를 다른 내용으로 채운다.
struct SmartScanView: View {
    @Environment(SmartScanModel.self) private var model
    @Environment(DiskModel.self) private var disk
    @State private var confirmClean = false

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            ScreenHeader(title: "스마트 스캔", subtitle: subtitle) { headerButton }
            GeometryReader { geo in
                let heroWidth = min(400, max(250, geo.size.width * 0.37))
                let ringSize = min(Theme.Size.ringMax, max(Theme.Size.ringMin, min(heroWidth - 30, geo.size.height - 150)))
                HStack(alignment: .top, spacing: geo.size.width < 760 ? Theme.Space.xl : Theme.Space.xxl) {
                    SmartScanHero(ringSize: ringSize, onClean: { confirmClean = true })
                        .frame(width: heroWidth)
                    rightColumn
                        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
                }
            }
        }
        // 아주 높은 창에서는 위아래로 너무 비지 않게 가운데로 모은다
        .frame(maxHeight: 860)
        .mainContainer()
        .onAppear {
            if LaunchOptions.autoScan, model.phase == .idle, model.result == nil { model.startScan() }
        }
        .onChange(of: model.phase) { _, phase in
            if phase == .results || phase == .done { disk.refresh() }
            if phase == .results, LaunchOptions.previewSheet == "confirm", LaunchOptions.previewState == nil {
                confirmClean = true
            }
        }
        .sheet(isPresented: $confirmClean) {
            CleanConfirmSheet(onCancel: { confirmClean = false }, onConfirm: {
                confirmClean = false
                model.clean()
            })
            .environment(model)
        }
    }

    private var subtitle: String {
        switch model.phase {
        case .idle: return "캐시 · 로그 · 휴지통을 훑어 비울 수 있는 공간을 찾아요"
        case .scanning: return "훑어보는 중이에요 · 아무것도 지우지 않아요"
        case .results:
            guard let result = model.result else { return "" }
            let when = Date().timeIntervalSince(result.scannedAt) < 90 ? "방금 스캔" : "\(result.scannedAt.formatted(date: .omitted, time: .shortened))에 스캔"
            if let d = model.scanDuration { return "\(when) · \(max(1, Int(d.rounded())))초 걸렸어요" }
            return when
        case .cleaning: return "정리하는 중이에요 · 창을 닫지 마세요"
        case .done: return "정리를 마쳤어요"
        }
    }

    @ViewBuilder
    private var headerButton: some View {
        switch model.phase {
        case .results, .done:
            Button { model.startScan() } label: { Label("다시 스캔", systemImage: "arrow.clockwise") }
                .buttonStyle(GhostButtonStyle())
                .help("다시 스캔 (⌘R)")
        default:
            EmptyView()
        }
    }

    @ViewBuilder
    private var rightColumn: some View {
        switch model.phase {
        case .idle: IdleCategoryList()
        case .scanning: ScanningCategoryList()
        case .results: ResultCategoryList()
        case .cleaning, .done: CleanSummaryList()
        }
    }
}

// MARK: - 왼쪽: 링과 버튼

private struct SmartScanHero: View {
    @Environment(SmartScanModel.self) private var model
    let ringSize: CGFloat
    let onClean: () -> Void
    /// 결과 링이 그려진 정도(0 → 1)
    @State private var reveal = 0.0

    var body: some View {
        VStack(spacing: 0) {
            ZStack {
                ring
                center
                    .frame(width: ringSize - 60)
            }
            .frame(width: ringSize, height: ringSize)
            .padding(.top, 8)
            bottom
                .padding(.top, 26)
        }
        .frame(maxWidth: .infinity)
        .onAppear { revealIfNeeded() }
        .onChange(of: model.phase) { _, _ in revealIfNeeded() }
    }

    private func revealIfNeeded() {
        guard model.phase == .results || model.phase == .done else {
            reveal = 0
            return
        }
        guard reveal < 1 else { return }
        reveal = 0
        withMotion(Theme.Motion.reveal) { reveal = 1 }
    }

    @ViewBuilder
    private var ring: some View {
        switch model.phase {
        case .idle:
            ZStack {
                DonutRing(segments: [])
                // 빈 링 안쪽 점선 테두리
                Circle()
                    .stroke(Color.white.opacity(0.08), style: StrokeStyle(lineWidth: 1, dash: [3, 5]))
                    .padding(Theme.Size.ringStroke + 10)
            }
        case .scanning:
            ProgressRing(fraction: model.scanFraction)
        case .results:
            DonutRing(segments: segments, reveal: reveal)
                .motion(Theme.Motion.spring, value: segments)
        case .cleaning:
            ProgressRing(fraction: model.cleanFraction)
        case .done:
            CompleteRing(fraction: reveal)
        }
    }

    private var segments: [RingSegment] {
        var list = model.order.map { c in
            RingSegment(id: c.rawValue, value: Double(model.selectedSize(in: c)), color: CategoryStyle.of(c).tint)
        }
        let rest = model.removableSize - model.selectedSize
        list.append(RingSegment(id: "unselected", value: Double(max(0, rest)), color: P.unselected))
        return list
    }

    @ViewBuilder
    private var center: some View {
        switch model.phase {
        case .idle:
            VStack(spacing: 10) {
                Image(systemName: "sparkles")
                    .font(.system(size: 40, weight: .medium))
                    .foregroundStyle(P.accentGradientDiagonal)
                    .shadow(color: P.teal.opacity(0.4), radius: 12)
                Text("얼마나 비울 수 있을까요?")
                    .font(.system(size: 16, weight: .bold))
                    .foregroundStyle(P.text)
                Text("버튼 하나로 훑어봐요")
                    .font(F.heroCaption)
                    .foregroundStyle(P.textSecondary)
            }
            .multilineTextAlignment(.center)
        case .scanning:
            VStack(spacing: 2) {
                Text("찾았어요").font(F.heroCaption).foregroundStyle(P.textSecondary)
                CountingBytes(bytes: Double(model.foundBytes), numberFont: .system(size: ringSize * 0.19, weight: .heavy).monospacedDigit())
                    .motion(.easeOut(duration: 0.5), value: model.foundBytes)
                Text(model.scanningCategory.map { "\($0.title) 살펴보는 중" } ?? "준비 중")
                    .font(F.heroNote)
                    .foregroundStyle(P.teal)
                    .lineLimit(1)
                    .contentTransition(.opacity)
                    .motion(Theme.Motion.snappy, value: model.scanningCategory)
            }
            .accessibilityElement(children: .combine)
        case .results:
            VStack(spacing: 2) {
                Text(model.selectedSizeIsUpperBound ? "최대로 비울 수 있어요" : "지금 비울 수 있어요").font(F.heroCaption).foregroundStyle(P.textSecondary)
                CountingBytes(bytes: Double(model.selectedSize) * reveal,
                              numberFont: .system(size: min(62, ringSize * 0.22), weight: .heavy).monospacedDigit())
                    .motion(Theme.Motion.spring, value: model.selectedSize)
                    .minimumScaleFactor(0.6)
                resultNote
            }
            .accessibilityElement(children: .combine)
        case .cleaning:
            VStack(spacing: 2) {
                Text("정리하는 중이에요").font(F.heroCaption).foregroundStyle(P.textSecondary)
                HStack(alignment: .firstTextBaseline, spacing: 3) {
                    Text("\(Int((model.cleanFraction * 100).rounded()))")
                        .font(.system(size: min(62, ringSize * 0.22), weight: .heavy).monospacedDigit())
                        .tracking(-2)
                        .contentTransition(.numericText(value: model.cleanFraction))
                        .motion(Theme.Motion.snappy, value: model.cleanFraction)
                    Text("%").font(F.heroUnit).foregroundStyle(P.text.opacity(0.75))
                }
                Text("\(model.cleanedSummary.contains { $0.category == .simulatorRuntimes } ? "최대 " : "")\(shortBytes(model.cleanTotalBytes)) 비우는 중")
                    .font(F.heroNote)
                    .foregroundStyle(P.teal)
            }
            .accessibilityElement(children: .combine)
        case .done:
            VStack(spacing: 2) {
                Image(systemName: "checkmark.circle.fill")
                    .font(.system(size: 20, weight: .bold))
                    .foregroundStyle(P.teal)
                    .padding(.bottom, 2)
                CountingBytes(bytes: Double(model.lastReport?.freedBytes ?? 0) * reveal,
                              numberFont: .system(size: min(62, ringSize * 0.22), weight: .heavy).monospacedDigit())
                    .minimumScaleFactor(0.6)
                Text("비웠어요")
                    .font(.system(size: 17, weight: .heavy))
                    .foregroundStyle(P.text)
            }
            .accessibilityElement(children: .combine)
        }
    }

    @ViewBuilder
    private var resultNote: some View {
        let count = model.selectedItems.count
        if count == 0 {
            Text("정리할 항목을 골라 주세요").font(F.heroNote).foregroundStyle(P.textSecondary)
        } else if model.includesCaution {
            Text("고른 항목 \(count)개 · 주의 포함").font(F.heroNote).foregroundStyle(P.amberText)
        } else {
            Text("안전한 항목 \(count)개").font(F.heroNote).foregroundStyle(P.teal)
        }
    }

    @ViewBuilder
    private var bottom: some View {
        switch model.phase {
        case .idle:
            VStack(spacing: 12) {
                Button { model.startScan() } label: {
                    Label("스캔 시작", systemImage: "magnifyingglass")
                }
                .buttonStyle(PrimaryButtonStyle())
                .keyboardShortcut(.defaultAction)
                .accessibilityHint("캐시 · 로그 · 휴지통을 훑어 비울 수 있는 용량을 찾습니다. 아무것도 지우지 않습니다.")
                hint("스캔은 아무것도 지우지 않아요")
                if let error = model.errorMessage {
                    NoticeCard(tone: .danger, symbol: "exclamationmark.triangle", title: "스캔하지 못했어요", message: error)
                }
            }
        case .scanning:
            VStack(spacing: 12) {
                Button { model.cancel() } label: { Label("스캔 취소", systemImage: "xmark") }
                    .buttonStyle(GhostButtonStyle(height: 44, prominent: true, expand: true))
                    .keyboardShortcut(.cancelAction)
                    .frame(width: 180)
                hint("스캔은 아무것도 지우지 않아요")
            }
            .frame(height: Theme.Size.cta + 40, alignment: .top)
        case .results:
            VStack(spacing: 12) {
                Button(action: onClean) {
                    HStack(spacing: 9) {
                        SweepGlyph().stroke(P.onAccent, style: StrokeStyle(lineWidth: 2.3, lineCap: .round)).frame(width: 20, height: 20)
                        Text("\(AppIdentity.displayName) 정리하기")
                    }
                }
                .buttonStyle(PrimaryButtonStyle())
                .disabled(model.selection.isEmpty)
                .keyboardShortcut(.defaultAction)
                .accessibilityLabel("\(AppIdentity.displayName) 정리하기, \(shortBytes(model.selectedSize))")
                .accessibilityHint("지우기 전에 확인 창을 띄웁니다")
                hint(model.selection.isEmpty ? "오른쪽에서 정리할 분류를 켜 주세요"
                     : model.includesCaution ? "주의 항목이 들어 있어요 · 지우기 전에 한 번 더 보여 드려요"
                     : "지워도 저절로 다시 만들어지는 것만 골랐어요")
            }
        case .cleaning:
            hint("캐시 · 로그는 바로 지우고, 못 지운 것은 건너뛰어요")
                .frame(height: Theme.Size.cta + 40, alignment: .top)
        case .done:
            VStack(spacing: 12) {
                Button { model.startScan() } label: { Label("다시 스캔", systemImage: "arrow.clockwise") }
                    .buttonStyle(PrimaryButtonStyle())
                    .keyboardShortcut(.defaultAction)
                hint(doneHint)
            }
        }
    }

    private var doneHint: String {
        guard let report = model.lastReport else { return "" }
        if report.skippedCount > 0 { return "\(report.processedCount)개 정리 · 건너뜀 \(report.skippedCount)개" }
        return "\(report.processedCount)개를 모두 정리했어요"
    }

    private func hint(_ text: String) -> some View {
        Text(text)
            .font(.system(size: 12))
            .foregroundStyle(P.text.opacity(0.48))
            .multilineTextAlignment(.center)
            .lineLimit(2)
            .frame(maxWidth: .infinity)
    }
}

// MARK: - 오른쪽: 시작 전

/// 무엇을 찾는지 미리 보여 주는 줄(스캔 전)
private struct IdleCategoryList: View {
    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: Theme.Space.rowGap) {
                Text("이런 것을 찾아요")
                    .font(F.sectionLabel)
                    .tracking(0.4)
                    .foregroundStyle(P.textTertiary)
                    .padding(.leading, 4)
                    .padding(.bottom, 2)
                ForEach(JunkCategory.scanOrder) { category in
                    CategoryShell(category: category, dim: false) {
                        idleTrailing(category)
                    }
                }
            }
            .padding(.bottom, 20)
        }
        .scrollIndicators(.never)
        .fadeBottomEdge()
    }

    @ViewBuilder
    private func idleTrailing(_ category: JunkCategory) -> some View {
        switch category {
        case .developerCaches, .trash:
            Text("직접 골라요").font(F.caption).foregroundStyle(P.amberText.opacity(0.85))
        case .docker:
            Text("보여 주기만").font(F.caption).foregroundStyle(P.textTertiary)
        default:
            Text("기본으로 골라요").font(F.caption).foregroundStyle(P.teal.opacity(0.85))
        }
    }
}

/// 분류 줄의 공통 틀(칩 + 이름 + 설명 + 오른쪽)
private struct CategoryShell<Trailing: View>: View {
    let category: JunkCategory
    var subtitle: String?
    var dim = false
    var highlighted = false
    var badge: Badge?
    @ViewBuilder var trailing: () -> Trailing

    var body: some View {
        let style = CategoryStyle.of(category)
        HStack(spacing: 13) {
            IconChip(symbol: style.symbol, color: style.tint, iconColor: style.iconColor, dim: dim)
            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 7) {
                    Text(category.title).font(F.rowTitle).tracking(-0.15).foregroundStyle(P.text).lineLimit(1).fixedSize()
                    if let badge { badge }
                }
                Text(subtitle ?? CategoryStyle.subtitle(category))
                    .font(F.rowSubtitle)
                    .foregroundStyle(P.textSecondary)
                    .lineLimit(1)
                    .truncationMode(.tail)
            }
            .layoutPriority(1)
            Spacer(minLength: 8)
            trailing()
        }
        .padding(.leading, 13)
        .padding(.trailing, 16)
        .frame(height: Theme.Size.rowHeight)
        .glassCard(dim: dim, highlighted: highlighted)
    }
}

// MARK: - 오른쪽: 스캔 중

private struct ScanningCategoryList: View {
    @Environment(SmartScanModel.self) private var model

    var body: some View {
        ScrollView {
            VStack(spacing: Theme.Space.rowGap) {
                ForEach(JunkCategory.scanOrder) { category in
                    let isCurrent = model.scanningCategory == category
                    let isDone = model.scannedCategories.contains(category)
                    CategoryShell(category: category,
                                  subtitle: isCurrent ? "\(model.scanningName) 재는 중" : nil,
                                  dim: !isCurrent && !isDone,
                                  highlighted: isCurrent) {
                        trailing(category, isCurrent: isCurrent, isDone: isDone)
                    }
                    .opacity(isCurrent || isDone ? 1 : 0.6)
                    .motion(Theme.Motion.spring, value: isCurrent)
                }
            }
            .padding(.bottom, 20)
        }
        .scrollIndicators(.never)
        .fadeBottomEdge()
    }

    @ViewBuilder
    private func trailing(_ category: JunkCategory, isCurrent: Bool, isDone: Bool) -> some View {
        let bytes = model.foundByCategory[category] ?? 0
        HStack(spacing: 10) {
            if bytes > 0 {
                SizeText(bytes: bytes, dim: !isCurrent && !isDone)
                    .contentTransition(.numericText(value: Double(bytes)))
                    .motion(.easeOut(duration: 0.3), value: bytes)
            } else if isDone {
                Text("없어요").font(F.caption).foregroundStyle(P.textTertiary)
            } else if !isCurrent {
                Text("기다리는 중").font(F.caption).foregroundStyle(P.textTertiary)
            }
            ZStack {
                if isCurrent {
                    Spinner(size: 16)
                } else if isDone {
                    Image(systemName: "checkmark.circle.fill")
                        .font(.system(size: 16))
                        .foregroundStyle(bytes > 0 ? P.teal : P.textTertiary)
                        .transition(.scale.combined(with: .opacity))
                } else {
                    Circle().strokeBorder(Color.white.opacity(0.12), lineWidth: 1.5).frame(width: 16, height: 16)
                }
            }
            .frame(width: 40)
        }
    }
}

// MARK: - 오른쪽: 결과

private struct ResultCategoryList: View {
    @Environment(SmartScanModel.self) private var model
    @Environment(DiskModel.self) private var disk

    var body: some View {
        ScrollView {
            LazyVStack(spacing: Theme.Space.rowGap) {
                if let result = model.result {
                    if result.items.isEmpty && result.unreadable.isEmpty {
                        EmptyStateView(symbol: "checkmark.seal", title: "정리할 게 없어요",
                                       message: "캐시 · 로그 · 휴지통이 모두 깨끗해요. 나중에 다시 스캔해 보세요.")
                            .frame(minHeight: 360)
                    }
                    ForEach(model.order) { category in
                        CategoryRow(category: category)
                    }
                    if !result.unreadable.isEmpty {
                        PermissionRow(paths: result.unreadable)
                    }
                    ForEach(result.items(in: .docker)) { item in
                        DockerRow(item: item)
                    }
                }
            }
            .padding(.bottom, 20)
        }
        .scrollIndicators(.never)
        .fadeBottomEdge()
    }
}

/// 분류 한 줄: 누르면 항목 목록이 펼쳐지고, 스위치로 분류 전체를 켜고 끈다
private struct CategoryRow: View {
    @Environment(SmartScanModel.self) private var model
    let category: JunkCategory
    @State private var hovering = false

    private var items: [JunkItem] { model.result?.items(in: category) ?? [] }
    private var isExpanded: Bool { model.expanded.contains(category) }

    var body: some View {
        let state = model.state(of: category)
        let style = CategoryStyle.of(category)
        let total = model.totalSize(of: category)
        VStack(spacing: 0) {
            HStack(spacing: 13) {
                Button {
                    withMotion { model.toggleExpanded(category) }
                } label: {
                    HStack(spacing: 13) {
                        IconChip(symbol: style.symbol, color: style.tint, iconColor: style.iconColor, dim: state == .off)
                        VStack(alignment: .leading, spacing: 3) {
                            HStack(spacing: 7) {
                                Text(category.title).font(F.rowTitle).tracking(-0.15).foregroundStyle(P.text).lineLimit(1).fixedSize()
                                if items.contains(where: { $0.safety == .caution }) { Badge(text: "주의", tone: .warning) }
                            }
                            Text(subtitle(state))
                                .font(F.rowSubtitle)
                                .foregroundStyle(state == .mixed ? P.teal.opacity(0.9) : P.textSecondary)
                                .lineLimit(1)
                        }
                        .layoutPriority(1)
                        Spacer(minLength: 8)
                        Image(systemName: "chevron.down")
                            .font(.system(size: 11, weight: .bold))
                            .foregroundStyle(P.text.opacity(hovering || isExpanded ? 0.55 : 0.0))
                            .rotationEffect(.degrees(isExpanded ? 180 : 0))
                        SizeText(bytes: total, dim: state == .off,
                                 prefix: category == .simulatorRuntimes && total > 0 ? "최대" : nil)
                            .padding(.trailing, 6)
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("\(category.title), \(category == .simulatorRuntimes && total > 0 ? "최대 " : "")\(shortBytes(total))")
                .accessibilityValue(isExpanded ? "펼침" : "접힘")
                .accessibilityHint("항목 목록을 \(isExpanded ? "접습니다" : "펼칩니다")")

                Toggle("\(category.title) 정리", isOn: Binding(
                    get: { state != .off },
                    set: { model.setCategory(category, on: $0) }
                ))
                .toggleStyle(GlowToggleStyle(mixed: state == .mixed))
                .disabled(model.removableItems(in: category).isEmpty)
            }
            .padding(.leading, 13)
            .padding(.trailing, 16)
            .frame(height: Theme.Size.rowHeight)

            if isExpanded {
                Rectangle().fill(P.divider).frame(height: 1).padding(.horizontal, 14)
                VStack(spacing: 0) {
                    ForEach(items) { item in
                        JunkItemRow(item: item)
                    }
                }
                .padding(.vertical, 6)
                .transition(.opacity.combined(with: .move(edge: .top)))
            }
        }
        .glassCard(dim: state == .off, hoverable: true)
        .clipShape(RoundedRectangle(cornerRadius: Theme.Radius.card, style: .continuous))
        .onHover { hovering = $0 }
    }

    private func subtitle(_ state: SmartScanModel.CategoryState) -> String {
        if state == .mixed {
            return "\(items.count)개 중 \(model.selectedCount(in: category))개 골랐어요"
        }
        return CategoryStyle.subtitle(category, items: items)
    }
}

/// 펼친 분류 안의 항목 한 줄
private struct JunkItemRow: View {
    @Environment(SmartScanModel.self) private var model
    let item: JunkItem
    @State private var hovering = false

    var body: some View {
        let isOn = model.selection.contains(item.id)
        HStack(spacing: 12) {
            RoundCheck(isOn: isOn, label: displayName) { model.toggle(item) }
                .disabled(!item.isRemovable)
                .opacity(item.isRemovable ? 1 : 0.3)
                .help(item.isRemovable ? "" : (item.simulator?.protectionReason ?? "지울 수 없는 항목"))
            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 6) {
                    Text(displayName).font(F.itemTitle).foregroundStyle(P.text.opacity(isOn ? 0.95 : 0.7)).lineLimit(1)
                    if item.safety == .caution { Badge(text: "주의", tone: .warning) }
                    if item.simulator?.isInUse == true { Badge(text: "사용 중", tone: .info) }
                }
                Text(item.note ?? item.displayPath)
                    .font(F.itemDetail)
                    .foregroundStyle(P.textTertiary)
                    .lineLimit(item.simulator == nil ? 1 : 3)
                    .truncationMode(.middle)
                    .help(item.note ?? item.displayPath)
            }
            Spacer(minLength: 8)
            Text(item.simulator != nil && item.simulator?.sizeBytes == nil ? "용량 정보 없음"
                 : item.sizeIsUpperBound ? "최대 \(shortBytes(item.size))" : shortBytes(item.size))
                .font(F.itemSize)
                .foregroundStyle(P.text.opacity(isOn ? 0.85 : 0.5))
        }
        .padding(.leading, 22)
        .padding(.trailing, 26)
        .padding(.vertical, 7)
        .background(Color.white.opacity(hovering ? 0.035 : 0))
        .contentShape(Rectangle())
        .onTapGesture { withMotion(Theme.Motion.snappy) { model.toggle(item) } }
        .onHover { hovering = $0 }
        .contextMenu {
            if item.simulator == nil { Button("Finder에서 보기") {
                SystemActions.revealInFinder(item.targets.prefix(1).map { URL(fileURLWithPath: $0).deletingLastPathComponent() })
            } }
        }
    }

    /// 번들 ID 폴더면 설치된 앱 이름을 보여 준다
    private var displayName: String {
        guard item.category == .userCaches, item.name.contains("."),
              let url = SystemActions.appURL(bundleIdentifier: item.name) else { return item.name }
        return url.deletingPathExtension().lastPathComponent
    }
}

/// 권한이 없어 읽지 못한 곳
private struct PermissionRow: View {
    let paths: [String]

    var body: some View {
        HStack(spacing: 13) {
            IconChip(symbol: "lock", color: P.slate, dim: true)
            VStack(alignment: .leading, spacing: 3) {
                Text(title).font(F.rowTitle).foregroundStyle(P.text).lineLimit(1)
                Text("전체 디스크 접근 권한이 필요해요").font(F.rowSubtitle).foregroundStyle(P.textSecondary).lineLimit(1)
            }
            .layoutPriority(1)
            Spacer(minLength: 8)
            Button("권한 주기 ›") { SystemActions.openFullDiskAccessSettings() }
                .buttonStyle(LinkButtonStyle())
                .padding(.trailing, 4)
                .help("시스템 설정 › 개인정보 보호 및 보안 › 전체 디스크 접근 권한에서 \(AppIdentity.displayName)를 켠 뒤 다시 스캔하세요.")
        }
        .padding(.leading, 13)
        .padding(.trailing, 16)
        .frame(height: Theme.Size.rowHeight)
        .glassCard(dim: true)
        .help(paths.joined(separator: "\n"))
    }

    private var title: String {
        var names: [String] = []
        for path in paths {
            let name: String
            if path.hasSuffix("/.Trash") { name = "휴지통" }
            else if path.contains("com.apple.Safari") { name = "Safari 캐시" }
            else if path.contains("com.docker.docker") { name = "Docker 데이터" }
            else { name = (path as NSString).lastPathComponent }
            if !names.contains(name) { names.append(name) }
        }
        if names.count > 2 { return names.prefix(2).joined(separator: " · ") + " 외 \(names.count - 2)곳" }
        return names.joined(separator: " · ")
    }
}

/// Docker 데이터(보여 주기만)
private struct DockerRow: View {
    let item: JunkItem

    var body: some View {
        CategoryShell(category: .docker, dim: true, badge: Badge(text: "안내만", tone: .info)) {
            HStack(spacing: 12) {
                if let url = SystemActions.appURL(bundleIdentifier: "com.docker.docker") {
                    Button("열기 ›") { NSWorkspace.shared.open(url) }
                        .buttonStyle(LinkButtonStyle())
                        .help("Docker Desktop을 열어 직접 정리하세요")
                }
                SizeText(bytes: item.size, dim: true).padding(.trailing, 4)
            }
        }
        .help(item.note ?? "")
    }
}

// MARK: - 오른쪽: 정리 중 · 완료

private struct CleanSummaryList: View {
    @Environment(SmartScanModel.self) private var model

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: Theme.Space.rowGap) {
                Text(model.phase == .cleaning ? "정리하는 것" : "정리한 것")
                    .font(F.sectionLabel)
                    .tracking(0.4)
                    .foregroundStyle(P.textTertiary)
                    .padding(.leading, 4)
                    .padding(.bottom, 2)
                ForEach(model.cleanedSummary, id: \.category) { entry in
                    CategoryShell(category: entry.category, subtitle: "항목 \(entry.count)개") {
                        HStack(spacing: 12) {
                            if !entry.measured {
                                Text("측정 못 함").font(F.itemSize).foregroundStyle(P.textSecondary)
                            } else {
                                // 정리 중에는 simctl이 알려 준 최대치, 끝나면 디스크 여유로 잰 실제 확보량
                                SizeText(bytes: entry.bytes,
                                         prefix: model.phase == .cleaning && entry.category == .simulatorRuntimes && entry.bytes > 0 ? "최대" : nil)
                            }
                            ZStack {
                                if model.phase == .cleaning {
                                    Spinner(size: 16)
                                } else {
                                    Image(systemName: "checkmark.circle.fill")
                                        .font(.system(size: 17))
                                        .foregroundStyle(P.teal)
                                }
                            }
                            .frame(width: 40)
                        }
                    }
                }
                if model.phase == .done, let report = model.lastReport {
                    if report.simulatorFreedMuchLessThanReported, let measured = report.simulatorMeasuredBytes {
                        NoticeCard(tone: .info, symbol: "externaldrive.badge.questionmark",
                                   title: "시뮬레이터는 표시보다 적게 비워졌어요",
                                   message: "simctl이 알려 준 최대 \(shortBytes(report.simulatorReportedBytes)) 중 \(shortBytes(measured))만 늘었어요. "
                                       + CleanReport.simulatorAssetsNoticeKO)
                            .padding(.top, 6)
                    }
                    if !report.notes.isEmpty {
                        NoticeCard(tone: .info, symbol: "info.circle", title: "알려 드려요",
                                   message: report.notes.joined(separator: "\n"))
                            .padding(.top, 6)
                    }
                    Group {
                        if report.skippedCount > 0 {
                            SkippedList(skipped: report.skipped)
                        } else {
                            NoticeCard(tone: .success, symbol: "checkmark", title: "건너뛴 항목 없이 모두 정리했어요",
                                       message: doneMessage)
                        }
                    }
                    .padding(.top, 6)
                }
            }
            .padding(.bottom, 20)
        }
        .scrollIndicators(.never)
        .fadeBottomEdge()
    }
}

private extension CleanSummaryList {
    /// 정리한 것에 맞는 뒷말. 시뮬레이터는 캐시처럼 저절로 다시 생기지 않는다.
    var doneMessage: String {
        let selected = model.cleanedSummary.map(\.category)
        var lines: [String] = []
        if selected.contains(where: { $0 != .simulatorRuntimes }) {
            lines.append("앱이 필요할 때 캐시를 다시 만들어요.")
        }
        if selected.contains(.simulatorRuntimes) {
            lines.append("시뮬레이터 런타임은 Xcode 설정 > Components에서 다시 받을 수 있고, 기기는 Xcode에서 새로 만들 수 있어요.")
        }
        return lines.joined(separator: "\n")
    }
}

// MARK: - 정리 전 확인

private struct CleanConfirmSheet: View {
    @Environment(SmartScanModel.self) private var model
    let onCancel: () -> Void
    let onConfirm: () -> Void

    var body: some View {
        ConfirmSheet(symbol: "sparkles", title: title,
                     confirmTitle: "정리하기", onCancel: onCancel, onConfirm: onConfirm) {
            VStack(alignment: .leading, spacing: 14) {
                VStack(spacing: 0) {
                    ForEach(Array(selectedCategories.enumerated()), id: \.element) { index, category in
                        let style = CategoryStyle.of(category)
                        HStack(spacing: 11) {
                            IconChip(symbol: style.symbol, color: style.tint, iconColor: style.iconColor, size: 28)
                            Text(category.title).font(F.bodyStrong).foregroundStyle(P.text)
                            Text("\(model.selectedCount(in: category))개").font(F.caption).foregroundStyle(P.textTertiary)
                            Spacer()
                            SizeText(bytes: model.selectedSize(in: category), font: .system(size: 14, weight: .bold).monospacedDigit(), unitFont: .system(size: 10.5, weight: .semibold),
                                     prefix: category == .simulatorRuntimes && model.selectedSize(in: category) > 0 ? "최대" : nil)
                        }
                        .padding(.vertical, 8)
                        if index < selectedCategories.count - 1 {
                            Rectangle().fill(P.divider).frame(height: 1)
                        }
                    }
                }
                .padding(.horizontal, 14)
                .padding(.vertical, 4)
                .glassCard()

                if !simulatorItems.isEmpty {
                    // 시뮬레이터는 무엇을 지우는지 버전 · 빌드까지 하나하나 보여 준다
                    VStack(alignment: .leading, spacing: 0) {
                        ForEach(Array(simulatorItems.enumerated()), id: \.element.id) { index, item in
                            HStack(alignment: .firstTextBaseline, spacing: 10) {
                                Text(item.name).font(F.bodyStrong).foregroundStyle(P.text).lineLimit(1)
                                Spacer(minLength: 8)
                                Text(item.simulator?.sizeBytes == nil ? "용량 정보 없음" : "최대 \(shortBytes(item.size))")
                                    .font(F.caption).foregroundStyle(P.textSecondary)
                            }
                            .padding(.vertical, 7)
                            if index < simulatorItems.count - 1 {
                                Rectangle().fill(P.divider).frame(height: 1)
                            }
                        }
                    }
                    .padding(.horizontal, 14)
                    .padding(.vertical, 2)
                    .glassCard()
                }

                VStack(spacing: 6) {
                    if model.includesTrash {
                        SheetNote(tone: .danger, symbol: "trash.fill",
                                  text: "휴지통 비우기가 들어 있어요. 휴지통의 파일은 영구히 지워지고 되돌릴 수 없어요.")
                    }
                    if model.includesCaution {
                        SheetNote(tone: .warning, symbol: "exclamationmark.triangle.fill",
                                  text: "'주의' 항목이 들어 있어요. 지운 뒤 다시 내려받아야 할 수 있어요.")
                    }
                    if simulatorItems.contains(where: { $0.simulator?.unavailableDevices == nil }) {
                        SheetNote(tone: .warning, symbol: "iphone",
                                  text: "시뮬레이터 런타임은 지우면 다시 받는 데 오래 걸려요. 파일을 직접 지우지 않고 Xcode(xcrun simctl)에 지우기를 맡겨요.")
                        SheetNote(tone: .neutral, symbol: "gauge.with.dots.needle.33percent",
                                  text: "런타임 용량은 simctl이 알려 준 최대치예요. Apple 원본 파일이 남으면 실제로는 덜 비워질 수 있어요. 비운 양은 정리 전후 디스크 여유로 재서 알려 드려요.")
                    }
                    if simulatorItems.contains(where: { $0.simulator?.unavailableDevices != nil }) {
                        SheetNote(tone: .warning, symbol: "iphone.slash",
                                  text: "지원 끝난 시뮬레이터 기기와 그 안의 앱 데이터를 Xcode(xcrun simctl delete unavailable)로 지워요. 미리 알 수 있는 용량은 없어요.")
                    }
                    if model.selectedItems.contains(where: { $0.category != .simulatorRuntimes }) {
                        SheetNote(tone: .neutral, symbol: "bolt.fill",
                                  text: "캐시 · 로그는 휴지통을 거치지 않고 바로 지워요. 앱이 필요할 때 다시 만들어요.")
                    }
                    if model.includesBrowser {
                        SheetNote(tone: .neutral, symbol: "globe",
                                  text: "브라우저를 닫은 뒤 정리하면 더 많이 지울 수 있어요.")
                    }
                    SheetNote(tone: .neutral, symbol: "arrow.uturn.right",
                              text: "지울 수 없는 항목은 건너뛰고 끝난 뒤 알려 드려요.")
                }
            }
        }
    }

    /// 런타임 크기는 최대치라 "최대"를 붙이고, 용량을 모르는 것(지원 끝난 기기)만 골랐으면 개수로 묻는다.
    private var title: String {
        if model.selectedSize == 0 { return "\(model.selectedItems.count)개 항목을 정리할까요?" }
        return "\(model.selectedSizeIsUpperBound ? "최대 " : "")\(shortBytes(model.selectedSize))를 정리할까요?"
    }

    private var selectedCategories: [JunkCategory] {
        model.order.filter { model.selectedCount(in: $0) > 0 }
    }

    private var simulatorItems: [JunkItem] {
        model.selectedItems.filter { $0.category == .simulatorRuntimes }
    }
}
