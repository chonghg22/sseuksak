import SseuksakCore
import SwiftUI

struct SmartScanView: View {
    @Environment(SmartScanModel.self) private var model
    @Environment(DiskModel.self) private var disk
    @State private var confirmClean = false

    var body: some View {
        Group {
            switch model.phase {
            case .idle: idle
            case .scanning, .cleaning: working
            case .results: results
            }
        }
        .navigationTitle("스마트 스캔")
        .onAppear {
            if LaunchOptions.autoScan, model.phase == .idle, model.result == nil { model.startScan() }
        }
        .onChange(of: model.phase) { _, phase in
            if phase == .results { disk.refresh() }
        }
        .alert(confirmTitle, isPresented: $confirmClean) {
            Button("정리", role: .destructive) { model.clean() }
            Button("취소", role: .cancel) {}
        } message: {
            Text(confirmMessage)
        }
    }

    // MARK: - 처음 화면

    private var idle: some View {
        VStack(spacing: 22) {
            Spacer()
            ZStack {
                Circle()
                    .fill(LinearGradient(colors: [.teal, .blue], startPoint: .topLeading, endPoint: .bottomTrailing))
                    .frame(width: 112, height: 112)
                    .shadow(color: .blue.opacity(0.25), radius: 12, y: 6)
                Image(systemName: "sparkles")
                    .font(.system(size: 48, weight: .medium))
                    .foregroundStyle(.white)
            }
            VStack(spacing: 8) {
                Text("한 번에 훑어보고, 고른 것만 정리합니다")
                    .font(.title2.weight(.semibold))
                Text("캐시 · 로그 · 휴지통 · 개발 도구 캐시 · 브라우저 캐시 · 업데이트 잔여물을 찾아\n얼마나 비울 수 있는지 보여 드립니다. 스캔은 아무것도 지우지 않습니다.")
                    .multilineTextAlignment(.center)
                    .foregroundStyle(.secondary)
            }
            if let space = disk.space { DiskSummary(space: space).frame(maxWidth: 460) }
            Button {
                model.startScan()
            } label: {
                Label("스캔 시작", systemImage: "magnifyingglass")
                    .frame(minWidth: 140)
            }
            .controlSize(.large)
            .buttonStyle(.borderedProminent)
            .keyboardShortcut(.defaultAction)
            if let error = model.errorMessage {
                Text(error).foregroundStyle(.red).font(.callout)
            }
            Spacer()
        }
        .padding(32)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    // MARK: - 진행 중

    private var working: some View {
        VStack(spacing: 18) {
            Spacer()
            ProgressView(value: max(0, min(1, model.progress.fraction))) {
                Text(model.phase == .cleaning ? "정리하는 중…" : "스캔하는 중…")
                    .font(.title3.weight(.semibold))
            } currentValueLabel: {
                Text(model.progress.message)
                    .lineLimit(1)
                    .truncationMode(.middle)
            }
            .frame(maxWidth: 460)
            if model.phase == .scanning {
                Button("취소") { model.cancel() }
                    .keyboardShortcut(.cancelAction)
            }
            Spacer()
        }
        .padding(32)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    // MARK: - 결과

    private var results: some View {
        VStack(spacing: 0) {
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    header
                    if let report = model.lastReport {
                        ReportBanner(title: "정리를 마쳤습니다", report: report) { model.lastReport = nil }
                    }
                    if let unreadable = model.result?.unreadable, !unreadable.isEmpty {
                        PermissionBanner(paths: unreadable)
                    }
                    ForEach(JunkCategory.allCases) { category in
                        if let items = model.result?.items(in: category), !items.isEmpty {
                            CategoryCard(category: category, items: items)
                        }
                    }
                    if model.result?.items.isEmpty == true {
                        ContentUnavailableView("정리할 것이 없습니다", systemImage: "checkmark.seal",
                                               description: Text("찾은 정크가 없습니다."))
                    }
                }
                .padding(20)
            }
            Divider()
            footer
        }
    }

    private var header: some View {
        HStack(alignment: .center, spacing: 16) {
            VStack(alignment: .leading, spacing: 4) {
                Text("정리할 수 있는 공간")
                    .font(.callout)
                    .foregroundStyle(.secondary)
                Text(formatBytes(model.result?.removableSize ?? 0))
                    .font(.system(size: 34, weight: .semibold, design: .rounded))
                if let date = model.result?.scannedAt {
                    Text("\(date.formatted(date: .omitted, time: .shortened))에 스캔함")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
            Spacer()
            if let space = disk.space { DiskSummary(space: space).frame(width: 320) }
        }
        .card()
    }

    private var footer: some View {
        HStack(spacing: 12) {
            Button {
                model.startScan()
            } label: {
                Label("다시 스캔", systemImage: "arrow.clockwise")
            }
            Spacer()
            VStack(alignment: .trailing, spacing: 2) {
                Text("\(model.selectedItems.count)개 선택")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                Text(formatBytes(model.selectedSize))
                    .font(.headline)
            }
            Button {
                confirmClean = true
            } label: {
                Label("정리하기", systemImage: "trash")
                    .frame(minWidth: 90)
            }
            .controlSize(.large)
            .buttonStyle(.borderedProminent)
            .disabled(model.selection.isEmpty)
        }
        .padding(.horizontal, 20)
        .padding(.vertical, 12)
        .background(.bar)
    }

    private var confirmTitle: String {
        "\(model.selectedItems.count)개 항목, \(formatBytes(model.selectedSize))를 지울까요?"
    }

    private var confirmMessage: String {
        var lines = ["캐시 · 로그는 휴지통을 거치지 않고 바로 지워지며 되돌릴 수 없습니다."]
        if model.includesTrash { lines.append("휴지통 비우기가 들어 있습니다. 휴지통의 파일은 영구히 지워집니다.") }
        if model.includesCaution { lines.append("'주의' 항목은 지운 뒤 다시 내려받아야 할 수 있습니다.") }
        lines.append("지울 수 없는 항목은 건너뜁니다.")
        return lines.joined(separator: "\n")
    }
}

/// 디스크 전체 · 사용 · 여유
struct DiskSummary: View {
    let space: DiskSpace

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            ProgressView(value: space.usedFraction)
                .tint(space.usedFraction > 0.9 ? .red : .accentColor)
            HStack {
                stat("전체", space.total)
                Spacer()
                stat("사용", space.used)
                Spacer()
                stat("여유", space.available)
            }
        }
    }

    private func stat(_ title: String, _ bytes: Int64) -> some View {
        VStack(alignment: .leading, spacing: 1) {
            Text(title).font(.caption).foregroundStyle(.secondary)
            Text(formatBytes(bytes)).font(.callout.monospacedDigit().weight(.medium))
        }
    }
}

/// 분류 하나(머리 + 펼치면 항목 목록)
struct CategoryCard: View {
    @Environment(SmartScanModel.self) private var model
    let category: JunkCategory
    let items: [JunkItem]

    private var isExpanded: Bool { model.expanded.contains(category) }
    private var total: Int64 { items.reduce(0) { $0 + $1.size } }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 12) {
                if category == .docker {
                    Image(systemName: "info.circle").foregroundStyle(.blue).frame(width: 18)
                } else {
                    TriStateCheckbox(state: model.state(of: category)) { model.toggle(category) }
                }
                Image(systemName: category.symbolName)
                    .font(.title3)
                    .foregroundStyle(.tint)
                    .frame(width: 26)
                VStack(alignment: .leading, spacing: 2) {
                    Text(category.title).font(.headline)
                    Text(category.summary).font(.caption).foregroundStyle(.secondary).lineLimit(2)
                }
                Spacer()
                VStack(alignment: .trailing, spacing: 2) {
                    Text(formatBytes(total)).font(.headline.monospacedDigit())
                    if category != .docker {
                        Text("\(formatBytes(model.selectedSize(in: category))) 선택")
                            .font(.caption.monospacedDigit())
                            .foregroundStyle(.secondary)
                    }
                }
                if category != .docker {
                Button {
                    withAnimation(.snappy) {
                        if isExpanded { model.expanded.remove(category) } else { model.expanded.insert(category) }
                    }
                } label: {
                    Image(systemName: "chevron.right")
                        .rotationEffect(.degrees(isExpanded ? 90 : 0))
                        .frame(width: 20, height: 20)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.borderless)
                .accessibilityLabel(isExpanded ? "접기" : "펼치기")
                }
            }
            .contentShape(Rectangle())

            if category == .docker, let item = items.first {
                DockerNote(item: item).padding(.top, 10)
            }

            if isExpanded && category != .docker {
                Divider().padding(.vertical, 10)
                LazyVStack(alignment: .leading, spacing: 0) {
                    ForEach(items) { item in
                        JunkItemRow(item: item)
                        if item.id != items.last?.id { Divider().padding(.leading, 30) }
                    }
                }
            }
        }
        .card()
    }
}

struct JunkItemRow: View {
    @Environment(SmartScanModel.self) private var model
    let item: JunkItem

    var body: some View {
        HStack(alignment: .top, spacing: 12) {
            if item.isRemovable {
                TriStateCheckbox(state: model.selection.contains(item.id) ? .on : .off) { model.toggle(item) }
                    .padding(.top, 1)
            } else {
                Color.clear.frame(width: 18, height: 18)
            }
            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 6) {
                    Text(displayName).font(.body)
                    SafetyBadge(safety: item.safety)
                }
                if let note = item.note {
                    Text(note).font(.caption).foregroundStyle(.secondary)
                }
                Text(item.displayPath)
                    .font(.caption2)
                    .foregroundStyle(.tertiary)
                    .lineLimit(1)
                    .truncationMode(.middle)
                    .textSelection(.enabled)
            }
            Spacer()
            Text(formatBytes(item.size))
                .font(.callout.monospacedDigit())
                .foregroundStyle(.secondary)
        }
        .padding(.vertical, 7)
        .contentShape(Rectangle())
        .onTapGesture { model.toggle(item) }
    }

    /// 번들 ID 폴더면 설치된 앱 이름을 함께 보여 준다
    private var displayName: String {
        guard item.category == .userCaches, item.name.contains("."),
              let url = SystemActions.appURL(bundleIdentifier: item.name) else { return item.name }
        let appName = url.deletingPathExtension().lastPathComponent
        return "\(appName) (\(item.name))"
    }
}

struct DockerNote: View {
    let item: JunkItem

    var body: some View {
        HStack(spacing: 10) {
            Text(item.note ?? "")
                .font(.callout)
                .foregroundStyle(.secondary)
            Spacer()
            if let url = SystemActions.appURL(bundleIdentifier: "com.docker.docker") {
                Button("Docker 열기") { NSWorkspace.shared.open(url) }
            }
        }
        .padding(10)
        .background(Color.blue.opacity(0.07), in: RoundedRectangle(cornerRadius: 8))
    }
}
