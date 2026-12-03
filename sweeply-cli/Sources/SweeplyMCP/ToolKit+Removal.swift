import Foundation
import SweeplyCore

/// 지우는 도구 세 개의 공통 흐름: 검사 → 미리보기(토큰) → 토큰 확인 → macOS 확인 창 → `Cleaner`로 실행.
extension ToolKit {
    /// 고른 항목 하나(보여 주기 · 검사용)
    struct Entry {
        var serverID: String
        var coreID: String
        /// 확인 창에 보일 한 줄
        var line: String
        var name: String
        var path: String
        var size: Int64
        var grade: String
        var note: String?
        /// 크기가 simctl이 알려 준 런타임 크기(최대치)다
        var sizeIsUpperBound = false
    }

    static let upperBoundWarningKO = "시뮬레이터 런타임 용량은 simctl이 알려 준 최대치예요. 실제로는 덜 비워질 수 있어요."
    static let upperBoundWarningEN = "Simulator runtime sizes are upper bounds reported by simctl. The space actually freed can be much smaller (Apple's source files may stay in /System/Library/AssetsV2); the result reports the free-space change measured before and after."

    struct RemovalSpec {
        var tool: String
        var scanKey: String
        var idsKey: String
        var kind: StoredScan.Kind
        var rescanTool: String
        /// 확인 창 · 미리보기의 동작 이름(한국어)
        var actionTitle: String
        var confirmLabel: String
        var permanent: Bool
        var fixedWarnings: [String]
    }

    static let unnamedClient = "이름을 밝히지 않은 AI 앱"

    /// 앱이 밝힌 이름을 확인 창에 넣을 수 있게 다듬는다(제어 문자 제거, 길이 제한).
    static func displayName(_ raw: String?) -> String {
        guard let raw else { return unnamedClient }
        let cleaned = String(raw.unicodeScalars.filter { !CharacterSet.controlCharacters.contains($0) && $0 != "\u{202E}" && $0 != "\u{202D}" })
            .trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleaned.isEmpty else { return unnamedClient }
        return cleaned.count > 60 ? String(cleaned.prefix(60)) + "…" : cleaned
    }

    // MARK: - 도구별 입구

    func cleanJunk(_ args: Arguments, _ context: CallContext) throws -> ToolOutput {
        let spec = RemovalSpec(tool: "clean_junk", scanKey: "scan_id", idsKey: "item_ids", kind: .junk, rescanTool: "scan_junk",
                               actionTitle: "정크 정리", confirmLabel: "지우기", permanent: true,
                               fixedWarnings: ["Deleted items are removed permanently. They do not go to the Trash and cannot be restored."])
        return try performRemoval(spec, args, context, entries: { scan, coreIDs in
            guard case .junk(let result) = scan.payload else { return [] }
            return try coreIDs.map { coreID in
                guard let item = result.item(id: coreID) else { throw ToolFailure("Item disappeared from the scan.") }
                return Entry(serverID: scan.serverIDs[coreID] ?? coreID, coreID: coreID,
                             line: "\(item.category.title) · \(item.name) — \(item.simulator != nil && item.simulator?.sizeBytes == nil ? "용량 정보 없음" : item.sizeIsUpperBound ? "최대 \(formatBytesShort(item.size))" : formatBytesShort(item.size))",
                             name: item.name, path: item.displayPath, size: item.size,
                             grade: item.isRemovable ? ToolKit.grade(item.safety) : "info_only",
                             note: item.note ?? item.category.summary, sizeIsUpperBound: item.sizeIsUpperBound)
            }
        }, check: { _ in nil }, execute: { scan, coreIDs in
            guard case .junk(let result) = scan.payload else { return CleanReport() }
            return self.env.cleaner.clean(itemIDs: Set(coreIDs), in: result, isCancelled: context.isCancelled)
        })
    }

    func moveFiles(_ args: Arguments, _ context: CallContext) throws -> ToolOutput {
        let spec = RemovalSpec(tool: "move_files_to_trash", scanKey: "scan_id", idsKey: "file_ids", kind: .largeFiles,
                               rescanTool: "find_large_files", actionTitle: "큰 파일 휴지통 이동",
                               confirmLabel: "휴지통으로 옮기기", permanent: false,
                               fixedWarnings: ["Files go to the Trash. The user can restore them until the Trash is emptied; space is freed only after emptying it."])
        return try performRemoval(spec, args, context, entries: { scan, coreIDs in
            guard case .largeFiles(let result) = scan.payload else { return [] }
            return try coreIDs.map { coreID in
                guard let file = result.file(id: coreID) else { throw ToolFailure("File disappeared from the scan.") }
                return Entry(serverID: scan.serverIDs[coreID] ?? coreID, coreID: coreID,
                             line: "\(file.id) — \(formatBytesShort(file.size))",
                             name: file.name, path: file.id, size: file.size, grade: "trash", note: nil)
            }
        }, check: { _ in nil }, execute: { scan, coreIDs in
            guard case .largeFiles(let result) = scan.payload else { return CleanReport() }
            return self.env.cleaner.moveToTrash(fileIDs: Set(coreIDs), in: result)
        })
    }

    func uninstallApp(_ args: Arguments, _ context: CallContext) throws -> ToolOutput {
        let spec = RemovalSpec(tool: "uninstall_app", scanKey: "plan_id", idsKey: "item_ids", kind: .appPlan,
                               rescanTool: "get_app_removal_plan", actionTitle: "앱 제거",
                               confirmLabel: "휴지통으로 옮기기", permanent: false,
                               fixedWarnings: ["The selected items go to the Trash. The user can restore them until the Trash is emptied."])
        return try performRemoval(spec, args, context, entries: { scan, coreIDs in
            guard case .appPlan(let plan) = scan.payload else { return [] }
            return try coreIDs.map { coreID in
                guard let item = plan.item(id: coreID) else { throw ToolFailure("Item disappeared from the plan.") }
                let path = self.tilde(item.path)
                return Entry(serverID: scan.serverIDs[coreID] ?? coreID, coreID: coreID,
                             line: "\(item.kind) · \(path) — \(formatBytesShort(item.size))",
                             name: item.match == .appBundle ? plan.app.name : (item.path as NSString).lastPathComponent,
                             path: path, size: item.size, grade: item.match == .appName ? "caution" : "safe",
                             note: item.match == .appName ? "이름만 앱과 같은 폴더입니다. 다른 프로그램의 것일 수 있습니다." : nil)
            }
        }, check: { scan in
            guard case .appPlan(let plan) = scan.payload else { return nil }
            if self.env.isAppRunning(plan.app.path) {
                return "\(plan.app.name) is running. Ask the user to quit it first, then call uninstall_app again."
            }
            return nil
        }, execute: { scan, coreIDs in
            guard case .appPlan(let plan) = scan.payload else { return CleanReport() }
            return self.env.cleaner.moveToTrash(itemIDs: Set(coreIDs), in: plan)
        })
    }

    // MARK: - 공통 흐름

    func performRemoval(_ spec: RemovalSpec, _ args: Arguments, _ context: CallContext,
                        entries makeEntries: (StoredScan, [String]) throws -> [Entry],
                        check: (StoredScan) -> String?,
                        execute: (StoredScan, [String]) -> CleanReport) throws -> ToolOutput {
        let scanID = try args.string(spec.scanKey, required: true, maxLength: 200)!
        let requested = try args.stringArray(spec.idsKey, required: true, maxCount: spec.kind == .junk ? 2000 : 1000)
        let allowCaution = spec.kind == .largeFiles ? false : try args.bool("allow_caution", default: false)
        let tokenValue = try args.string("confirm_token", maxLength: 200)

        // 1. 이 프로세스가 만든 결과인지
        let scan: StoredScan
        switch store.scan(scanID, now: env.now()) {
        case .success(let found): scan = found
        case .failure:
            throw ToolFailure("Unknown or expired \(spec.scanKey). Results are kept for \(Int(env.scanLifetime / 60)) minutes in this server process only. Call \(spec.rescanTool) again.")
        }
        guard scan.kind == spec.kind else {
            throw ToolFailure("\(spec.scanKey) \(scanID) is a \(scan.kind.rawValue) result; \(spec.tool) needs a result from \(spec.rescanTool).")
        }

        // 2. 항목 ID가 모두 이 결과의 것인지
        var ids: [String] = []
        for id in requested where !ids.contains(id) { ids.append(id) }
        var problems: [String] = []
        var coreIDs: [String] = []
        for id in ids {
            if let coreID = scan.coreIDs[id] {
                if scan.processed.contains(id) { problems.append("\(id): already processed; scan again") } else { coreIDs.append(coreID) }
            } else if let at = id.lastIndex(of: "@"), id[id.index(after: at)...] != scan.tag {
                problems.append("\(id): belongs to a different scan")
            } else {
                problems.append("\(id): not in this result")
            }
        }
        guard problems.isEmpty else {
            throw ToolFailure("Rejected, nothing was removed. " + problems.prefix(10).joined(separator: "; ")
                              + (problems.count > 10 ? "; and \(problems.count - 10) more" : "") + ".")
        }
        let entries = try makeEntries(scan, coreIDs)

        // 3. 등급 규칙
        let infoOnly = entries.filter { $0.grade == "info_only" }
        if !infoOnly.isEmpty {
            throw ToolFailure("Rejected, nothing was removed. These items are info_only and cannot be removed with \(AppIdentity.displayName): "
                              + infoOnly.map { "\($0.serverID) (\($0.name))" }.joined(separator: ", ") + ".")
        }
        let caution = entries.filter { $0.grade == "caution" }
        if !caution.isEmpty, !allowCaution {
            throw ToolFailure("Rejected, nothing was removed. These items are graded caution and need allow_caution: true, which you should set only if the user explicitly asked for them: "
                              + caution.prefix(20).map { "\($0.serverID) (\($0.name))" }.joined(separator: ", ") + ".")
        }
        if let reason = check(scan) { throw ToolFailure("Rejected, nothing was removed. " + reason) }

        let total = entries.reduce(Int64(0)) { $0 + $1.size }
        let upperBound = entries.contains(where: \.sizeIsUpperBound)
        var warnings = spec.fixedWarnings
        if upperBound { warnings.append(ToolKit.upperBoundWarningEN) }
        warnings += caution.map { "\($0.name): \($0.note ?? "graded caution")" }

        // 4. 토큰이 없으면 미리보기만
        guard let tokenValue else {
            let token = store.issueToken(tool: spec.tool, scanID: scan.id, itemIDs: ids, allowCaution: allowCaution,
                                         now: env.now(), lifetime: env.tokenLifetime)
            return preview(spec, scan: scan, ids: ids, allowCaution: allowCaution, entries: entries, total: total,
                           warnings: warnings, token: token)
        }

        // 5. 토큰 확인(한 번만 쓰인다)
        if let reason = cooldownReason() { throw ToolFailure(reason) }
        switch store.redeemToken(tokenValue, tool: spec.tool, scanID: scan.id, itemIDs: ids, allowCaution: allowCaution, now: env.now()) {
        case .success: break
        case .failure(.mismatch):
            throw ToolFailure("confirm_token does not match this selection (it was issued for a different \(spec.scanKey), item list or allow_caution). The token is now used up. Nothing was removed. Call \(spec.tool) without confirm_token for a new preview and show it to the user.")
        case .failure:
            throw ToolFailure("confirm_token is unknown, expired or already used. Nothing was removed. Call \(spec.tool) without confirm_token for a new preview and show it to the user.")
        }
        if context.isCancelled() { return cancelled(spec, reason: "request_cancelled") }

        // 6. 사람이 확인 창에서 눌러야 한다
        var request = ConfirmationRequest(
            clientName: ToolKit.displayName(context.clientName), actionTitle: spec.actionTitle,
            confirmLabel: spec.confirmLabel, permanent: spec.permanent, lines: entries.map(\.line),
            itemCount: entries.count, totalBytes: total,
            warnings: (upperBound ? [ToolKit.upperBoundWarningKO] : []) + caution.map { "주의 · \($0.name): \($0.note ?? "")" },
            timeout: env.confirmationTimeout)
        request.totalIsUpperBound = upperBound
        switch env.confirmer.confirm(request) {
        case .approved: break
        case .cancelled:
            noteCancelled()
            return cancelled(spec, reason: "user_cancelled")
        case .timedOut:
            noteCancelled()
            return cancelled(spec, reason: "timed_out")
        case .unavailable(let reason):
            return ToolOutput(structured: [
                "status": "refused",
                "summary": .string("Nothing was removed: the confirmation dialog could not be shown on this Mac (\(reason)). \(AppIdentity.displayName) only removes files after the user confirms on screen."),
            ], isError: true)
        }
        // 확인하는 동안 요청이 취소됐거나 앱이 켜졌으면 하지 않는다
        if context.isCancelled() { return cancelled(spec, reason: "request_cancelled") }
        if let reason = check(scan) { throw ToolFailure("Nothing was removed. " + reason) }

        // 7. 실행(모든 경로는 Cleaner · PathGuard를 거친다)
        let report = execute(scan, coreIDs)
        store.markProcessed(scan.id, ids: Set(ids))
        return done(spec, report: report, selected: entries.count)
    }

    func cooldownReason() -> String? {
        lock.lock()
        defer { lock.unlock() }
        guard let last = lastCancelledAt else { return nil }
        let wait = env.cancelCooldown - env.now().timeIntervalSince(last)
        guard wait > 0 else { return nil }
        return "The user just cancelled a confirmation dialog. Nothing was removed. Do not retry on your own; ask the user first (try again in \(Int(wait.rounded(.up))) seconds if they want to)."
    }

    func noteCancelled() {
        lock.lock()
        lastCancelledAt = env.now()
        lock.unlock()
    }

    func preview(_ spec: RemovalSpec, scan: StoredScan, ids: [String], allowCaution: Bool, entries: [Entry], total: Int64,
                 warnings: [String], token: ConfirmToken) -> ToolOutput {
        let verb = spec.permanent ? "permanently deleted" : "moved to the Trash"
        let upperBound = entries.contains(where: \.sizeIsUpperBound)
        let summary = "Preview only — nothing has been removed yet. \(entries.count) items, \(upperBound ? "up to " : "")\(formatBytesShort(total)) in total, would be \(verb). "
            + "Show this to the user and ask for consent before calling \(spec.tool) again with confirm_token."
        var argsEcho: [(String, JSONValue)] = [
            (spec.scanKey, .string(scan.id)),
            (spec.idsKey, .array(ids.map { .string($0) })),
        ]
        if spec.kind != .largeFiles { argsEcho.append(("allow_caution", .bool(allowCaution))) }
        argsEcho.append(("confirm_token", .string(token.token)))
        let shown = entries.prefix(200)
        let items: [JSONValue] = shown.map { entry in
            .obj([
                ("id", .string(entry.serverID)),
                ("name", .string(entry.name)),
                ("path", .string(entry.path)),
                ("size_bytes", .int(entry.size)),
                ("size", .string(entry.sizeIsUpperBound ? "최대 \(formatBytesShort(entry.size))" : formatBytesShort(entry.size))),
                ("size_is_upper_bound", entry.sizeIsUpperBound ? .bool(true) : nil),
                ("grade", entry.grade == "trash" ? nil : .string(entry.grade)),
                ("what_you_lose", JSONValue.str(entry.note)),
            ])
        }
        let pairs: [(String, JSONValue)] = [
            ("status", "preview"),
            ("summary", .string(summary)),
            ("action", .string(spec.permanent ? "delete_permanently" : "move_to_trash")),
            ("item_count", .int(Int64(entries.count))),
        ] + ToolKit.bytes("total", total) + [
            ("total_is_upper_bound", .bool(upperBound)),
            ("items", .array(items)),
            ("warnings", .array(warnings.map { .string($0) })),
            ("confirm_token", .string(token.token)),
            ("token_expires_in_seconds", .int(Int64(env.tokenLifetime))),
            ("next_step", .string("If the user agrees, call \(spec.tool) with exactly these arguments. A macOS dialog will then ask the user on screen; nothing is removed unless they click \"\(spec.confirmLabel)\".")),
            ("confirm_call_arguments", .object(argsEcho)),
        ]
        return ToolOutput(structured: .object(pairs))
    }

    func cancelled(_ spec: RemovalSpec, reason: String) -> ToolOutput {
        let text: String
        switch reason {
        case "timed_out": text = "The user did not answer the confirmation dialog in time, so it was cancelled. Nothing was removed. Do not retry unless the user asks."
        case "request_cancelled": text = "The request was cancelled. Nothing was removed."
        default: text = "The user cancelled in the confirmation dialog. Nothing was removed. Do not retry unless the user asks."
        }
        return ToolOutput(structured: ["status": "cancelled", "summary": .string(text), "reason": .string(reason)])
    }

    func done(_ spec: RemovalSpec, report: CleanReport, selected: Int) -> ToolOutput {
        var summary: String
        if spec.permanent {
            summary = "Cleaned \(selected) selected items: deleted \(report.processedCount) files and folders, freeing \(formatBytesShort(report.freedBytes))."
        } else {
            summary = "Moved \(report.processedCount) of \(selected) selected items (\(formatBytesShort(report.trashedBytes))) to the Trash. Space is freed when the Trash is emptied."
        }
        if !report.skipped.isEmpty { summary += " Skipped \(report.skipped.count) (see skipped for reasons)." }
        if report.simulatorCount > 0 {
            // simctl 몫은 잰 값만 확보량으로 말한다(simctl이 알려 준 크기는 최대치일 뿐이다)
            if let measured = report.simulatorMeasuredBytes {
                summary += " The \(report.simulatorCount) simulator item(s) removed through xcrun simctl freed \(formatBytesShort(measured)), measured as the change in free disk space before and after (simctl reported up to \(formatBytesShort(report.simulatorReportedBytes)))."
                    + (report.simulatorFreedMuchLessThanReported ? " " + CleanReport.simulatorAssetsNoticeEN : "")
                    + (report.simulatorStillDeleting ? " Xcode was still deleting when measured, so more space may be freed later." : "")
            } else {
                summary += " The space freed by the \(report.simulatorCount) simulator item(s) removed through xcrun simctl could not be measured and is not included in the freed total (simctl reported up to \(formatBytesShort(report.simulatorReportedBytes)))."
            }
        }
        if !report.notes.isEmpty { summary += " Also: " + report.notes.joined(separator: " ") }
        var simulator: [(String, JSONValue)] = []
        if report.simulatorCount > 0 {
            simulator = [
                ("simulator_count", .int(Int64(report.simulatorCount))),
                ("simulator_measured_freed_bytes", report.simulatorMeasuredBytes.map { .int($0) } ?? .null),
                ("simulator_reported_bytes", .int(report.simulatorReportedBytes)),
                ("simulator_still_deleting", .bool(report.simulatorStillDeleting)),
                ("simulator_freed_much_less_than_reported", .bool(report.simulatorFreedMuchLessThanReported)),
            ]
        }
        let pairs: [(String, JSONValue)] = [
            ("status", "done"),
            ("summary", .string(summary)),
            ("selected_count", .int(Int64(selected))),
            ("processed_count", .int(Int64(report.processedCount))),
        ] + ToolKit.bytes("freed", report.freedBytes) + ToolKit.bytes("trashed", report.trashedBytes) + [
            ("skipped_count", .int(Int64(report.skipped.count))),
            ("skipped", .array(report.skipped.prefix(100).map { .object([("path", .string($0.path)), ("reason", .string($0.reason))]) })),
        ] + simulator
        return ToolOutput(structured: .object(pairs))
    }
}
