import AppKit
import Foundation
import Observation
import SseuksakCore

@MainActor
@Observable
final class LargeFilesModel {
    /// 고를 수 있는 기준 크기(바이트, 10진 단위)
    static let thresholds: [Int64] = [50, 100, 250, 500, 1000, 5000].map { $0 * 1_000_000 }
    /// 스캔은 가장 작은 기준으로 한 번 하고, 기준을 바꾸면 걸러서 보여 준다
    static let scanMinimum: Int64 = thresholds[0]

    var threshold: Int64 = 100 * 1_000_000
    /// 살펴볼 폴더(홈 폴더 또는 그 안)
    var root: URL = LaunchOptions.largeFilesFolder ?? Services.locations.home
    var isScanning = false
    var progressMessage = ""
    var result: LargeFileScanResult?
    var selection: Set<LargeFile.ID> = []
    var sortOrder: [KeyPathComparator<LargeFile>] = [KeyPathComparator(\.size, order: .reverse)]
    var lastReport: CleanReport?
    var isTrashing = false

    private var cancelFlag = CancelFlag()

    var files: [LargeFile] {
        (result?.files ?? []).filter { $0.size >= threshold }.sorted(using: sortOrder)
    }

    var selectedFiles: [LargeFile] { files.filter { selection.contains($0.id) } }
    var selectedSize: Int64 { selectedFiles.reduce(0) { $0 + $1.size } }

    func scan() {
        cancelFlag.cancel()
        let flag = CancelFlag()
        cancelFlag = flag
        isScanning = true
        lastReport = nil
        progressMessage = "폴더를 살펴보는 중"
        let scanner = LargeFileScanner(home: Services.locations.home, root: root, minimumSize: Self.scanMinimum)
        Task {
            let outcome = await Task.detached(priority: .userInitiated) { () -> LargeFileScanResult? in
                try? scanner.scan(
                    progress: { p in Task { @MainActor [weak self] in
                        if self?.isScanning == true { self?.progressMessage = p.message }
                    } },
                    isCancelled: { flag.isCancelled }
                )
            }.value
            guard !flag.isCancelled else { return }
            if let outcome {
                self.result = outcome
                self.selection = []
            }
            self.isScanning = false
        }
    }

    var rootDisplay: String { tildePath(root, home: Services.locations.home) }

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
            let alert = NSAlert()
            alert.messageText = "홈 폴더 안의 폴더만 고를 수 있습니다"
            alert.informativeText = "쓱싹은 홈 폴더 밖의 파일을 옮기지 않습니다."
            alert.runModal()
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
        cancelFlag.cancel()
        isScanning = false
    }

    func moveSelectionToTrash() {
        guard let result, !selection.isEmpty else { return }
        let ids = Set(selectedFiles.map(\.id))
        isTrashing = true
        Task {
            let report = await Task.detached(priority: .userInitiated) {
                Services.cleaner.moveToTrash(fileIDs: ids, in: result)
            }.value
            // 실제로 옮겨진 것만 목록에서 뺀다
            let skippedPaths = Set(report.skipped.map(\.path))
            let moved = ids.filter { !skippedPaths.contains($0) }
            self.result?.remove(ids: moved)
            self.selection.subtract(moved)
            self.lastReport = report
            self.isTrashing = false
        }
    }
}

extension LargeFile {
    /// 정렬용(수정일이 없으면 가장 옛날로)
    var modifiedForSort: Date { modified ?? .distantPast }
    var folderPath: String { (id as NSString).deletingLastPathComponent }
}
