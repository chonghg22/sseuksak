import AppKit
import SseuksakCore
import SwiftUI

struct AppsView: View {
    @Environment(AppsModel.self) private var model

    var body: some View {
        @Bindable var model = model
        HStack(spacing: 0) {
            appList
                .frame(width: 290)
            Divider()
            detail
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .navigationTitle("앱 제거")
        .onAppear { model.load() }
    }

    private var appList: some View {
        @Bindable var model = model
        return VStack(spacing: 0) {
            HStack {
                Image(systemName: "magnifyingglass").foregroundStyle(.secondary)
                TextField("앱 검색", text: $model.search)
                    .textFieldStyle(.plain)
                Button {
                    model.reload()
                } label: {
                    Image(systemName: "arrow.clockwise")
                }
                .buttonStyle(.borderless)
                .help("목록 새로 고침")
            }
            .padding(10)
            .background(.quaternary.opacity(0.5), in: RoundedRectangle(cornerRadius: 8))
            .padding(10)
            List(selection: Binding(get: { model.selectedAppID }, set: { model.select($0) })) {
                ForEach(model.filteredApps) { app in
                    HStack(spacing: 10) {
                        Image(nsImage: IconCache.icon(forPath: app.path))
                            .resizable()
                            .frame(width: 28, height: 28)
                        VStack(alignment: .leading, spacing: 1) {
                            Text(app.name).lineLimit(1)
                            Text(model.sizes[app.id].map(formatBytes) ?? "크기 재는 중…")
                                .font(.caption.monospacedDigit())
                                .foregroundStyle(.secondary)
                        }
                    }
                    .padding(.vertical, 2)
                    .tag(app.id)
                }
            }
            .overlay {
                if model.isLoading && model.apps.isEmpty { ProgressView() }
            }
            Text("/System의 기본 앱은 목록에 없습니다.")
                .font(.caption2)
                .foregroundStyle(.tertiary)
                .padding(8)
        }
    }

    @ViewBuilder
    private var detail: some View {
        if let report = model.lastReport, model.selectedApp == nil {
            VStack {
                ReportBanner(title: "휴지통으로 옮겼습니다", report: report) { model.lastReport = nil }
                    .padding(20)
                Spacer()
            }
        } else if let app = model.selectedApp {
            AppDetail(app: app)
        } else {
            ContentUnavailableView("앱을 고르세요", systemImage: "square.grid.2x2",
                                   description: Text("앱을 고르면 함께 지울 수 있는 관련 파일을 찾아 보여 줍니다."))
        }
    }
}

struct AppDetail: View {
    @Environment(AppsModel.self) private var model
    let app: AppInfo
    @State private var confirmRemove = false
    @State private var isRunning = false

    var body: some View {
        VStack(spacing: 0) {
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    header
                    if let report = model.lastReport {
                        ReportBanner(title: "휴지통으로 옮겼습니다", report: report) { model.lastReport = nil }
                    }
                    if isRunning {
                        HStack(spacing: 10) {
                            Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.orange)
                            Text("\(app.name)이(가) 실행 중입니다. 먼저 앱을 종료한 뒤 제거하세요.")
                            Spacer()
                            Button("다시 확인") { refreshRunning() }
                        }
                        .padding(12)
                        .background(Color.orange.opacity(0.1), in: RoundedRectangle(cornerRadius: 10))
                    }
                    if model.isPlanning {
                        HStack { ProgressView().controlSize(.small); Text("관련 파일을 찾는 중…").foregroundStyle(.secondary) }
                    } else if let plan = model.plan {
                        items(plan)
                    }
                }
                .padding(20)
            }
            Divider()
            footer
        }
        .onAppear { refreshRunning() }
        .onChange(of: app.id) { _, _ in refreshRunning() }
        .alert("\(model.selectedItems.count)개 항목(\(formatBytes(model.selectedSize)))을 휴지통으로 옮길까요?",
               isPresented: $confirmRemove) {
            Button("휴지통으로 이동", role: .destructive) { model.moveSelectionToTrash() }
            Button("취소", role: .cancel) {}
        } message: {
            Text("휴지통에서 되돌릴 수 있습니다. 관리자 권한이 필요한 항목은 건너뜁니다.")
        }
    }

    private func refreshRunning() {
        isRunning = SystemActions.isRunning(bundleIdentifier: app.bundleIdentifier)
    }

    private var header: some View {
        HStack(spacing: 16) {
            Image(nsImage: IconCache.icon(forPath: app.path))
                .resizable()
                .frame(width: 64, height: 64)
            VStack(alignment: .leading, spacing: 4) {
                Text(app.name).font(.title2.weight(.semibold))
                Text([app.version.map { "버전 \($0)" }, app.bundleIdentifier].compactMap { $0 }.joined(separator: " · "))
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .textSelection(.enabled)
                Text(app.id).font(.caption).foregroundStyle(.tertiary)
            }
            Spacer()
            if let plan = model.plan {
                VStack(alignment: .trailing, spacing: 2) {
                    Text("모두 합쳐").font(.caption).foregroundStyle(.secondary)
                    Text(formatBytes(plan.totalSize)).font(.title3.monospacedDigit().weight(.semibold))
                }
            }
        }
        .card()
    }

    private func items(_ plan: AppRemovalPlan) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("함께 옮길 항목").font(.headline)
            if app.bundleIdentifier == nil {
                Text("번들 ID를 읽지 못해 관련 파일은 찾지 않았습니다.").font(.caption).foregroundStyle(.secondary)
            }
            VStack(spacing: 0) {
                ForEach(plan.items) { item in
                    RemovalRow(item: item)
                    if item.id != plan.items.last?.id { Divider().padding(.leading, 30) }
                }
            }
            .card()
            if plan.items.contains(where: { $0.match == .appName }) {
                Label("'이름 일치' 항목은 번들 ID가 아니라 폴더 이름이 앱 이름과 같아서 찾은 것입니다. 다른 앱의 파일일 수 있어 기본으로 고르지 않았습니다.",
                      systemImage: "info.circle")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
    }

    private var footer: some View {
        HStack(spacing: 12) {
            Button {
                SystemActions.revealInFinder([app.url])
            } label: {
                Label("Finder에서 보기", systemImage: "folder")
            }
            Spacer()
            Text("\(model.selectedItems.count)개 선택 · \(formatBytes(model.selectedSize))")
                .font(.callout)
            Button {
                refreshRunning()
                if !isRunning { confirmRemove = true }
            } label: {
                Label("휴지통으로 이동", systemImage: "trash")
            }
            .buttonStyle(.borderedProminent)
            .disabled(model.planSelection.isEmpty || model.isPlanning || model.isRemoving || isRunning)
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 10)
        .background(.bar)
    }
}

struct RemovalRow: View {
    @Environment(AppsModel.self) private var model
    let item: RemovalItem

    var body: some View {
        HStack(alignment: .top, spacing: 12) {
            TriStateCheckbox(state: model.planSelection.contains(item.id) ? .on : .off) { model.toggle(item) }
                .padding(.top, 1)
            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 6) {
                    Text(item.kind)
                    if item.match == .appName {
                        Text("이름 일치")
                            .font(.caption2.weight(.semibold))
                            .padding(.horizontal, 6)
                            .padding(.vertical, 2)
                            .foregroundStyle(.orange)
                            .background(Color.orange.opacity(0.15), in: Capsule())
                    }
                }
                Text(item.id)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .truncationMode(.middle)
                    .textSelection(.enabled)
            }
            Spacer()
            Text(formatBytes(item.size)).font(.callout.monospacedDigit()).foregroundStyle(.secondary)
            Button {
                SystemActions.revealInFinder([URL(fileURLWithPath: item.path)])
            } label: {
                Image(systemName: "magnifyingglass")
            }
            .buttonStyle(.borderless)
            .help("Finder에서 보기")
        }
        .padding(.vertical, 6)
        .contentShape(Rectangle())
    }
}
