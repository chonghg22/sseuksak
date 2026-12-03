import Foundation
import Observation
import SweeplyCore

@MainActor
@Observable
final class SmartScanModel {
    enum Phase: Equatable {
        /// 시작 전
        case idle
        case scanning
        case results
        case cleaning
        /// 정리를 마쳤다(lastReport에 결과)
        case done
    }

    var phase: Phase = .idle
    var result: JunkScanResult?
    var selection: Set<String> = []
    var expanded: Set<JunkCategory> = []
    /// 결과 화면의 분류 순서(결과가 나올 때 한 번 정하고 스위치를 바꿔도 줄이 움직이지 않게 둔다)
    var order: [JunkCategory] = []
    var errorMessage: String?

    // 스캔 중
    var scanFraction: Double = 0
    var scanningCategory: JunkCategory?
    var scanningName = ""
    var foundBytes: Int64 = 0
    var foundByCategory: [JunkCategory: Int64] = [:]
    var foundCountByCategory: [JunkCategory: Int] = [:]
    var scannedCategories: Set<JunkCategory> = []
    var scanStartedAt: Date?
    var scanDuration: TimeInterval?

    // 정리 중 · 완료
    var cleanFraction: Double = 0
    /// 정리를 시작할 때 고른 분류와 용량
    var cleanedSummary: [CleanedEntry] = []
    var cleanTotalBytes: Int64 = 0
    var lastReport: CleanReport?

    private var task: Task<Void, Never>?
    private var cancelFlag = CancelFlag()
    private var previewApplied = false

    /// 스캔 화면이 너무 빨리 지나가 깜빡이지 않도록 최소한 보여 줄 시간
    private static let minimumWorkingTime: TimeInterval = 0.9

    // MARK: - 스캔

    func startScan() {
        guard phase != .cleaning else { return }
        cancelFlag.cancel()
        let flag = CancelFlag()
        cancelFlag = flag
        errorMessage = nil
        lastReport = nil
        phase = .scanning
        scanFraction = 0
        scanningCategory = nil
        scanningName = "스캔할 폴더를 찾는 중"
        foundBytes = 0
        foundByCategory = [:]
        foundCountByCategory = [:]
        scannedCategories = []
        let started = Date()
        scanStartedAt = started
        let inbox = EventInbox<JunkScanEvent>()
        let scanner = JunkScanner(locations: Services.locations, simctl: Services.simctl)
        task = Task {
            let work = Task.detached(priority: .userInitiated) { () -> Result<JunkScanResult, Error> in
                Result {
                    try scanner.scan(isCancelled: { flag.isCancelled }, onEvent: { inbox.push($0) })
                }
            }
            // 찾는 대로 화면에 반영한다
            let pump = Task { @MainActor [weak self] in
                while !Task.isCancelled {
                    self?.apply(inbox.drain(), flag: flag)
                    try? await Task.sleep(for: .milliseconds(90))
                }
            }
            let outcome = await work.value
            pump.cancel()
            guard !flag.isCancelled else { return }
            self.apply(inbox.drain(), flag: flag)
            let elapsed = Date().timeIntervalSince(started)
            if elapsed < Self.minimumWorkingTime {
                try? await Task.sleep(for: .milliseconds(Int((Self.minimumWorkingTime - elapsed) * 1000)))
            }
            guard !flag.isCancelled else { return }
            self.finishScan(outcome, duration: elapsed)
        }
    }

    func cancel() {
        guard phase == .scanning else { return }
        cancelFlag.cancel()
        task = nil
        phase = result == nil ? .idle : .results
    }

    private func apply(_ events: [JunkScanEvent], flag: CancelFlag) {
        guard !events.isEmpty, !flag.isCancelled, phase == .scanning else { return }
        for event in events {
            switch event {
            case .measuring(let category, let name, let fraction):
                if let current = scanningCategory, current != category { scannedCategories.insert(current) }
                scanningCategory = category
                scanningName = name
                scanFraction = max(scanFraction, fraction)
            case .found(let item):
                foundByCategory[item.category, default: 0] += item.size
                foundCountByCategory[item.category, default: 0] += 1
                if item.isRemovable { foundBytes += item.size }
            }
        }
    }

    private func finishScan(_ outcome: Result<JunkScanResult, Error>, duration: TimeInterval) {
        guard phase == .scanning else { return }
        scanFraction = 1
        switch outcome {
        case .success(let result):
            self.result = result
            selection = result.defaultSelection.union(Self.previewSelection(result))
            scanDuration = duration
            order = Self.displayOrder(result, selection: selection)
            expanded = LaunchOptions.expand
            phase = .results
            applyPreviewIfNeeded()
        case .failure(let error):
            if !(error is CancellationError) { errorMessage = error.localizedDescription }
            phase = result == nil ? .idle : .results
        }
    }

    /// 켜진 분류를 위로(큰 것부터), 꺼진 분류를 아래로. Docker는 맨 아래에 따로 둔다.
    static func displayOrder(_ result: JunkScanResult, selection: Set<String>) -> [JunkCategory] {
        let categories = JunkCategory.allCases.filter { $0 != .docker && !result.items(in: $0).isEmpty }
        func isOn(_ c: JunkCategory) -> Bool { result.items(in: c).contains { selection.contains($0.id) } }
        return categories.sorted { a, b in
            if isOn(a) != isOn(b) { return isOn(a) }
            return result.removableSize(of: a) > result.removableSize(of: b)
        }
    }

    // MARK: - 선택

    var selectedItems: [JunkItem] { result?.items.filter { selection.contains($0.id) } ?? [] }
    var selectedSize: Int64 { selectedItems.reduce(0) { $0 + $1.size } }
    var removableSize: Int64 { result?.removableSize ?? 0 }
    var includesTrash: Bool { selectedItems.contains { $0.category == .trash } }
    var includesCaution: Bool { selectedItems.contains { $0.safety == .caution } }
    var includesBrowser: Bool { selectedItems.contains { $0.category == .browserCaches } }
    /// 고른 것에 simctl이 알려 준 런타임 크기가 들어 있다. 그 크기는 최대치라 "최대"로 보여 준다.
    var selectedSizeIsUpperBound: Bool { selectedItems.contains(where: \.sizeIsUpperBound) }

    enum CategoryState { case on, mixed, off }

    func state(of category: JunkCategory) -> CategoryState {
        let items = removableItems(in: category)
        let count = items.filter { selection.contains($0.id) }.count
        if count == 0 { return .off }
        return count == items.count ? .on : .mixed
    }

    /// 분류 스위치: 켜면 분류의 모든 항목을, 끄면 모두 뺀다.
    /// 시뮬레이터 런타임은 버전마다 직접 고르게 한다: 켜면 목록만 펼치고 아무것도 고르지 않는다.
    func setCategory(_ category: JunkCategory, on: Bool) {
        if on, category == .simulatorRuntimes {
            expanded.insert(category)
            return
        }
        let ids = removableItems(in: category).map(\.id)
        if on { selection.formUnion(ids) } else { selection.subtract(ids) }
    }

    func toggle(_ item: JunkItem) {
        guard item.isRemovable else { return }
        if selection.contains(item.id) { selection.remove(item.id) } else { selection.insert(item.id) }
    }

    func toggleExpanded(_ category: JunkCategory) {
        if expanded.contains(category) { expanded.remove(category) } else { expanded.insert(category) }
    }

    func selectedSize(in category: JunkCategory) -> Int64 {
        removableItems(in: category).filter { selection.contains($0.id) }.reduce(0) { $0 + $1.size }
    }

    func selectedCount(in category: JunkCategory) -> Int {
        removableItems(in: category).filter { selection.contains($0.id) }.count
    }

    func removableItems(in category: JunkCategory) -> [JunkItem] {
        result?.items(in: category).filter(\.isRemovable) ?? []
    }

    /// 분류 줄에 보이는 용량. 지울 수 없는 항목(사용 중인 런타임 등)은 넣지 않는다.
    func totalSize(of category: JunkCategory) -> Int64 { removableItems(in: category).reduce(0) { $0 + $1.size } }

    // MARK: - 정리

    /// 확인 시트에서 "정리하기"를 눌렀을 때만 부른다. 스캔 결과와 고른 ID만 Cleaner에 넘긴다.
    func clean() {
        guard phase == .results, let result, !selection.isEmpty else { return }
        let ids = selection
        cleanedSummary = order.compactMap { category in
            let bytes = selectedSize(in: category)
            return selectedCount(in: category) > 0 ? CleanedEntry(category: category, bytes: bytes, count: selectedCount(in: category)) : nil
        }
        cleanTotalBytes = selectedSize
        cleanFraction = 0
        phase = .cleaning
        let started = Date()
        task = Task {
            let report = await Task.detached(priority: .userInitiated) {
                Services.cleaner.clean(itemIDs: ids, in: result, progress: { done, total in
                    let fraction = total > 0 ? Double(done) / Double(total) : 1
                    if done % 10 == 0 || done == total {
                        Task { @MainActor [weak self] in
                            guard let self, self.phase == .cleaning else { return }
                            self.cleanFraction = max(self.cleanFraction, fraction)
                        }
                    }
                })
            }.value
            let elapsed = Date().timeIntervalSince(started)
            if elapsed < Self.minimumWorkingTime {
                try? await Task.sleep(for: .milliseconds(Int((Self.minimumWorkingTime - elapsed) * 1000)))
            }
            self.cleanFraction = 1
            self.cleanedSummary = Self.settle(self.cleanedSummary, with: report)
            self.lastReport = report
            // 지운 결과는 이제 맞지 않으니 버린다. 다시 스캔하면 새로 만든다.
            self.result = nil
            self.selection = []
            self.phase = .done
        }
    }

    // MARK: - 화면 확인용 상태(지우지 않는다)

    /// `-previewSelect 분류,…`: 가짜 홈에서만, 그 분류의 지울 수 있는 항목을 미리 골라 둔다(지우지 않는다).
    static func previewSelection(_ result: JunkScanResult) -> Set<String> {
        guard LaunchOptions.fakeHome != nil, let raw = UserDefaults.standard.string(forKey: "previewSelect") else { return [] }
        let categories = Set(raw.split(separator: ",").compactMap { JunkCategory(rawValue: String($0)) })
        return Set(result.items.filter { categories.contains($0.category) && $0.isRemovable }.map(\.id))
    }

    private func applyPreviewIfNeeded() {
        guard !previewApplied, let state = LaunchOptions.previewState, let result else { return }
        previewApplied = true
        switch state {
        case "cleaning":
            cleanedSummary = order.compactMap { c in
                let b = selectedSize(in: c)
                return b > 0 ? CleanedEntry(category: c, bytes: b, count: selectedCount(in: c)) : nil
            }
            cleanTotalBytes = selectedSize
            cleanFraction = 0.62
            phase = .cleaning
        case "done":
            cleanedSummary = order.compactMap { c in
                let b = selectedSize(in: c)
                return b > 0 ? CleanedEntry(category: c, bytes: b, count: selectedCount(in: c)) : nil
            }
            cleanTotalBytes = selectedSize
            var report = CleanReport()
            let targets = selectedItems.flatMap(\.targets)
            report.processedCount = max(0, targets.count - 3)
            report.freedBytes = Int64(Double(selectedSize) * 0.97)
            // Skipped의 init은 Core 밖에 열려 있지 않아 JSON으로 만든다(미리보기 전용)
            let fake = targets.prefix(3).enumerated().map { index, path in
                ["path": path, "reason": index == 0 ? "사용 중이라 지울 수 없음" : "권한이 없음"]
            }
            if let data = try? JSONSerialization.data(withJSONObject: fake),
               let skipped = try? JSONDecoder().decode([CleanReport.Skipped].self, from: data) {
                report.skipped = skipped
            }
            if selectedItems.contains(where: { $0.category == .simulatorRuntimes }) {
                // simctl 몫: 최대치보다 훨씬 덜 비워진 것처럼(실제로 iOS 18.6 8.84GB를 지웠을 때 약 1GB)
                report.simulatorCount = selectedCount(in: .simulatorRuntimes)
                report.simulatorReportedBytes = selectedSize(in: .simulatorRuntimes)
                report.simulatorMeasuredBytes = selectedSize(in: .simulatorRuntimes) / 8
                report.freedBytes = Int64(Double(selectedSize - selectedSize(in: .simulatorRuntimes)) * 0.97)
                    + (report.simulatorMeasuredBytes ?? 0)
                report.notes = [Cleaner.simulatorNote(report)]
            } else if let (reported, measured) = LaunchOptions.previewSimulatorResult {
                // 지울 수 있는 런타임이 없는 맥에서도 시뮬레이터 결과 화면을 확인한다(가짜 홈에서만, 지우지 않는다)
                cleanedSummary.append(CleanedEntry(category: .simulatorRuntimes, bytes: reported, count: 1))
                report.simulatorCount = 1
                report.simulatorReportedBytes = reported
                report.simulatorMeasuredBytes = measured
                report.freedBytes += measured
                report.notes = [Cleaner.simulatorNote(report)]
            }
            cleanedSummary = Self.settle(cleanedSummary, with: report)
            lastReport = report
            self.result = result
            phase = .done
        default:
            break
        }
    }
}

extension SmartScanModel {
    /// 정리가 끝나면 시뮬레이터 줄을 simctl이 알려 준 최대치 대신 실제로 잰 확보량으로 바꾼다.
    /// (결과 링의 "비웠어요" 합계에도 같은 값이 들어 있다.) 잴 수 없었으면 용량 없이 "측정 못 함"으로 둔다.
    static func settle(_ summary: [CleanedEntry], with report: CleanReport) -> [CleanedEntry] {
        summary.map { entry in
            guard entry.category == .simulatorRuntimes else { return entry }
            return CleanedEntry(category: entry.category, bytes: report.simulatorMeasuredBytes ?? 0,
                                count: entry.count, measured: report.simulatorMeasuredBytes != nil)
        }
    }
}

/// 정리하는(한) 분류 하나
struct CleanedEntry: Equatable {
    let category: JunkCategory
    let bytes: Int64
    let count: Int
    /// false면 용량을 잴 수 없었다(시뮬레이터 정리에서 디스크 여유를 못 잰 때)
    var measured: Bool = true
}

/// 백그라운드 작업 취소 표시(여러 스레드에서 읽는다)
final class CancelFlag: @unchecked Sendable {
    private let lock = NSLock()
    private var cancelled = false
    var isCancelled: Bool { lock.lock(); defer { lock.unlock() }; return cancelled }
    func cancel() { lock.lock(); cancelled = true; lock.unlock() }
}
