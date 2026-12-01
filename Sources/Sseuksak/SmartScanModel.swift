import Foundation
import Observation
import SseuksakCore

@MainActor
@Observable
final class SmartScanModel {
    enum Phase: Equatable {
        case idle
        case scanning
        case results
        case cleaning
    }

    var phase: Phase = .idle
    var progress = ScanProgress(fraction: 0, message: "")
    var result: JunkScanResult?
    var selection: Set<String> = []
    var expanded: Set<JunkCategory> = []
    var lastReport: CleanReport?
    var errorMessage: String?

    private var task: Task<Void, Never>?
    private var cancelFlag = CancelFlag()

    // MARK: - 스캔

    func startScan(keepReport: Bool = false) {
        cancelFlag.cancel()
        let flag = CancelFlag()
        cancelFlag = flag
        if !keepReport { lastReport = nil }
        errorMessage = nil
        phase = .scanning
        progress = ScanProgress(fraction: 0, message: "준비 중")
        let scanner = JunkScanner(locations: Services.locations)
        task = Task {
            let outcome = await Task.detached(priority: .userInitiated) { () -> Result<JunkScanResult, Error> in
                Result {
                    try scanner.scan(
                        progress: { p in Task { @MainActor [weak self] in self?.updateProgress(p) } },
                        isCancelled: { flag.isCancelled }
                    )
                }
            }.value
            guard !flag.isCancelled else { return }
            self.finishScan(outcome)
        }
    }

    func cancel() {
        cancelFlag.cancel()
        task = nil
        phase = result == nil ? .idle : .results
    }

    private func updateProgress(_ p: ScanProgress) {
        guard phase == .scanning else { return }
        progress = p
    }

    private func finishScan(_ outcome: Result<JunkScanResult, Error>) {
        guard phase == .scanning else { return }
        switch outcome {
        case .success(let result):
            self.result = result
            selection = result.defaultSelection
            if expanded.isEmpty { expanded = LaunchOptions.expand }
            phase = .results
        case .failure(let error):
            if !(error is CancellationError) { errorMessage = error.localizedDescription }
            phase = result == nil ? .idle : .results
        }
    }

    // MARK: - 선택

    var selectedItems: [JunkItem] { result?.items.filter { selection.contains($0.id) } ?? [] }
    var selectedSize: Int64 { selectedItems.reduce(0) { $0 + $1.size } }
    var includesTrash: Bool { selectedItems.contains { $0.category == .trash } }
    var includesCaution: Bool { selectedItems.contains { $0.safety == .caution } }

    func toggle(_ item: JunkItem) {
        guard item.isRemovable else { return }
        if selection.contains(item.id) { selection.remove(item.id) } else { selection.insert(item.id) }
    }

    func state(of category: JunkCategory) -> TriStateCheckbox.State {
        let items = removableItems(in: category)
        let count = items.filter { selection.contains($0.id) }.count
        if count == 0 { return .off }
        return count == items.count ? .on : .mixed
    }

    func toggle(_ category: JunkCategory) {
        let items = removableItems(in: category)
        if state(of: category) == .on {
            items.forEach { selection.remove($0.id) }
        } else {
            items.forEach { selection.insert($0.id) }
        }
    }

    func selectedSize(in category: JunkCategory) -> Int64 {
        removableItems(in: category).filter { selection.contains($0.id) }.reduce(0) { $0 + $1.size }
    }

    func removableItems(in category: JunkCategory) -> [JunkItem] {
        result?.items(in: category).filter(\.isRemovable) ?? []
    }

    // MARK: - 정리

    func clean() {
        guard let result, !selection.isEmpty else { return }
        let ids = selection
        phase = .cleaning
        progress = ScanProgress(fraction: 0, message: "정리하는 중")
        task = Task {
            let report = await Task.detached(priority: .userInitiated) {
                Services.cleaner.clean(itemIDs: ids, in: result, progress: { done, total in
                    let fraction = total > 0 ? Double(done) / Double(total) : 1
                    if done % 20 == 0 || done == total {
                        Task { @MainActor [weak self] in
                            self?.progress = ScanProgress(fraction: fraction, message: "정리하는 중 · \(done)/\(total)")
                        }
                    }
                })
            }.value
            self.lastReport = report
            // 정리한 뒤 다시 스캔해 남은 용량을 보여 준다
            self.startScan(keepReport: true)
        }
    }
}

/// 백그라운드 작업 취소 표시(여러 스레드에서 읽는다)
final class CancelFlag: @unchecked Sendable {
    private let lock = NSLock()
    private var cancelled = false
    var isCancelled: Bool { lock.lock(); defer { lock.unlock() }; return cancelled }
    func cancel() { lock.lock(); cancelled = true; lock.unlock() }
}
