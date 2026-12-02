import AppKit
import Foundation
import Observation
import SweeplyCore

@MainActor
@Observable
final class LargeFilesModel {
    /// 고를 수 있는 기준 크기(바이트, 10진 단위)
    static let thresholds: [Int64] = [50, 100, 500, 1000, 5000].map { $0 * 1_000_000 }
    /// 스캔은 가장 작은 기준으로 한 번 하고, 기준을 바꾸면 걸러서 보여 준다
    static let scanMinimum: Int64 = thresholds[0]

    enum SortKey: String, CaseIterable, Identifiable {
        case size, newest, oldest, name
        var id: String { rawValue }
        var title: String {
            switch self {
            case .size: return "크기 순"
            case .newest: return "최근 수정 순"
            case .oldest: return "오래된 순"
            case .name: return "이름 순"
            }
        }
    }

    var threshold: Int64 = 100 * 1_000_000
    /// 살펴볼 폴더(홈 폴더 또는 그 안)
    var root: URL = LaunchOptions.largeFilesFolder ?? Services.locations.home
    var isScanning = false
    var result: LargeFileScanResult?
    /// 스캔 중에 찾는 대로 쌓는 파일
    var liveFiles: [LargeFile] = []
    var checkedCount = 0
    var currentFolder: URL?
    /// macOS가 폴더 접근을 묻느라 스캔이 멈춘 것 같다
    var waitingForPermission = false
    var selection: Set<LargeFile.ID> = []
    var sort: SortKey = .size
    var lastReport: CleanReport?
    var isTrashing = false
    var errorMessage: String?

    private var cancelFlag = CancelFlag()
    private var lastEventAt = Date()

    var files: [LargeFile] {
        let source = isScanning ? liveFiles : (result?.files ?? [])
        let filtered = source.filter { $0.size >= threshold }
        switch sort {
        case .size: return filtered.sorted { $0.size > $1.size }
        case .newest: return filtered.sorted { $0.modifiedForSort > $1.modifiedForSort }
        case .oldest: return filtered.sorted { $0.modifiedForSort < $1.modifiedForSort }
        case .name: return filtered.sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
        }
    }

    var hasResult: Bool { result != nil || isScanning }
    var totalSize: Int64 { files.reduce(0) { $0 + $1.size } }
    var selectedFiles: [LargeFile] { files.filter { selection.contains($0.id) } }
    var selectedSize: Int64 { selectedFiles.reduce(0) { $0 + $1.size } }

    func scan() {
        guard !isTrashing else { return }
        cancelFlag.cancel()
        let flag = CancelFlag()
        cancelFlag = flag
        isScanning = true
        lastReport = nil
        errorMessage = nil
        liveFiles = []
        selection = []
        checkedCount = 0
        currentFolder = nil
        waitingForPermission = false
        lastEventAt = Date()
        let home = Services.locations.home
        let promptFolders = Set(LargeFileScanner.permissionPromptFolders(home: home).map(\.path))
        let inbox = EventInbox<LargeFileScanEvent>()
        let scanner = LargeFileScanner(home: home, root: root, minimumSize: Self.scanMinimum)
        Task {
            let work = Task.detached(priority: .userInitiated) { () -> Result<LargeFileScanResult, Error> in
                Result { try scanner.scan(isCancelled: { flag.isCancelled }, onEvent: { inbox.push($0) }) }
            }
            let pump = Task { @MainActor [weak self] in
                while !Task.isCancelled {
                    self?.apply(inbox.drain(), flag: flag, promptFolders: promptFolders)
                    try? await Task.sleep(for: .milliseconds(120))
                }
            }
            let outcome = await work.value
            pump.cancel()
            guard !flag.isCancelled else { return }
            self.apply(inbox.drain(), flag: flag, promptFolders: promptFolders)
            switch outcome {
            case .success(let result):
                self.result = result
            case .failure(let error):
                if !(error is CancellationError) { self.errorMessage = error.localizedDescription }
                // 찾은 데까지는 남긴다
                self.result = LargeFileScanResult(scannedAt: Date(), minimumSize: Self.scanMinimum, files: self.liveFiles, unreadable: [])
            }
            self.liveFiles = []
            self.waitingForPermission = false
            self.isScanning = false
            self.applyPreviewIfNeeded()
        }
    }

    private func apply(_ events: [LargeFileScanEvent], flag: CancelFlag, promptFolders: Set<String>) {
        guard !flag.isCancelled, isScanning else { return }
        if events.isEmpty {
            // 접근을 묻는 폴더에 들어간 뒤 한동안 아무 일도 없으면 macOS 질문 창을 기다리는 중이다
            if let folder = currentFolder, promptFolders.contains(folder.path), Date().timeIntervalSince(lastEventAt) > 1.2 {
                if !waitingForPermission { withMotion { waitingForPermission = true } }
            }
            return
        }
        lastEventAt = Date()
        if waitingForPermission { withMotion { waitingForPermission = false } }
        var found: [LargeFile] = []
        for event in events {
            switch event {
            case .enteringFolder(let url): currentFolder = url
            case .found(let file): found.append(file)
            case .checked(let n): checkedCount = n
            }
        }
        if !found.isEmpty {
            withMotion(Theme.Motion.snappy) { liveFiles.append(contentsOf: found) }
        }
    }

    var rootDisplay: String {
        let path = tildePath(root, home: Services.locations.home)
        return path == "~" ? "홈 폴더" : path
    }
    var currentFolderDisplay: String {
        currentFolder.map { tildePath($0, home: Services.locations.home) } ?? rootDisplay
    }

    /// 살펴볼 폴더를 고른다. 홈 폴더 밖은 고를 수 없다(휴지통 이동 허용 범위가 홈 폴더 안이다).
    func chooseFolder() {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.allowsMultipleSelection = false
        panel.directoryURL = root
        panel.prompt = "이 폴더 살펴보기"
        panel.message = "큰 파일을 찾을 폴더를 고르세요(홈 폴더 안)."
        guard panel.runModal() == .OK, let url = panel.url else { return }
        guard LargeFilesModel.isInsideHome(url) else {
            errorMessage = "홈 폴더 안의 폴더만 고를 수 있어요. \(AppIdentity.displayName)는 홈 폴더 밖의 파일을 옮기지 않아요."
            return
        }
        root = url
        result = nil
        selection = []
        scan()
    }

    static func isInsideHome(_ url: URL) -> Bool {
        let home = Services.locations.home.standardizedFileURL.path
        let path = url.standardizedFileURL.path
        return path == home || path.hasPrefix(home + "/")
    }

    func cancel() {
        guard isScanning else { return }
        cancelFlag.cancel()
        // 찾은 데까지는 보여 준다
        result = LargeFileScanResult(scannedAt: Date(), minimumSize: Self.scanMinimum, files: liveFiles, unreadable: [])
        liveFiles = []
        waitingForPermission = false
        isScanning = false
    }

    func toggle(_ file: LargeFile) {
        if selection.contains(file.id) { selection.remove(file.id) } else { selection.insert(file.id) }
    }

    func toggleAll() {
        let ids = Set(files.map(\.id))
        if ids.isSubset(of: selection) { selection.subtract(ids) } else { selection.formUnion(ids) }
    }

    /// 확인 시트에서 "휴지통으로 이동"을 눌렀을 때만 부른다
    func moveSelectionToTrash() {
        guard let result, !isScanning, !selection.isEmpty else { return }
        let ids = Set(selectedFiles.map(\.id))
        isTrashing = true
        Task {
            let report = await Task.detached(priority: .userInitiated) {
                Services.cleaner.moveToTrash(fileIDs: ids, in: result)
            }.value
            // 실제로 옮겨진 것만 목록에서 뺀다
            let skippedPaths = Set(report.skipped.map(\.path))
            let moved = ids.filter { id in
                guard let file = result.file(id: id) else { return false }
                return !skippedPaths.contains(id) && !skippedPaths.contains(file.path)
            }
            withMotion {
                self.result?.remove(ids: moved)
                self.selection.subtract(moved)
                self.lastReport = report
            }
            self.isTrashing = false
        }
    }

    // MARK: - 화면 확인용 상태(지우지 않는다)

    private var previewApplied = false

    private func applyPreviewIfNeeded() {
        guard !previewApplied, LaunchOptions.previewState == "largeFilesWaiting" else { return }
        previewApplied = true
        liveFiles = result?.files ?? []
        isScanning = true
        checkedCount = 18_250
        currentFolder = LargeFileScanner.permissionPromptFolders(home: Services.locations.home)[1]
        waitingForPermission = true
    }
}

extension LargeFile {
    /// 정렬용(수정일이 없으면 가장 옛날로)
    var modifiedForSort: Date { modified ?? .distantPast }
    var folderPath: String { (id as NSString).deletingLastPathComponent }
}
