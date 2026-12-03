import Foundation
import SweeplyCore

/// 도구 한 번 부를 때의 사정
struct CallContext {
    /// 요청한 AI 앱 이름(앱이 스스로 밝힌 이름. 확인 창에 보여 주기만 한다)
    var clientName: String?
    /// 진행 알림(0...total). `total`이 nil이면 끝을 모른다.
    var progress: (Double, Double?, String) -> Void = { _, _, _ in }
    var isCancelled: @Sendable () -> Bool = { false }
}

/// 도구 실행 결과
struct ToolOutput {
    var structured: JSONValue
    var isError = false

    static func error(_ message: String) -> ToolOutput {
        ToolOutput(structured: ["error": .string(message)], isError: true)
    }
}

/// 도구 구현. 스캔 결과 · 토큰은 `ScanStore`에 둔다.
final class ToolKit: @unchecked Sendable {
    let env: MCPEnvironment
    let store = ScanStore()
    let lock = NSLock()
    var lastCancelledAt: Date?
    private var appSizeCache: [String: (size: Int64, measured: Date)] = [:]

    init(environment: MCPEnvironment) {
        env = environment
    }

    var home: URL { env.locations.home }
    func tilde(_ path: String) -> String { tildePath(URL(fileURLWithPath: path), home: home) }

    func call(_ name: String, arguments: JSONValue?, context: CallContext) -> ToolOutput {
        do {
            switch name {
            case "get_disk_status": return try diskStatus(Arguments(arguments, allowed: []))
            case "scan_junk": return try scanJunk(Arguments(arguments, allowed: ["category", "limit"]), context)
            case "find_large_files": return try findLargeFiles(Arguments(arguments, allowed: ["min_size_mb", "folder", "limit"]), context)
            case "list_apps": return try listApps(Arguments(arguments, allowed: ["query", "sort", "include_sizes", "limit"]), context)
            case "get_app_removal_plan": return try appRemovalPlan(Arguments(arguments, allowed: ["bundle_id", "name"]), context)
            case "clean_junk":
                return try cleanJunk(Arguments(arguments, allowed: ["scan_id", "item_ids", "allow_caution", "confirm_token"]), context)
            case "move_files_to_trash":
                return try moveFiles(Arguments(arguments, allowed: ["scan_id", "file_ids", "confirm_token"]), context)
            case "uninstall_app":
                return try uninstallApp(Arguments(arguments, allowed: ["plan_id", "item_ids", "allow_caution", "confirm_token"]), context)
            default:
                return .error("Unknown tool: \(name)")
            }
        } catch let failure as ToolFailure {
            return .error(failure.message)
        } catch is CancellationError {
            return .error("Cancelled.")
        } catch {
            return .error("Failed: \(error.localizedDescription)")
        }
    }

    // MARK: - 공용 모양

    static func bytes(_ key: String, _ value: Int64) -> [(String, JSONValue)] {
        [("\(key)_bytes", .int(value)), (key, .string(formatBytesShort(value)))]
    }

    var expiresIn: JSONValue { .int(Int64(env.scanLifetime)) }

    // MARK: - get_disk_status

    func diskStatus(_ args: Arguments) throws -> ToolOutput {
        guard let space = DiskSpace.forVolume(containing: home) else { throw ToolFailure("Could not read disk space.") }
        let name = (try? home.resourceValues(forKeys: [.volumeLocalizedNameKey]))?.volumeLocalizedName
        let percent = (space.usedFraction * 1000).rounded() / 10
        var pairs: [(String, JSONValue)] = [("summary", .string(
            "\(formatBytesShort(space.available)) available of \(formatBytesShort(space.total)) (\(formatNumber(percent))% used)."))]
        if let name { pairs.append(("volume_name", .string(name))) }
        pairs += ToolKit.bytes("total", space.total) + ToolKit.bytes("used", space.used) + ToolKit.bytes("available", space.available)
        pairs.append(("used_percent", .double(percent)))
        return ToolOutput(structured: .object(pairs))
    }

    // MARK: - scan_junk

    static func grade(_ safety: Safety) -> String {
        switch safety {
        case .safe: return "safe"
        case .caution: return "caution"
        case .infoOnly: return "info_only"
        }
    }

    static let gradeLegend: JSONValue = [
        "safe": "Rebuilt automatically when needed. Selected by default.",
        "caution": "Something is lost (re-download, cannot undo). Requires allow_caution: true and the user's explicit request.",
        "info_only": .string("Shown for information only. Cannot be removed with \(AppIdentity.displayName)."),
    ]

    func scanJunk(_ args: Arguments, _ context: CallContext) throws -> ToolOutput {
        let categoryKey = try args.string("category")
        let category: JunkCategory?
        if let categoryKey {
            guard let c = JunkCategory(rawValue: categoryKey) else {
                throw ToolFailure("category must be one of: \(JunkCategory.allCases.map(\.rawValue).joined(separator: ", "))")
            }
            category = c
        } else {
            category = nil
        }
        let limit = try args.int("limit", default: 50, range: 1...1000)

        let progress = context.progress
        let result = try JunkScanner(locations: env.locations, simctl: env.simctl).scan(
            progress: { p in progress(max(0, p.fraction) * 100, 100, p.message) },
            isCancelled: context.isCancelled)
        let scan = store.add(.junk(result), prefix: "junk", itemPrefix: "j", coreIDs: result.items.map(\.id),
                             now: env.now(), lifetime: env.scanLifetime)

        func itemJSON(_ item: JunkItem) -> JSONValue {
            var pairs: [(String, JSONValue?)] = [
                ("id", .string(scan.serverIDs[item.id] ?? "")),
                ("category", .string(item.category.rawValue)),
                ("category_title", .string(item.category.title)),
                ("name", .string(item.name)),
                ("path", .string(item.displayPath)),
                ("size_bytes", item.simulator != nil && item.simulator?.sizeBytes == nil ? .null : .int(item.size)),
                ("size", .string(item.simulator != nil && item.simulator?.sizeBytes == nil ? "정보 없음"
                                 : item.sizeIsUpperBound ? "최대 \(formatBytesShort(item.size))" : formatBytesShort(item.size))),
                ("file_count", .int(Int64(item.fileCount))),
                ("grade", .string(ToolKit.grade(item.safety))),
                ("selected_by_default", .bool(item.isRemovable && item.isSelectedByDefault)),
                ("removable", .bool(item.isRemovable)),
                ("what_you_lose", .string(item.note ?? item.category.summary)),
            ]
            if let info = item.simulator {
                // simctl이 알려 주지 않은 값은 키를 빼지 않고 null로 둔다(AI가 "정보 없음"을 알 수 있게).
                func text(_ value: String?) -> JSONValue { value.map { .string($0) } ?? .null }
                pairs += [
                    ("platform", text(info.platform)), ("version", text(info.version)),
                    ("build", text(info.build)), ("last_used_at", text(info.lastUsedAt)),
                    ("deletable", info.deletable.map { .bool($0) } ?? .null),
                    ("in_use", .bool(info.isInUse)), ("protection_reason", text(info.protectionReason)),
                    // simctl이 알려 준 크기는 최대치다. 실제 확보량은 clean_junk 결과의 simulator_measured_freed_bytes로 안다.
                    ("size_is_upper_bound", .bool(item.sizeIsUpperBound)),
                    ("removed_with", .string(info.unavailableDevices == nil ? "xcrun simctl runtime delete" : "xcrun simctl delete unavailable")),
                ]
                if let devices = info.unavailableDevices {
                    pairs.append(("unavailable_devices", .array(devices.map { .string($0) })))
                }
            }
            return .obj(pairs)
        }

        let filtered = result.items.filter { category == nil || $0.category == category }
        let shown = filtered.sorted { $0.size != $1.size ? $0.size > $1.size : $0.name < $1.name }.prefix(limit)
        let categories: [JSONValue] = JunkCategory.allCases.compactMap { c in
            let items = result.items(in: c)
            guard !items.isEmpty else { return nil }
            let safe = items.filter { $0.safety == .safe }.reduce(Int64(0)) { $0 + $1.size }
            let caution = items.filter { $0.safety == .caution }.reduce(Int64(0)) { $0 + $1.size }
            return .object([
                ("category", .string(c.rawValue)), ("title", .string(c.title)), ("description", .string(c.summary)),
                ("item_count", .int(Int64(items.count))),
            ] + ToolKit.bytes("total", result.totalSize(of: c)) + ToolKit.bytes("safe", safe) + ToolKit.bytes("caution", caution))
        }
        let defaultIDs = result.items.filter { result.defaultSelection.contains($0.id) }.compactMap { scan.serverIDs[$0.id] }
        let defaultSize = result.items.filter { result.defaultSelection.contains($0.id) }.reduce(Int64(0)) { $0 + $1.size }
        var summary = "Found \(formatBytesShort(result.removableSize)) of removable junk in \(result.items.count) items; "
        summary += "\(formatBytesShort(defaultSize)) is graded safe and selected by default (\(defaultIDs.count) items)."
        if filtered.count > shown.count { summary += " Showing the \(shown.count) largest of \(filtered.count) items; raise limit or use category to see more." }
        if !result.unreadable.isEmpty {
            summary += " Some folders could not be read; grant Full Disk Access to the AI app to include them."
        }
        let pairs: [(String, JSONValue)] = [
            ("scan_id", .string(scan.id)),
            ("expires_in_seconds", expiresIn),
            ("summary", .string(summary)),
        ] + ToolKit.bytes("removable", result.removableSize) + ToolKit.bytes("default_selection", defaultSize) + [
            ("default_item_ids", .array(defaultIDs.map { .string($0) })),
            ("categories", .array(categories)),
            ("total_items", .int(Int64(filtered.count))),
            ("returned_items", .int(Int64(shown.count))),
            ("items", .array(shown.map(itemJSON))),
            ("grades", ToolKit.gradeLegend),
            ("skipped_unreadable", .array(result.unreadable.map { .string($0) })),
        ]
        return ToolOutput(structured: .object(pairs))
    }

    // MARK: - find_large_files

    /// 홈 안의 폴더로 바꾼다. 홈 밖 · `..` · 없는 폴더는 거부한다.
    func resolveFolder(_ input: String?) throws -> URL {
        let homePath = home.standardizedFileURL.path
        guard let input, !input.isEmpty, input != "~", input != "~/" else { return home }
        var path = input
        if path.hasPrefix("~/") { path = homePath + path.dropFirst(1) } else if !path.hasPrefix("/") { path = homePath + "/" + path }
        let parts = path.split(separator: "/")
        guard !parts.contains("..") else { throw ToolFailure("folder must not contain '..'") }
        guard let real = RunningApps.realPath(path) else { throw ToolFailure("folder does not exist: \(input)") }
        let realHome = RunningApps.realPath(homePath) ?? homePath
        guard real == realHome || real.hasPrefix(realHome + "/") else {
            throw ToolFailure("folder must be inside the home folder (~).")
        }
        var isDir: ObjCBool = false
        guard FileManager.default.fileExists(atPath: real, isDirectory: &isDir), isDir.boolValue else {
            throw ToolFailure("folder is not a folder: \(input)")
        }
        // 홈 기준 경로로 다시 만든다(실제 경로가 홈의 다른 표기여도 같은 결과가 나오게)
        let relative = String(real.dropFirst(realHome.count))
        return URL(fileURLWithPath: homePath + relative, isDirectory: true)
    }

    func findLargeFiles(_ args: Arguments, _ context: CallContext) throws -> ToolOutput {
        let mb = try args.number("min_size_mb", default: 100, range: 1...1_000_000)
        let folder = try resolveFolder(try args.string("folder"))
        let limit = try args.int("limit", default: 50, range: 1...1000)
        let minimum = Int64(mb * 1_000_000)

        let progress = context.progress
        let scanner = LargeFileScanner(home: home, root: folder, minimumSize: minimum)
        let result = try scanner.scan(progress: { _ in }, isCancelled: context.isCancelled, onEvent: { event in
            if case .checked(let n) = event, n % 5000 == 0 { progress(Double(n), nil, "Checked \(n) files") }
        })
        let scan = store.add(.largeFiles(result), prefix: "files", itemPrefix: "f", coreIDs: result.files.map(\.id),
                             now: env.now(), lifetime: env.scanLifetime)
        let total = result.files.reduce(Int64(0)) { $0 + $1.size }
        let shown = result.files.prefix(limit)
        let iso = ISO8601DateFormatter()
        let files: [JSONValue] = shown.map { file in
            .obj([
                ("id", .string(scan.serverIDs[file.id] ?? "")),
                ("name", .string(file.name)),
                ("path", .string(file.id)),
                ("size_bytes", .int(file.size)),
                ("size", .string(formatBytesShort(file.size))),
                ("modified", JSONValue.str(file.modified.map { iso.string(from: $0) })),
            ])
        }
        let folderText = tildePath(folder, home: home)
        var summary = "Found \(result.files.count) files of at least \(formatBytesShort(minimum)) in \(folderText), \(formatBytesShort(total)) in total."
        if result.files.count > shown.count { summary += " Showing the \(shown.count) largest; raise limit to see more." }
        if !result.unreadable.isEmpty { summary += " \(result.unreadable.count) folders could not be read." }
        let pairs: [(String, JSONValue)] = [
            ("scan_id", .string(scan.id)),
            ("expires_in_seconds", expiresIn),
            ("summary", .string(summary)),
            ("folder", .string(folderText)),
            ("min_size_bytes", .int(minimum)),
            ("total_files", .int(Int64(result.files.count))),
            ("returned_files", .int(Int64(shown.count))),
        ] + ToolKit.bytes("total", total) + [
            ("files", .array(files)),
            ("skipped_unreadable_count", .int(Int64(result.unreadable.count))),
            ("skipped_unreadable", .array(result.unreadable.prefix(20).map { .string($0) })),
        ]
        return ToolOutput(structured: .object(pairs))
    }

    // MARK: - list_apps

    func appSize(_ app: AppInfo, _ context: CallContext) -> Int64 {
        let now = env.now()
        lock.lock()
        if let cached = appSizeCache[app.path], now.timeIntervalSince(cached.measured) < env.scanLifetime {
            lock.unlock()
            return cached.size
        }
        lock.unlock()
        let size = SizeCalculator.measure(app.url, isCancelled: context.isCancelled).bytes
        lock.lock()
        appSizeCache[app.path] = (size, now)
        lock.unlock()
        return size
    }

    func appPathText(_ app: AppInfo) -> String { tilde(app.path) }

    func listApps(_ args: Arguments, _ context: CallContext) throws -> ToolOutput {
        let query = try args.string("query", maxLength: 200)
        let sort = try args.oneOf("sort", ["name", "size"], default: "name")
        let includeSizes = try args.bool("include_sizes", default: true)
        let limit = try args.int("limit", default: 100, range: 1...1000)
        if sort == "size", !includeSizes { throw ToolFailure("sort: size needs include_sizes: true") }

        var apps = AppCatalog(locations: env.locations).listApps()
        if let query, !query.isEmpty {
            apps = apps.filter { $0.name.localizedCaseInsensitiveContains(query) || ($0.bundleIdentifier ?? "").localizedCaseInsensitiveContains(query) }
        }
        var sizes: [String: Int64] = [:]
        if includeSizes {
            let toMeasure = sort == "size" ? apps : Array(apps.prefix(limit))
            for (index, app) in toMeasure.enumerated() {
                if context.isCancelled() { throw CancellationError() }
                context.progress(Double(index), Double(toMeasure.count), "Measuring \(app.name)")
                sizes[app.id] = appSize(app, context)
            }
            if sort == "size" { apps.sort { (sizes[$0.id] ?? 0) > (sizes[$1.id] ?? 0) } }
        }
        let paths = RunningApps.executablePaths()
        let shown = apps.prefix(limit)
        let list: [JSONValue] = shown.map { app in
            var pairs: [(String, JSONValue)] = [
                ("name", .string(app.name)),
                ("bundle_id", app.bundleIdentifier.map { .string($0) } ?? .null),
                ("version", app.version.map { .string($0) } ?? .null),
                ("path", .string(appPathText(app))),
            ]
            if let size = sizes[app.id] { pairs += ToolKit.bytes("size", size) }
            pairs.append(("running", .bool(RunningApps.isRunning(appPath: app.path, among: paths))))
            return .object(pairs)
        }
        var summary = "\(apps.count) apps\(query.map { " matching \"\($0)\"" } ?? "")."
        if apps.count > shown.count { summary += " Showing \(shown.count); raise limit or use query to see more." }
        return ToolOutput(structured: .object([
            ("summary", .string(summary)),
            ("total_apps", .int(Int64(apps.count))),
            ("returned_apps", .int(Int64(shown.count))),
            ("apps", .array(list)),
        ]))
    }

    // MARK: - get_app_removal_plan

    static func matchName(_ match: RemovalItem.Match) -> String {
        switch match {
        case .appBundle: return "app_bundle"
        case .bundleIdentifier: return "bundle_id"
        case .appName: return "app_name"
        }
    }

    func appRemovalPlan(_ args: Arguments, _ context: CallContext) throws -> ToolOutput {
        let bundleID = try args.string("bundle_id", maxLength: 300)
        let name = try args.string("name", maxLength: 300)
        guard bundleID != nil || name != nil else { throw ToolFailure("Give bundle_id or name (see list_apps).") }
        let apps = AppCatalog(locations: env.locations).listApps()
        let matches: [AppInfo]
        if let bundleID {
            matches = apps.filter { ($0.bundleIdentifier ?? "").caseInsensitiveCompare(bundleID) == .orderedSame }
        } else {
            let wanted = name!.hasSuffix(".app") ? String(name!.dropLast(4)) : name!
            matches = apps.filter { $0.name.caseInsensitiveCompare(wanted) == .orderedSame }
        }
        guard !matches.isEmpty else { throw ToolFailure("No installed app matches. Call list_apps to see the installed apps.") }
        guard matches.count == 1, let app = matches.first else {
            let list = matches.map { "\($0.name) (\($0.bundleIdentifier ?? "no bundle id"), \(appPathText($0)))" }.joined(separator: "; ")
            throw ToolFailure("More than one app matches: \(list). Use bundle_id, or ask the user which one.")
        }
        let plan = RelatedFilesFinder(locations: env.locations).plan(for: app, isCancelled: context.isCancelled)
        if context.isCancelled() { throw CancellationError() }
        let scan = store.add(.appPlan(plan), prefix: "plan", itemPrefix: "a", coreIDs: plan.items.map(\.id),
                             now: env.now(), lifetime: env.scanLifetime)
        let running = env.isAppRunning(app.path)
        let items: [JSONValue] = plan.items.map { item in
            .object([
                ("id", .string(scan.serverIDs[item.id] ?? "")),
                ("kind", .string(item.kind)),
                ("match", .string(ToolKit.matchName(item.match))),
                ("path", .string(tilde(item.path))),
            ] + ToolKit.bytes("size", item.size) + [
                ("grade", .string(item.match == .appName ? "caution" : "safe")),
                ("selected_by_default", .bool(item.isSelectedByDefault)),
            ])
        }
        let defaultIDs = plan.items.filter(\.isSelectedByDefault).compactMap { scan.serverIDs[$0.id] }
        var summary = "\(app.name): \(plan.items.count) items, \(formatBytesShort(plan.totalSize)) in total; everything goes to the Trash."
        if plan.items.contains(where: { $0.match == .appName }) {
            summary += " Items matched only by app name are graded caution and not selected by default."
        }
        if running { summary += " The app is running now: the user must quit it before uninstall_app can proceed." }
        let appJSON: JSONValue = .object([
            ("name", .string(app.name)),
            ("bundle_id", app.bundleIdentifier.map { .string($0) } ?? .null),
            ("version", app.version.map { .string($0) } ?? .null),
            ("path", .string(appPathText(app))),
            ("running", .bool(running)),
        ])
        let pairs: [(String, JSONValue)] = [
            ("plan_id", .string(scan.id)),
            ("expires_in_seconds", expiresIn),
            ("summary", .string(summary)),
            ("app", appJSON),
        ] + ToolKit.bytes("total", plan.totalSize) + [
            ("default_item_ids", .array(defaultIDs.map { .string($0) })),
            ("items", .array(items)),
        ]
        return ToolOutput(structured: .object(pairs))
    }
}
