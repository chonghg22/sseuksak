import AppKit
import SseuksakCore
import SwiftUI

private typealias P = Theme.Palette
private typealias F = Theme.Font

/// 큰 파일 찾기: 위에 찾은 개수 · 용량과 기준 칩, 가운데 파일 줄, 아래 고른 용량과 휴지통 이동
struct LargeFilesView: View {
    @Environment(LargeFilesModel.self) private var model
    @State private var confirmTrash = false

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            ScreenHeader(title: "큰 파일 찾기", subtitle: subtitle) { headerButtons }
            if model.hasResult {
                SummaryCard()
                notices
                FileList()
                SelectionBar(onTrash: { confirmTrash = true })
            } else {
                notices
                idle
            }
        }
        .mainContainer(maxWidth: 1280)
        .onAppear {
            if LaunchOptions.autoScan, model.result == nil, !model.isScanning { model.scan() }
        }
        .sheet(isPresented: $confirmTrash) {
            TrashConfirmSheet(
                title: "\(model.selectedFiles.count)개 파일을 휴지통으로 옮길까요?",
                bytes: model.selectedSize,
                names: model.selectedFiles.map(\.name),
                notes: [
                    (.neutral, "arrow.uturn.backward", "휴지통에서 되돌릴 수 있어요. 공간은 휴지통을 비워야 확보돼요."),
                ],
                onCancel: { confirmTrash = false },
                onConfirm: {
                    confirmTrash = false
                    model.moveSelectionToTrash()
                }
            )
        }
    }

    private var subtitle: String {
        "\(model.rootDisplay) 안 · ~/Library · 숨김 폴더 · 보관함은 보지 않아요"
    }

    @ViewBuilder
    private var headerButtons: some View {
        HStack(spacing: 8) {
            Button { model.chooseFolder() } label: { Label("폴더 바꾸기", systemImage: "folder") }
                .buttonStyle(GhostButtonStyle())
                .disabled(model.isScanning || model.isTrashing)
            if model.isScanning {
                Button { model.cancel() } label: { Label("멈추기", systemImage: "stop.fill") }
                    .buttonStyle(GhostButtonStyle())
                    .keyboardShortcut(.cancelAction)
            } else if model.result != nil {
                Button { model.scan() } label: { Label("다시 스캔", systemImage: "arrow.clockwise") }
                    .buttonStyle(GhostButtonStyle())
                    .disabled(model.isTrashing)
                    .help("다시 스캔 (⌘R)")
            }
        }
    }

    @ViewBuilder
    private var notices: some View {
        if model.waitingForPermission {
            NoticeCard(tone: .warning, symbol: "hand.raised",
                       title: "\(model.currentFolderDisplay) 앞에서 기다리는 중이에요",
                       message: "macOS가 이 폴더를 읽어도 되는지 묻고 있어요. 질문 창에서 답하면 이어서 살펴봐요.")
                .transition(.move(edge: .top).combined(with: .opacity))
        }
        if let error = model.errorMessage {
            NoticeCard(tone: .danger, symbol: "exclamationmark.triangle", title: "다 살펴보지 못했어요", message: error,
                       onClose: { model.errorMessage = nil })
        }
        if let report = model.lastReport {
            NoticeCard(tone: report.skippedCount == 0 ? .success : .warning,
                       symbol: report.skippedCount == 0 ? "checkmark" : "exclamationmark",
                       title: "\(shortBytes(report.trashedBytes))를 휴지통으로 옮겼어요",
                       message: report.skippedCount == 0 ? "휴지통을 비우면 공간이 확보돼요."
                           : "건너뜀 \(report.skippedCount)개 · \(report.skipped.first?.reason ?? "")",
                       onClose: { withMotion { model.lastReport = nil } })
        }
        if let unreadable = model.result?.unreadable, !unreadable.isEmpty, !model.isScanning {
            NoticeCard(tone: .info, symbol: "lock", title: "읽지 못한 폴더 \(unreadable.count)곳을 건너뛰었어요",
                       message: unreadable.prefix(3).joined(separator: " · ") + (unreadable.count > 3 ? " 외" : "")) {
                Button("권한 주기 ›") { SystemActions.openFullDiskAccessSettings() }
                    .buttonStyle(LinkButtonStyle())
            }
        }
    }

    private var idle: some View {
        @Bindable var model = model
        return EmptyStateView(symbol: "doc.viewfinder", color: P.blueSoft, title: "큰 파일을 찾아볼까요?",
                              message: "\(model.rootDisplay) 안에서 기준보다 큰 파일을 찾아 크기 순으로 보여 드려요. 스캔은 아무것도 바꾸지 않아요.") {
            VStack(spacing: 18) {
                ChipPicker(options: LargeFilesModel.thresholds, selection: $model.threshold,
                           title: { "\(shortBytes($0)) 이상" }, accessibilityName: "기준 크기")
                Button { model.scan() } label: { Label("스캔 시작", systemImage: "magnifyingglass") }
                    .buttonStyle(PrimaryButtonStyle())
                    .keyboardShortcut(.defaultAction)
                    .frame(width: 260)
                Text("데스크탑 · 문서 · 다운로드는 처음 한 번 macOS가 접근을 물어요")
                    .font(.system(size: 12))
                    .foregroundStyle(P.text.opacity(0.45))
            }
            .padding(.top, 10)
        }
    }
}

// MARK: - 위: 찾은 개수 · 용량 · 기준 · 정렬

private struct SummaryCard: View {
    @Environment(LargeFilesModel.self) private var model

    var body: some View {
        @Bindable var model = model
        VStack(alignment: .leading, spacing: 14) {
            HStack(alignment: .center, spacing: 18) {
                HStack(alignment: .firstTextBaseline, spacing: 10) {
                    HStack(alignment: .firstTextBaseline, spacing: 2) {
                        Text("\(model.files.count)")
                            .font(.system(size: 30, weight: .heavy).monospacedDigit())
                            .tracking(-1)
                            .contentTransition(.numericText(value: Double(model.files.count)))
                        Text("개").font(.system(size: 15, weight: .bold)).foregroundStyle(P.text.opacity(0.75))
                    }
                    CountingBytes(bytes: Double(model.totalSize), numberFont: .system(size: 30, weight: .heavy).monospacedDigit(),
                                  unitFont: .system(size: 15, weight: .bold), tracking: -1)
                }
                .motion(Theme.Motion.spring, value: model.totalSize)
                .accessibilityElement(children: .combine)
                VStack(alignment: .leading, spacing: 3) {
                    if model.isScanning {
                        HStack(spacing: 7) {
                            Spinner(size: 11)
                            Text("\(model.currentFolderDisplay) 살펴보는 중")
                                .font(F.bodyStrong).foregroundStyle(P.teal).lineLimit(1).truncationMode(.middle)
                        }
                        Text("파일 \(model.checkedCount.formatted())개 확인").font(F.caption.monospacedDigit()).foregroundStyle(P.textSecondary)
                    } else if let result = model.result {
                        Text("\(shortBytes(model.threshold)) 이상").font(F.bodyStrong).foregroundStyle(P.text.opacity(0.85))
                        Text("\(result.scannedAt.formatted(date: .omitted, time: .shortened))에 찾았어요")
                            .font(F.caption).foregroundStyle(P.textSecondary)
                    }
                }
                Spacer(minLength: 8)
                SortMenu(sort: $model.sort)
            }
            HStack(spacing: 10) {
                Text("기준 크기").font(F.caption).foregroundStyle(P.textTertiary)
                ChipPicker(options: LargeFilesModel.thresholds, selection: $model.threshold,
                           title: { shortBytes($0) }, accessibilityName: "기준 크기")
                Spacer(minLength: 0)
            }
        }
        .padding(.horizontal, 18)
        .padding(.vertical, 16)
        .glassCard(radius: Theme.Radius.panel)
    }
}

private struct SortMenu: View {
    @Binding var sort: LargeFilesModel.SortKey

    var body: some View {
        Menu {
            Picker("정렬", selection: $sort) {
                ForEach(LargeFilesModel.SortKey.allCases) { key in Text(key.title).tag(key) }
            }
            .pickerStyle(.inline)
            .labelsHidden()
        } label: {
            HStack(spacing: 6) {
                Image(systemName: "arrow.up.arrow.down").font(.system(size: 11, weight: .semibold))
                Text(sort.title).font(F.buttonSmall)
            }
            .foregroundStyle(P.text.opacity(0.88))
        }
        .menuStyle(.button)
        .buttonStyle(GhostButtonStyle())
        .menuIndicator(.hidden)
        .fixedSize()
        .accessibilityLabel("정렬, \(sort.title)")
    }
}

// MARK: - 가운데: 파일 줄

private struct FileList: View {
    @Environment(LargeFilesModel.self) private var model

    var body: some View {
        if model.files.isEmpty {
            if model.isScanning {
                EmptyStateView(symbol: "magnifyingglass", color: P.blueSoft, title: "찾는 중이에요",
                               message: "\(shortBytes(model.threshold))보다 큰 파일을 찾으면 여기에 바로 보여 드려요.")
            } else {
                EmptyStateView(symbol: "checkmark.seal", title: "\(shortBytes(model.threshold)) 이상인 파일이 없어요",
                               message: "기준 크기를 낮추면 더 찾아볼 수 있어요.")
            }
        } else {
            ScrollView {
                LazyVStack(spacing: 7) {
                    ForEach(model.files) { file in
                        FileRow(file: file)
                            .transition(.opacity.combined(with: .move(edge: .bottom)))
                    }
                }
                .padding(.bottom, 4)
            }
            .scrollIndicators(.automatic)
            .motion(Theme.Motion.spring, value: model.sort)
            .motion(Theme.Motion.spring, value: model.threshold)
        }
    }
}

private struct FileRow: View {
    @Environment(LargeFilesModel.self) private var model
    let file: LargeFile

    static let dateFormatter: DateFormatter = {
        let f = DateFormatter()
        f.locale = Locale(identifier: "ko_KR")
        f.dateFormat = "yyyy.MM.dd"
        return f
    }()

    var body: some View {
        let isOn = model.selection.contains(file.id)
        let kind = FileKind(name: file.name)
        HStack(spacing: 13) {
            IconChip(symbol: kind.symbol, color: kind.color, size: 36)
            VStack(alignment: .leading, spacing: 3) {
                Text(file.name).font(.system(size: 13.5, weight: .semibold)).foregroundStyle(P.text)
                    .lineLimit(1).truncationMode(.middle)
                Text(file.folderPath).font(F.itemDetail).foregroundStyle(P.textTertiary)
                    .lineLimit(1).truncationMode(.middle)
            }
            .layoutPriority(1)
            Spacer(minLength: 10)
            SizeText(bytes: file.size, font: .system(size: 15, weight: .bold).monospacedDigit())
                .frame(minWidth: 76, alignment: .trailing)
            Text(file.modified.map { FileRow.dateFormatter.string(from: $0) } ?? "—")
                .font(F.caption.monospacedDigit())
                .foregroundStyle(P.textSecondary)
                .frame(width: 78, alignment: .trailing)
            RoundCheck(isOn: isOn, label: file.name) { model.toggle(file) }
                .padding(.leading, 4)
        }
        .padding(.leading, 11)
        .padding(.trailing, 16)
        .frame(height: 56)
        .glassCard(radius: 14, highlighted: isOn, hoverable: true)
        .contentShape(Rectangle())
        .onTapGesture(count: 2) { SystemActions.revealInFinder([file.url]) }
        .onTapGesture { withMotion(Theme.Motion.snappy) { model.toggle(file) } }
        .contextMenu {
            Button("Finder에서 보기") { SystemActions.revealInFinder([file.url]) }
            Button(isOn ? "고르지 않기" : "고르기") { model.toggle(file) }
        }
        .help("두 번 누르면 Finder에서 보여 줘요")
    }
}

/// 파일 종류(확장자로 가린다)
struct FileKind {
    let symbol: String
    let color: Color

    init(name: String) {
        let ext = (name as NSString).pathExtension.lowercased()
        switch ext {
        case "mov", "mp4", "m4v", "mkv", "avi", "webm", "mts":
            symbol = "film"; color = P.blueSoft
        case "jpg", "jpeg", "png", "heic", "tif", "tiff", "psd", "raw", "cr2", "nef", "arw", "dng":
            symbol = "photo"; color = P.amber
        case "zip", "tar", "gz", "tgz", "rar", "7z", "xip", "bz2", "xz":
            symbol = "archivebox"; color = P.violet
        case "dmg", "iso", "img", "sparseimage", "sparsebundle", "vmdk", "qcow2", "vdi", "ipsw":
            symbol = "externaldrive"; color = P.coral
        case "mp3", "wav", "aif", "aiff", "flac", "m4a", "logicx":
            symbol = "waveform"; color = P.rose
        case "pkg", "app", "apk", "ipa":
            symbol = "shippingbox"; color = P.teal
        case "pdf", "key", "pptx", "docx", "xlsx", "pages", "numbers":
            symbol = "doc.richtext"; color = P.blueText
        case "db", "sqlite", "sql", "bak", "log":
            symbol = "cylinder"; color = P.slate
        default:
            symbol = "doc"; color = P.slate
        }
    }
}

// MARK: - 아래: 고른 용량과 휴지통 이동

private struct SelectionBar: View {
    @Environment(LargeFilesModel.self) private var model
    let onTrash: () -> Void

    var body: some View {
        let count = model.selectedFiles.count
        HStack(spacing: 14) {
            VStack(alignment: .leading, spacing: 1) {
                Text(count == 0 ? "옮길 파일을 골라 주세요" : "\(count)개 고름")
                    .font(F.caption).foregroundStyle(P.textSecondary)
                CountingBytes(bytes: Double(model.selectedSize), numberFont: .system(size: 22, weight: .heavy).monospacedDigit(),
                              unitFont: .system(size: 12, weight: .bold), tracking: -0.6)
                    .opacity(count == 0 ? 0.4 : 1)
                    .motion(Theme.Motion.spring, value: model.selectedSize)
            }
            .frame(minWidth: 130, alignment: .leading)
            Button(allSelected ? "모두 해제" : "모두 고르기") { withMotion(Theme.Motion.snappy) { model.toggleAll() } }
                .buttonStyle(LinkButtonStyle())
                .disabled(model.files.isEmpty)
            Spacer(minLength: 8)
            Button { SystemActions.revealInFinder(model.selectedFiles.map(\.url)) } label: {
                Label("Finder에서 보기", systemImage: "folder")
            }
            .buttonStyle(GhostButtonStyle(height: 40))
            .disabled(count == 0)
            Button(action: onTrash) {
                Label(model.isTrashing ? "옮기는 중…" : "휴지통으로 이동", systemImage: "trash")
            }
            .buttonStyle(PrimaryButtonStyle(height: 44, font: .system(size: 14.5, weight: .heavy)))
            .frame(width: 200)
            .disabled(count == 0 || model.isTrashing || model.isScanning)
            .help(model.isScanning ? "스캔이 끝나면 옮길 수 있어요" : "옮기기 전에 확인 창을 띄워요")
        }
        .padding(.horizontal, 18)
        .padding(.vertical, 12)
        .glassCard(radius: Theme.Radius.panel)
    }

    private var allSelected: Bool {
        !model.files.isEmpty && Set(model.files.map(\.id)).isSubset(of: model.selection)
    }
}

// MARK: - 휴지통 이동 확인(큰 파일 · 앱 공용)

struct TrashConfirmSheet: View {
    let title: String
    let bytes: Int64
    let names: [String]
    var notes: [(SheetNote.Tone, String, String)] = []
    let onCancel: () -> Void
    let onConfirm: () -> Void

    var body: some View {
        ConfirmSheet(symbol: "trash", title: title, confirmTitle: "휴지통으로 이동", onCancel: onCancel, onConfirm: onConfirm) {
            VStack(alignment: .leading, spacing: 14) {
                VStack(alignment: .leading, spacing: 10) {
                    HStack(alignment: .firstTextBaseline) {
                        Text("모두 합쳐").font(F.caption).foregroundStyle(P.textSecondary)
                        Spacer()
                        SizeText(bytes: bytes, font: .system(size: 22, weight: .heavy).monospacedDigit(), unitFont: .system(size: 12, weight: .bold))
                    }
                    Rectangle().fill(P.divider).frame(height: 1)
                    VStack(alignment: .leading, spacing: 4) {
                        ForEach(Array(names.prefix(5).enumerated()), id: \.offset) { _, name in
                            Text(name).font(F.rowSubtitle).foregroundStyle(P.text.opacity(0.8)).lineLimit(1).truncationMode(.middle)
                        }
                        if names.count > 5 {
                            Text("외 \(names.count - 5)개").font(F.rowSubtitle).foregroundStyle(P.textTertiary)
                        }
                    }
                }
                .padding(14)
                .glassCard()
                VStack(spacing: 6) {
                    ForEach(Array(notes.enumerated()), id: \.offset) { _, note in
                        SheetNote(tone: note.0, symbol: note.1, text: note.2)
                    }
                }
            }
        }
    }
}
