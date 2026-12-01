import SseuksakCore
import SwiftUI

struct LargeFilesView: View {
    @Environment(LargeFilesModel.self) private var model
    @State private var confirmTrash = false

    var body: some View {
        @Bindable var model = model
        VStack(spacing: 0) {
            toolbar
            Divider()
            if let report = model.lastReport {
                ReportBanner(title: "휴지통으로 옮겼습니다", report: report) { model.lastReport = nil }
                    .padding([.horizontal, .top], 16)
            }
            if let unreadable = model.result?.unreadable, !unreadable.isEmpty, !model.isScanning {
                PermissionBanner(paths: unreadable).padding([.horizontal, .top], 16)
            }
            content
            Divider()
            footer
        }
        .navigationTitle("큰 파일 찾기")
        .onAppear {
            if LaunchOptions.autoScan, model.result == nil, !model.isScanning { model.scan() }
        }
        .alert("\(model.selectedFiles.count)개 파일(\(formatBytes(model.selectedSize)))을 휴지통으로 옮길까요?",
               isPresented: $confirmTrash) {
            Button("휴지통으로 이동", role: .destructive) { model.moveSelectionToTrash() }
            Button("취소", role: .cancel) {}
        } message: {
            Text("휴지통에서 되돌릴 수 있습니다. 공간은 휴지통을 비워야 확보됩니다.")
        }
    }

    private var toolbar: some View {
        @Bindable var model = model
        return HStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 6) {
                    Text("\(model.rootDisplay)의 큰 파일").font(.headline)
                    Button("폴더 바꾸기…") { model.chooseFolder() }
                        .buttonStyle(.link)
                        .font(.caption)
                        .disabled(model.isScanning)
                }
                Text("~/Library, 숨김 폴더, 음악 · TV 보관함, 앱 · 사진 보관함 같은 패키지 안은 보지 않습니다.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            Spacer()
            Picker("기준 크기", selection: $model.threshold) {
                ForEach(LargeFilesModel.thresholds, id: \.self) { value in
                    Text("\(formatBytes(value)) 이상").tag(value)
                }
            }
            .frame(width: 200)
            if model.isScanning {
                ProgressView().controlSize(.small)
                Button("취소") { model.cancel() }
            } else {
                Button {
                    model.scan()
                } label: {
                    Label(model.result == nil ? "스캔" : "다시 스캔", systemImage: "magnifyingglass")
                }
                .buttonStyle(.borderedProminent)
            }
        }
        .padding(16)
    }

    @ViewBuilder
    private var content: some View {
        @Bindable var model = model
        if model.isScanning && model.result == nil {
            VStack(spacing: 12) {
                ProgressView()
                Text(model.progressMessage).foregroundStyle(.secondary).lineLimit(1).truncationMode(.middle)
                Text("데스크탑 · 문서 · 다운로드 폴더는 처음 한 번 macOS가 접근을 허용할지 묻습니다.\n질문 창에 답하면 이어서 살펴봅니다.")
                    .font(.caption)
                    .foregroundStyle(.tertiary)
                    .multilineTextAlignment(.center)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else if model.result == nil {
            ContentUnavailableView {
                Label("큰 파일을 찾아볼까요?", systemImage: "doc.viewfinder")
            } description: {
                Text("기준보다 큰 파일을 크기 순으로 보여 줍니다. 스캔은 아무것도 바꾸지 않습니다.")
            } actions: {
                Button("스캔 시작") { model.scan() }.buttonStyle(.borderedProminent)
            }
        } else if model.files.isEmpty {
            ContentUnavailableView("\(formatBytes(model.threshold)) 이상인 파일이 없습니다", systemImage: "checkmark.seal")
        } else {
            Table(model.files, selection: $model.selection, sortOrder: $model.sortOrder) {
                TableColumn("이름", value: \.name) { file in
                    HStack(spacing: 8) {
                        Image(nsImage: IconCache.icon(forPath: file.path))
                            .resizable()
                            .frame(width: 18, height: 18)
                        Text(file.name).lineLimit(1).truncationMode(.middle)
                    }
                }
                .width(min: 180, ideal: 260)
                TableColumn("크기", value: \.size) { file in
                    Text(formatBytes(file.size)).monospacedDigit()
                }
                .width(min: 70, ideal: 90)
                TableColumn("수정일", value: \.modifiedForSort) { file in
                    Text(file.modified.map { $0.formatted(date: .abbreviated, time: .omitted) } ?? "—")
                }
                .width(min: 90, ideal: 120)
                TableColumn("위치", value: \.id) { file in
                    Text(file.folderPath)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                        .truncationMode(.middle)
                }
            }
            .contextMenu(forSelectionType: LargeFile.ID.self) { ids in
                Button("Finder에서 보기") {
                    SystemActions.revealInFinder(model.files.filter { ids.contains($0.id) }.map(\.url))
                }
            } primaryAction: { ids in
                SystemActions.revealInFinder(model.files.filter { ids.contains($0.id) }.map(\.url))
            }
            .overlay(alignment: .bottom) {
                if model.isScanning {
                    Text(model.progressMessage)
                        .font(.caption)
                        .padding(6)
                        .background(.regularMaterial, in: Capsule())
                        .padding(8)
                }
            }
        }
    }

    private var footer: some View {
        HStack(spacing: 12) {
            if let result = model.result {
                Text("\(model.files.count)개 · \(formatBytes(model.files.reduce(0) { $0 + $1.size }))")
                    .foregroundStyle(.secondary)
                Text("· \(result.scannedAt.formatted(date: .omitted, time: .shortened))에 스캔함")
                    .font(.caption)
                    .foregroundStyle(.tertiary)
            }
            Spacer()
            if !model.selection.isEmpty {
                Text("\(model.selectedFiles.count)개 선택 · \(formatBytes(model.selectedSize))")
                    .font(.callout)
            }
            Button {
                SystemActions.revealInFinder(model.selectedFiles.map(\.url))
            } label: {
                Label("Finder에서 보기", systemImage: "folder")
            }
            .disabled(model.selection.isEmpty)
            Button {
                confirmTrash = true
            } label: {
                Label("휴지통으로 이동", systemImage: "trash")
            }
            .buttonStyle(.borderedProminent)
            .disabled(model.selection.isEmpty || model.isTrashing)
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 10)
        .background(.bar)
    }
}
