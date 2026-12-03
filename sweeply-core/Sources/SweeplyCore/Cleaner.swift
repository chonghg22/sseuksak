import Foundation

/// 휴지통 이동 방법. 앱은 `SystemTrasher`(FileManager.trashItem)를 쓰고, 시험은 임시 폴더로 옮기는 가짜를 넣는다.
public protocol Trasher: Sendable {
    func moveToTrash(_ url: URL) throws
}

public struct SystemTrasher: Trasher {
    public init() {}
    public func moveToTrash(_ url: URL) throws {
        try FileManager.default.trashItem(at: url, resultingItemURL: nil)
    }
}

/// 이 앱에서 파일을 지우거나 휴지통으로 옮기는 유일한 곳.
///
/// - 바로 삭제(`delete`)는 정크(캐시 · 로그 · 휴지통 비우기)에만 쓰고, `deleteGuard`의 허용 루트 안만 지운다.
/// - 휴지통 이동(`moveToTrash`)은 사용자 파일(큰 파일 · 앱 · 앱 관련 파일)에 쓰고, `trashGuard`의 허용 루트 안만 옮긴다.
/// - 경로마다 `PathGuard`로 검사하고, 실패한 항목은 건너뛰어 결과에 적는다.
/// - 바깥에서 부르는 입구는 "스캔 결과 + 항목 ID"만 받는다. 임의 경로는 받지 않는다.
public final class Cleaner: @unchecked Sendable {
    public enum Mode: Sendable { case delete, moveToTrash }

    public let deleteGuard: PathGuard
    public let trashGuard: PathGuard
    let trasher: Trasher
    let home: URL
    let simctl: (any Simctl)?
    /// 앱을 휴지통으로 옮긴 뒤 Launchpad · Dock에 남은 그 앱의 칸을 없앤다(실제 환경에서만 넣는다. 시험 · 가짜 홈은 nil).
    public var appLeftovers: AppLeftoverCleaner?

    public init(deleteGuard: PathGuard, trashGuard: PathGuard, trasher: Trasher = SystemTrasher(), home: URL,
                simctl: (any Simctl)? = nil) {
        self.deleteGuard = deleteGuard
        self.trashGuard = trashGuard
        self.trasher = trasher
        self.home = home
        self.simctl = simctl
    }

    /// 실제 사용자 환경용 정리기.
    public convenience init(locations: UserLocations, trasher: Trasher = SystemTrasher(), simctl: (any Simctl)? = nil) {
        self.init(
            deleteGuard: PathGuard(allowedRoots: locations.junkDeleteRoots, protected: locations.protectedFolders),
            trashGuard: PathGuard(allowedRoots: locations.trashRoots, protected: locations.protectedFolders),
            trasher: trasher,
            home: locations.home,
            simctl: simctl ?? (locations.home == UserLocations.current.home ? SystemSimctl() : nil)
        )
    }

    // MARK: - 항목 ID로 정리

    /// 정크 스캔 결과에서 고른 항목을 바로 삭제한다. "안내" 항목(Docker)과 모르는 ID는 건너뛴다.
    public func clean(itemIDs: Set<String>, in result: JunkScanResult,
                      isCancelled: () -> Bool = { false },
                      progress: (Int, Int) -> Void = { _, _ in }) -> CleanReport {
        var report = CleanReport()
        var targets: [URL] = []
        // "지원 끝난 기기"를 런타임보다 먼저 처리한다. 런타임을 먼저 지우면 그 런타임의 기기가
        // 새로 "지원 끝남"이 되어, 확인 창에 보여 준 목록과 달라져 건너뛰게 된다.
        let unavailableID = SimulatorInventory.unavailableItemID
        let ordered = itemIDs.sorted { a, b in
            (a == unavailableID) != (b == unavailableID) ? a == unavailableID : a < b
        }
        for id in ordered {
            guard let item = result.item(id: id) else {
                report.skipped.append(.init(path: id, reason: "스캔 결과에 없는 항목"))
                continue
            }
            guard item.isRemovable else {
                report.skipped.append(.init(path: item.name, reason: item.simulator?.protectionReason ?? "지우지 않는 항목(안내만 또는 삭제 불가)"))
                continue
            }
            if item.category == .simulatorRuntimes {
                if isCancelled() {
                    report.skipped.append(.init(path: item.name, reason: "취소됨"))
                    continue
                }
                do {
                    guard let simctl, let info = item.simulator else { throw SimulatorError("simctl을 사용할 수 없음") }
                    // 지우기 직전에 simctl로 다시 읽는다. 확인 창을 보는 동안 Xcode 기본 런타임이나
                    // 지원 끝난 기기 목록이 바뀌었으면 지우지 않는다(확인 창에 보여 준 것만 지운다).
                    let fresh = try SimulatorInventory(simctl: simctl)
                    guard let current = fresh.items.first(where: { $0.id == item.id }), current.isRemovable,
                          current.simulator == info else {
                        throw SimulatorError("스캔 뒤 런타임 또는 기기 정보가 바뀌었습니다. 다시 스캔하세요.")
                    }
                    if info.unavailableDevices != nil {
                        _ = try simctl.run(.deleteUnavailable)
                    } else {
                        _ = try simctl.run(.deleteRuntime(info.identifier))
                    }
                    report.processedCount += 1
                    // simctl은 지우기를 뒤에서 이어 할 수 있고, 용량은 이미지 크기일 뿐 실제로 확보한 양이 아니다.
                    // 그래서 확보 용량(freedBytes)에 더하지 않는다.
                    report.notes.append("\(item.name): simctl 정리 요청 완료 · 실제 확보 용량은 디스크 여유 공간에서 확인하세요.")
                } catch {
                    report.skipped.append(.init(path: item.name, reason: Cleaner.reason(for: error)))
                }
                continue
            }
            targets += item.targets.map { URL(fileURLWithPath: $0, isDirectory: false) }
        }
        report.merge(remove(targets, mode: .delete, isCancelled: isCancelled, progress: progress))
        return report
    }

    /// 큰 파일 스캔 결과에서 고른 파일을 휴지통으로 옮긴다.
    public func moveToTrash(fileIDs: Set<String>, in result: LargeFileScanResult,
                            progress: (Int, Int) -> Void = { _, _ in }) -> CleanReport {
        var report = CleanReport()
        var targets: [URL] = []
        for id in fileIDs.sorted() {
            guard let file = result.file(id: id) else {
                report.skipped.append(.init(path: id, reason: "스캔 결과에 없는 항목"))
                continue
            }
            targets.append(URL(fileURLWithPath: file.path, isDirectory: false))
        }
        report.merge(remove(targets, mode: .moveToTrash, progress: progress))
        return report
    }

    /// 앱 제거 계획에서 고른 항목(앱 번들 · 관련 파일)을 휴지통으로 옮긴다.
    public func moveToTrash(itemIDs: Set<String>, in plan: AppRemovalPlan,
                            progress: (Int, Int) -> Void = { _, _ in }) -> CleanReport {
        var report = CleanReport()
        var targets: [URL] = []
        for id in itemIDs.sorted() {
            guard let item = plan.item(id: id) else {
                report.skipped.append(.init(path: id, reason: "제거 목록에 없는 항목"))
                continue
            }
            targets.append(URL(fileURLWithPath: item.path, isDirectory: false))
        }
        report.merge(remove(targets, mode: .moveToTrash, progress: progress))
        // 앱 번들을 실제로 옮겼으면 Launchpad · Dock에 남은 칸을 정리한다
        let app = plan.app
        if let leftovers = appLeftovers, let bundleID = app.bundleIdentifier, itemIDs.contains(app.id),
           !report.skipped.contains(where: { $0.path == display(URL(fileURLWithPath: app.path)) || $0.path == app.id }),
           !FileManager.default.fileExists(atPath: app.path) {
            if let note = leftovers.cleanUp(bundleID: bundleID, removedAppPath: app.path).summary {
                report.notes.append(note)
            }
        }
        return report
    }

    // MARK: - 경로 단위(내부 전용)

    /// 경로마다 검사한 뒤 지우거나 옮긴다. 바깥에는 열지 않는다 — 항목 ID 입구를 쓴다.
    func remove(_ urls: [URL], mode: Mode,
                isCancelled: () -> Bool = { false },
                progress: (Int, Int) -> Void = { _, _ in }) -> CleanReport {
        var report = CleanReport()
        let pathGuard = mode == .delete ? deleteGuard : trashGuard
        var seen = Set<String>()
        for (index, url) in urls.enumerated() {
            progress(index, urls.count)
            if isCancelled() {
                report.skipped.append(.init(path: display(url), reason: "취소됨"))
                continue
            }
            let canonical: String
            switch pathGuard.check(url) {
            case .success(let path): canonical = path
            case .failure(let rejection):
                report.skipped.append(.init(path: display(url), reason: rejection.description))
                continue
            }
            // 같은 항목이 두 번 들어오거나, 이미 지운 폴더 안의 항목이면 건너뛴다
            if seen.contains(canonical) || seen.contains(where: { canonical.hasPrefix($0 + "/") }) { continue }
            seen.insert(canonical)

            // isDirectory: false — 링크가 폴더를 가리켜도 경로 끝에 "/"가 붙지 않게 한다
            // ("link/"는 링크가 아니라 링크가 가리키는 폴더를 뜻한다).
            let target = URL(fileURLWithPath: canonical, isDirectory: false)
            var st = stat()
            let isLink = lstat(canonical, &st) == 0 && (st.st_mode & S_IFMT) == S_IFLNK
            // 휴지통 이동은 링크를 옮기지 않는다(시스템 휴지통 기능이 링크를 따라갈 수 있다).
            // 큰 파일 · 앱 목록에는 링크가 나오지 않으므로 앱 관련 파일 중 링크인 것만 여기에 걸린다.
            if mode == .moveToTrash, isLink {
                report.skipped.append(.init(path: display(target), reason: "심볼릭 링크라 옮기지 않음"))
                continue
            }
            // 폴더를 통째로 지울 때 그 안에 다른 볼륨(디스크 이미지 · 네트워크 드라이브)이 붙어 있으면
            // 그 볼륨의 파일까지 지워진다. 그런 폴더는 건너뛴다.
            if mode == .delete, !isLink, Cleaner.crossesVolume(canonical) {
                report.skipped.append(.init(path: display(target), reason: "다른 볼륨이 연결된 폴더라 건너뜀"))
                continue
            }
            let before = SizeCalculator.measure(target).bytes
            do {
                switch mode {
                case .delete:
                    if isLink {
                        // 심볼릭 링크는 따라가지 않고 링크만 지운다
                        guard unlink(canonical) == 0 else {
                            throw NSError(domain: NSPOSIXErrorDomain, code: Int(errno))
                        }
                    } else {
                        // removeItem은 폴더 안의 심볼릭 링크도 따라가지 않는다(링크만 지운다)
                        try FileManager.default.removeItem(at: target)
                    }
                    report.freedBytes += before
                case .moveToTrash:
                    try trasher.moveToTrash(target)
                    report.trashedBytes += before
                }
                report.processedCount += 1
            } catch {
                // 폴더 일부만 지워졌을 수 있다: 남은 크기를 다시 재어 확보한 만큼만 센다
                if mode == .delete {
                    var st = stat()
                    let remaining = lstat(canonical, &st) == 0 ? SizeCalculator.measure(target).bytes : 0
                    report.freedBytes += max(0, before - remaining)
                }
                report.skipped.append(.init(path: display(target), reason: Cleaner.reason(for: error)))
            }
        }
        progress(urls.count, urls.count)
        return report
    }

    func display(_ url: URL) -> String { tildePath(url, home: home) }

    /// 폴더가 부모 폴더와 다른 볼륨이거나(그 자리에 볼륨이 붙음), 안 어딘가에 다른 볼륨이 붙어 있으면 true.
    /// 심볼릭 링크는 따라가지 않는다. 폴더가 아니면 false.
    static func crossesVolume(_ path: String) -> Bool {
        var st = stat()
        guard lstat(path, &st) == 0, (st.st_mode & S_IFMT) == S_IFDIR else { return false }
        var parent = stat()
        guard lstat((path as NSString).deletingLastPathComponent, &parent) == 0 else { return true }
        let device = st.st_dev
        if device != parent.st_dev { return true }
        let keys: [URLResourceKey] = [.isDirectoryKey, .isSymbolicLinkKey]
        guard let enumerator = FileManager.default.enumerator(
            at: URL(fileURLWithPath: path, isDirectory: true), includingPropertiesForKeys: keys, options: [],
            errorHandler: { _, _ in true }
        ) else { return true }
        for case let child as URL in enumerator {
            guard let v = try? child.resourceValues(forKeys: Set(keys)),
                  v.isDirectory == true, v.isSymbolicLink != true else { continue }
            var cst = stat()
            if lstat(child.path, &cst) == 0, cst.st_dev != device { return true }
        }
        return false
    }

    static func reason(for error: Error) -> String {
        let ns = error as NSError
        if ns.domain == NSCocoaErrorDomain {
            switch ns.code {
            case NSFileWriteNoPermissionError, NSFileReadNoPermissionError: return "권한 없음"
            case NSFileNoSuchFileError, NSFileReadNoSuchFileError: return "항목이 없음"
            case NSFileWriteVolumeReadOnlyError: return "읽기 전용 디스크"
            default: break
            }
        }
        let underlying = ns.domain == NSPOSIXErrorDomain ? ns : ns.userInfo[NSUnderlyingErrorKey] as? NSError
        if let posix = underlying, posix.domain == NSPOSIXErrorDomain {
            if posix.code == Int(EPERM) || posix.code == Int(EACCES) { return "권한 없음" }
            if posix.code == Int(EBUSY) { return "사용 중" }
        }
        return ns.localizedDescription
    }
}
