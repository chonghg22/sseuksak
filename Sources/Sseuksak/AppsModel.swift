import Foundation
import Observation
import SseuksakCore

@MainActor
@Observable
final class AppsModel {
    var apps: [AppInfo] = []
    var sizes: [AppInfo.ID: Int64] = [:]
    var isLoading = false
    var search = ""
    var selectedAppID: AppInfo.ID?
    var plan: AppRemovalPlan?
    var isPlanning = false
    var planSelection: Set<String> = []
    var lastReport: CleanReport?
    var isRemoving = false

    private var sizeFlag = CancelFlag()
    private var planFlag = CancelFlag()

    var filteredApps: [AppInfo] {
        let query = search.trimmingCharacters(in: .whitespaces)
        guard !query.isEmpty else { return apps }
        return apps.filter {
            $0.name.localizedCaseInsensitiveContains(query) || ($0.bundleIdentifier ?? "").localizedCaseInsensitiveContains(query)
        }
    }

    var selectedApp: AppInfo? { apps.first { $0.id == selectedAppID } }
    var selectedItems: [RemovalItem] { plan?.items.filter { planSelection.contains($0.id) } ?? [] }
    var selectedSize: Int64 { selectedItems.reduce(0) { $0 + $1.size } }

    func load() {
        guard !isLoading else { return }
        isLoading = true
        sizeFlag.cancel()
        let flag = CancelFlag()
        sizeFlag = flag
        let catalog = AppCatalog(locations: Services.locations)
        Task {
            let list = await Task.detached { catalog.listApps() }.value
            self.apps = list
            self.isLoading = false
            if let name = LaunchOptions.selectApp, self.selectedAppID == nil,
               let app = list.first(where: { $0.name == name }) {
                self.select(app.id)
            }
            // 크기는 하나씩 재서 채운다
            for app in list {
                if flag.isCancelled { break }
                if self.sizes[app.id] != nil { continue }
                let size = await Task.detached(priority: .utility) {
                    SizeCalculator.measure(app.url, isCancelled: { flag.isCancelled }).bytes
                }.value
                self.sizes[app.id] = size
            }
        }
    }

    func reload() {
        sizes = [:]
        isLoading = false
        load()
    }

    func select(_ id: AppInfo.ID?) {
        selectedAppID = id
        plan = nil
        planSelection = []
        lastReport = nil
        planFlag.cancel()
        guard let app = apps.first(where: { $0.id == id }) else { return }
        let flag = CancelFlag()
        planFlag = flag
        isPlanning = true
        let finder = RelatedFilesFinder(locations: Services.locations)
        Task {
            let plan = await Task.detached(priority: .userInitiated) {
                finder.plan(for: app, isCancelled: { flag.isCancelled })
            }.value
            guard !flag.isCancelled, self.selectedAppID == app.id else { return }
            self.plan = plan
            self.planSelection = plan.defaultSelection
            self.isPlanning = false
        }
    }

    func toggle(_ item: RemovalItem) {
        if planSelection.contains(item.id) { planSelection.remove(item.id) } else { planSelection.insert(item.id) }
    }

    func moveSelectionToTrash() {
        guard let plan, !planSelection.isEmpty else { return }
        // 마지막 순간에도 실행 중인지 확인한다
        guard !SystemActions.isRunning(bundleIdentifier: plan.app.bundleIdentifier) else { return }
        let ids = planSelection
        isRemoving = true
        Task {
            let report = await Task.detached(priority: .userInitiated) {
                Services.cleaner.moveToTrash(itemIDs: ids, in: plan)
            }.value
            self.isRemoving = false
            let appRemoved = ids.contains(plan.app.id) && !report.skipped.contains { $0.path == plan.app.id }
            if appRemoved {
                self.apps.removeAll { $0.id == plan.app.id }
                self.selectedAppID = nil
                self.plan = nil
                self.lastReport = report
            } else {
                // 앱이 남아 있으면 관련 파일 목록을 새로 만든다
                self.select(plan.app.id)
                self.lastReport = report
            }
        }
    }
}
