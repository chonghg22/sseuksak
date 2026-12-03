import Foundation
import Testing
@testable import SweeplyCore

/// Synthetic fixtures following simctl's UUID-keyed image inventory schema.
/// No test invokes live simctl or deletes installed runtimes/devices.
final class FakeSimctl: Simctl, @unchecked Sendable {
    static let old = "11111111-1111-1111-1111-111111111111"
    static let current = "22222222-2222-2222-2222-222222222222"
    static let watch = "33333333-3333-3333-3333-333333333333"
    var runtimeRows: [String: [String: Any]] = [
        old: ["identifier": old, "platformIdentifier": "com.apple.platform.iphonesimulator", "version": "17.5", "build": "21F79", "sizeBytes": 8_000_000_000, "lastUsedAt": "2025-01-01T12:00:00Z", "deletable": true],
        current: ["identifier": current, "platformIdentifier": "com.apple.platform.iphonesimulator", "version": "18.2", "build": "22C150", "sizeBytes": 9_000_000_000, "deletable": true],
        watch: ["identifier": watch, "platformIdentifier": "com.apple.platform.watchsimulator", "version": "11.2", "build": "22S99", "deletable": false],
    ]
    var matchRows: [String: [String: Any]] = [
        "iphoneos18.2": ["platform": "com.apple.platform.iphoneos", "sdkVersion": "18.2", "chosenRuntimeBuild": "22C150"],
        "watchos11.2": ["platform": "com.apple.platform.watchos", "sdkVersion": "11.2", "preferredBuild": "22S99"],
    ]
    var deviceRows: [[String: Any]] = [["udid": "44444444-4444-4444-4444-444444444444", "name": "iPhone old", "isAvailable": false]]
    var failRead: SimctlCommand?
    var failDelete = false
    /// 런타임을 지우면 그 런타임의 기기가 "지원 끝남"이 되는 것을 흉내 낸다
    var runtimeDeleteMakesDeviceUnavailable = false
    /// Xcode가 뒤에서 지우는 것처럼, 지운 런타임이 목록에서 사라지기까지 `.runtimes`를 읽는 횟수
    var runtimeVanishesAfterReads: Int?
    private var pendingRemoval: [String: Int] = [:]
    var commands: [SimctlCommand] = []
    func run(_ command: SimctlCommand) throws -> Data {
        commands.append(command)
        if command == failRead { throw SimulatorError("Xcode 없음") }
        let value: Any
        switch command {
        case .runtimes:
            for (id, left) in pendingRemoval {
                if left <= 1 { runtimeRows.removeValue(forKey: id); pendingRemoval.removeValue(forKey: id) } else { pendingRemoval[id] = left - 1 }
            }
            value = runtimeRows
        case .matches: value = matchRows
        case .sdks: value = [["platform": "iphonesimulator", "sdkVersion": "18.2"], ["platform": "watchsimulator", "productVersion": "11.2"]]
        case .devices: value = ["devices": ["com.apple.CoreSimulator.SimRuntime.iOS-16-0": deviceRows]]
        case .deleteRuntime, .deleteUnavailable:
            if failDelete { throw SimulatorError("runtime is busy") }
            if case .deleteRuntime(let id) = command, let reads = runtimeVanishesAfterReads { pendingRemoval[id] = reads }
            if case .deleteRuntime = command, runtimeDeleteMakesDeviceUnavailable {
                deviceRows.append(["udid": "55555555-5555-5555-5555-555555555555", "name": "iPhone 15 (17.5)", "isAvailable": false])
            }
            if command == .deleteUnavailable { deviceRows.removeAll { $0["isAvailable"] as? Bool == false } }
            return Data()
        }
        return try JSONSerialization.data(withJSONObject: value)
    }
    var deletes: [SimctlCommand] {
        commands.filter { switch $0 { case .deleteRuntime, .deleteUnavailable: return true; default: return false } }
    }
}

@Suite("시뮬레이터 런타임 안전 경계")
struct SimulatorRuntimeTests {
    func scan(_ fake: FakeSimctl) throws -> JunkScanResult {
        let temp = try TempDir()
        return try JunkScanner(locations: UserLocations(home: temp.url), simctl: fake).scan()
    }

    @Test func parsesFactsAndDefaultsAreOff() throws {
        let result = try scan(FakeSimctl())
        #expect(result.items.count == 4)
        #expect(result.items.allSatisfy { $0.category == .simulatorRuntimes && $0.safety == .caution && $0.targets.isEmpty })
        #expect(result.defaultSelection.isEmpty)
        let old = try #require(result.items.first { $0.simulator?.identifier == FakeSimctl.old })
        #expect(old.size == 8_000_000_000)
        #expect(old.simulator?.platform == "com.apple.platform.iphonesimulator")
        #expect(old.simulator?.lastUsedAt == "2025-01-01T12:00:00Z")
        #expect(old.isRemovable)
        let current = try #require(result.items.first { $0.simulator?.identifier == FakeSimctl.current })
        #expect(current.simulator?.isInUse == true)
        #expect(!current.isRemovable)
        #expect(current.simulator?.lastUsedAt == nil)
        let watch = try #require(result.items.first { $0.simulator?.identifier == FakeSimctl.watch })
        #expect(watch.simulator?.isInUse == true)
        #expect(watch.simulator?.sizeBytes == nil)
        #expect(watch.simulator?.deletable == false)
        #expect(!watch.isRemovable)
    }

    @Test func selectedXcodeDefaultAndLatestPerPlatform() throws {
        let fake = FakeSimctl()
        // Xcode chooses an older runtime; a newer beta must not erase that protection.
        fake.matchRows["iphoneos18.2"]?["chosenRuntimeBuild"] = "21F79"
        let result = try scan(fake)
        #expect(result.items.filter { $0.simulator?.isInUse == true }.count == 3)
        #expect(result.items.filter { $0.simulator?.unavailableDevices == nil }.allSatisfy { !$0.isRemovable })
    }

    @Test func ignoresSDKMatchesFromOtherXcodeVersions() throws {
        let fake = FakeSimctl()
        fake.matchRows["iphoneos17.5"] = ["platform": "com.apple.platform.iphoneos", "sdkVersion": "17.5", "chosenRuntimeBuild": "21F79"]
        #expect(try scan(fake).items.first { $0.simulator?.identifier == FakeSimctl.old }?.isRemovable == true)
    }

    @Test func missingPlatformMatchFailsClosed() throws {
        let fake = FakeSimctl()
        fake.matchRows = [:]
        let old = try #require(try scan(fake).items.first { $0.simulator?.identifier == FakeSimctl.old })
        #expect(!old.isRemovable)
        #expect(old.simulator?.isInUse == false)
        #expect(old.simulator?.protectionReason != nil)
    }

    @Test func deletesOnlySelectedScannedID() throws {
        let fake = FakeSimctl()
        let result = try scan(fake)
        let temp = try TempDir()
        let cleaner = Cleaner(locations: UserLocations(home: temp.url), simctl: fake)
        let old = try #require(result.items.first { $0.simulator?.identifier == FakeSimctl.old })
        let report = cleaner.clean(itemIDs: [old.id, "--all", "$(touch /tmp/injected)", FakeSimctl.current], in: result)
        #expect(fake.deletes == [.deleteRuntime(FakeSimctl.old)])
        #expect(report.processedCount == 1)
        #expect(report.skippedCount == 3)
        #expect(report.freedBytes == 0) // image size is not measured freed space
        #expect(report.simulatorCount == 1)
        #expect(report.simulatorReportedBytes == 8_000_000_000)
        #expect(report.simulatorMeasuredBytes == nil) // 시험(가짜 홈)에서는 디스크 여유를 재지 않는다
        #expect(report.notes == [Cleaner.simulatorNote(report)])
        #expect(report.notes[0].contains("잴 수 없었어요"))
        #expect(report.notes[0].contains("최대 8 GB"))
    }

    @Test func measuredFreeSpaceIsTheFreedAmountNotTheReportedSize() throws {
        let fake = FakeSimctl()
        fake.runtimeVanishesAfterReads = 1
        let result = try scan(fake)
        let temp = try TempDir()
        var cleaner = Cleaner(locations: UserLocations(home: temp.url), simctl: fake)
        let readings = FreeSpaceReadings([100_000_000_000, 103_700_000_000])
        cleaner.freeSpace = { readings.next() }
        let report = cleaner.clean(itemIDs: [SimulatorInventory.unavailableItemID, "simulatorRuntimes:\(FakeSimctl.old)"], in: result)
        #expect(fake.deletes == [.deleteUnavailable, .deleteRuntime(FakeSimctl.old)])
        #expect(readings.count == 2) // 처음 simctl을 부르기 직전과 모두 끝난 뒤, 두 번만 잰다
        #expect(report.simulatorCount == 2)
        #expect(report.simulatorReportedBytes == 8_000_000_000) // 최대치(기기 묶음은 용량 정보 없음)
        #expect(report.simulatorMeasuredBytes == 3_700_000_000)
        #expect(report.freedBytes == 3_700_000_000) // 결과 링의 합계와 분류 목록이 같은 값을 쓴다
        #expect(report.notes.count == 1)
        #expect(report.notes[0].contains("3.7 GB 늘었어요"))
        #expect(report.notes[0].contains("최대 8 GB"))
    }

    @Test(arguments: [
        (Int64(8_000_000_000), Int64?.none, false),          // 잴 수 없음 → 안내하지 않는다
        (8_000_000_000, 0, true),                            // 0B
        (8_000_000_000, 1_000_000_000, true),                // 실제 사례(8.84GB 중 약 1GB)와 비슷
        (8_000_000_000, 3_999_999_999, true),
        (8_000_000_000, 4_000_000_000, false),               // 딱 절반이면 안내하지 않는다
        (8_000_000_000, 7_900_000_000, false),
        (0, 0, false),                                       // 최대치를 모름(지원 끝난 기기만)
    ])
    func freedMuchLessThanReportedIsBelowHalf(_ reported: Int64, _ measured: Int64?, _ expected: Bool) {
        var report = CleanReport()
        report.simulatorCount = 1
        report.simulatorReportedBytes = reported
        report.simulatorMeasuredBytes = measured
        #expect(report.simulatorFreedMuchLessThanReported == expected)
        // 정리 기록 안내(notes)에는 넣지 않는다 — 결과 화면 · MCP 요약이 한 번만 붙인다
        #expect(!Cleaner.simulatorNote(report).contains("AssetsV2"))
    }

    @Test func assetsNoticeDoesNotPromiseAutomaticCleanup() {
        // macOS가 그 파일을 언제 · 정말 지우는지는 확인되지 않았으므로 그렇게 말하지 않는다
        for text in [CleanReport.simulatorAssetsNoticeKO, CleanReport.simulatorAssetsNoticeEN] {
            #expect(text.contains("/System/Library/AssetsV2"))
            for promise in ["필요할 때", "자동으로", "정리해요", "automatically", "will be", "reclaim"] {
                #expect(!text.contains(promise))
            }
        }
    }

    @Test func waitsForXcodeToFinishDeletingBeforeMeasuring() throws {
        let fake = FakeSimctl()
        fake.runtimeVanishesAfterReads = 3 // simctl은 바로 돌아오고 런타임은 잠시 "Deleting"으로 남는다
        let result = try scan(fake)
        let temp = try TempDir()
        var cleaner = Cleaner(locations: UserLocations(home: temp.url), simctl: fake)
        cleaner.runtimeSettlePollInterval = 0.01
        let readings = FreeSpaceReadings([10_000_000_000, 11_040_000_000])
        cleaner.freeSpace = { readings.next() }
        let report = cleaner.clean(itemIDs: ["simulatorRuntimes:\(FakeSimctl.old)"], in: result)
        #expect(fake.runtimeRows[FakeSimctl.old] == nil) // 사라진 뒤에 쟀다
        #expect(!report.simulatorStillDeleting)
        #expect(report.simulatorMeasuredBytes == 1_040_000_000)
        #expect(!report.notes[0].contains("아직 지우는 중"))
    }

    @Test func stillDeletingAfterTimeoutIsSaidHonestly() throws {
        let fake = FakeSimctl() // 지운 런타임이 목록에서 사라지지 않는다
        let result = try scan(fake)
        let temp = try TempDir()
        var cleaner = Cleaner(locations: UserLocations(home: temp.url), simctl: fake)
        cleaner.runtimeSettleTimeout = 0.05
        cleaner.runtimeSettlePollInterval = 0.01
        let readings = FreeSpaceReadings([10_000_000_000, 10_100_000_000])
        cleaner.freeSpace = { readings.next() }
        let report = cleaner.clean(itemIDs: ["simulatorRuntimes:\(FakeSimctl.old)"], in: result)
        #expect(report.simulatorStillDeleting)
        #expect(report.simulatorMeasuredBytes == 100_000_000)
        #expect(report.notes[0].contains("아직 지우는 중"))
    }

    @Test func freeSpaceThatShrinksCountsAsZero() throws {
        let fake = FakeSimctl()
        fake.runtimeVanishesAfterReads = 1
        let result = try scan(fake)
        let temp = try TempDir()
        var cleaner = Cleaner(locations: UserLocations(home: temp.url), simctl: fake)
        let readings = FreeSpaceReadings([5_000_000_000, 4_000_000_000])
        cleaner.freeSpace = { readings.next() }
        let report = cleaner.clean(itemIDs: ["simulatorRuntimes:\(FakeSimctl.old)"], in: result)
        #expect(report.simulatorMeasuredBytes == 0)
        #expect(report.freedBytes == 0)
    }

    @Test func unreadableFreeSpaceAfterwardsIsNotMeasured() throws {
        let fake = FakeSimctl()
        fake.runtimeVanishesAfterReads = 1
        let result = try scan(fake)
        let temp = try TempDir()
        var cleaner = Cleaner(locations: UserLocations(home: temp.url), simctl: fake)
        let readings = FreeSpaceReadings([5_000_000_000, nil])
        cleaner.freeSpace = { readings.next() }
        let report = cleaner.clean(itemIDs: ["simulatorRuntimes:\(FakeSimctl.old)"], in: result)
        #expect(report.simulatorMeasuredBytes == nil)
        #expect(report.freedBytes == 0)
        #expect(report.notes[0].contains("잴 수 없었어요"))
    }

    @Test func failedSimctlDeleteAddsNoSimulatorResult() throws {
        let fake = FakeSimctl()
        let result = try scan(fake)
        fake.failDelete = true
        let temp = try TempDir()
        var cleaner = Cleaner(locations: UserLocations(home: temp.url), simctl: fake)
        let readings = FreeSpaceReadings([1, 9_000_000_000])
        cleaner.freeSpace = { readings.next() }
        let report = cleaner.clean(itemIDs: ["simulatorRuntimes:\(FakeSimctl.old)"], in: result)
        #expect(report.simulatorCount == 0)
        #expect(report.simulatorMeasuredBytes == nil)
        #expect(report.freedBytes == 0)
        #expect(report.notes.isEmpty)
    }

    @Test func runtimeSizesAreMarkedAsUpperBounds() throws {
        let result = try scan(FakeSimctl())
        let old = try #require(result.items.first { $0.simulator?.identifier == FakeSimctl.old })
        #expect(old.sizeIsUpperBound)
        #expect(old.note?.contains("실제로는 덜 비워질 수 있음") == true)
        let watch = try #require(result.items.first { $0.simulator?.identifier == FakeSimctl.watch })
        #expect(!watch.sizeIsUpperBound) // 용량을 모르면 최대치도 아니다
        let devices = try #require(result.item(id: SimulatorInventory.unavailableItemID))
        #expect(!devices.sizeIsUpperBound)
    }

    @Test func reportMergeKeepsSimulatorFields() {
        var a = CleanReport()
        a.simulatorCount = 1
        a.simulatorReportedBytes = 10
        var b = CleanReport()
        b.simulatorCount = 2
        b.simulatorReportedBytes = 5
        b.simulatorMeasuredBytes = 3
        a.merge(b)
        #expect(a.simulatorCount == 3)
        #expect(a.simulatorReportedBytes == 15)
        #expect(a.simulatorMeasuredBytes == 3)
        a.merge(CleanReport())
        #expect(a.simulatorMeasuredBytes == 3)
    }

    @Test func protectedAndMissingDeletabilityNeverRunDelete() throws {
        let fake = FakeSimctl()
        fake.runtimeRows[FakeSimctl.old]?.removeValue(forKey: "deletable")
        let result = try scan(fake)
        let temp = try TempDir()
        let report = Cleaner(locations: UserLocations(home: temp.url), simctl: fake)
            .clean(itemIDs: Set(result.items.filter { $0.simulator?.unavailableDevices == nil }.map(\.id)), in: result)
        #expect(fake.deletes.isEmpty)
        #expect(report.skippedCount == 3)
    }

    @Test func deletionFailureIsSkippedWithReason() throws {
        let fake = FakeSimctl()
        let result = try scan(fake)
        fake.failDelete = true
        let temp = try TempDir()
        let report = Cleaner(locations: UserLocations(home: temp.url), simctl: fake)
            .clean(itemIDs: ["simulatorRuntimes:\(FakeSimctl.old)"], in: result)
        #expect(report.processedCount == 0)
        #expect(report.skipped.first?.reason == "runtime is busy")
    }

    @Test func unavailableGroupIsExplicitAndRevalidated() throws {
        let fake = FakeSimctl()
        let result = try scan(fake)
        let temp = try TempDir()
        let cleaner = Cleaner(locations: UserLocations(home: temp.url), simctl: fake)
        let report = cleaner.clean(itemIDs: ["simulatorRuntimes:unavailable"], in: result)
        #expect(fake.deletes == [.deleteUnavailable])
        #expect(report.processedCount == 1)
        fake.deviceRows.append(["udid": UUID().uuidString, "name": "newly unavailable", "isAvailable": false])
        let changed = cleaner.clean(itemIDs: ["simulatorRuntimes:unavailable"], in: result)
        #expect(changed.skippedCount == 1)
        #expect(fake.deletes.count == 1)
    }

    @Test func changedDefaultAndCancellationPreventDeletion() throws {
        let fake = FakeSimctl()
        let result = try scan(fake)
        let temp = try TempDir()
        let cleaner = Cleaner(locations: UserLocations(home: temp.url), simctl: fake)
        fake.matchRows["iphoneos18.2"]?["chosenRuntimeBuild"] = "21F79"
        #expect(cleaner.clean(itemIDs: ["simulatorRuntimes:\(FakeSimctl.old)"], in: result).skippedCount == 1)
        #expect(cleaner.clean(itemIDs: ["simulatorRuntimes:unavailable"], in: result, isCancelled: { true }).skippedCount == 1)
        #expect(fake.deletes.isEmpty)
    }

    @Test(arguments: [SimctlCommand.runtimes, .matches, .devices, .sdks])
    func missingXcodeOrFailedCommandHidesCategory(_ command: SimctlCommand) throws {
        let fake = FakeSimctl()
        fake.failRead = command
        #expect(try scan(fake).items.isEmpty)
        #expect(fake.deletes.isEmpty)
    }

    @Test func malformedIdentifierCannotBecomeOptionOrPath() throws {
        let fake = FakeSimctl()
        fake.runtimeRows = ["--all": ["identifier": "--all", "deletable": true], "/Library": ["identifier": "/Library", "deletable": true]]
        fake.deviceRows = []
        #expect(try scan(fake).items.isEmpty)
        #expect(SimctlCommand.deleteRuntime(FakeSimctl.old).arguments == ["simctl", "runtime", "delete", FakeSimctl.old])
        #expect(throws: (any Error).self) { try SystemSimctl().run(.deleteRuntime("--all")) }
    }

    @Test func runtimeTargetsNeverGoThroughFilesystemDeletion() throws {
        let fake = FakeSimctl()
        let temp = try TempDir()
        let file = try temp.file("Library/Caches/marker")
        var result = try scan(fake)
        let real = try #require(result.items.first { $0.simulator?.identifier == FakeSimctl.old })
        let forged = JunkItem(id: real.id, category: .simulatorRuntimes, name: real.name, displayPath: file.path,
                              safety: .caution, note: nil, size: 1, fileCount: 1, targets: [file.path], simulator: real.simulator)
        result.items = [forged]
        let report = Cleaner(locations: UserLocations(home: temp.url), simctl: fake).clean(itemIDs: [forged.id], in: result)
        #expect(report.skippedCount == 1)
        #expect(FileManager.default.fileExists(atPath: file.path))
        #expect(fake.deletes.isEmpty)
    }

    @Test func realSchemaWithExtraKeysParses() throws {
        // `xcrun simctl runtime list -j` 실제 모양(경로 · 상태 등 쓰지 않는 키 포함, 소수점 초)
        let fake = FakeSimctl()
        fake.runtimeRows[FakeSimctl.old] = [
            "build": "21F79", "deletable": true, "identifier": FakeSimctl.old, "kind": "Disk Image",
            "lastUsedAt": "2025-03-04T05:06:07.123Z",
            "mountPath": "/Library/Developer/CoreSimulator/Volumes/iOS_21F79",
            "path": "/Library/Developer/CoreSimulator/Images/\(FakeSimctl.old).dmg",
            "platformIdentifier": "com.apple.platform.iphonesimulator",
            "runtimeBundlePath": "/Library/Developer/CoreSimulator/Volumes/iOS_21F79/Library/Developer/CoreSimulator/Profiles/Runtimes/iOS 17.5.simruntime",
            "runtimeIdentifier": "com.apple.CoreSimulator.SimRuntime.iOS-17-5", "signatureState": "Verified",
            "sizeBytes": 7_116_534_202, "state": "Ready", "version": "17.5",
        ]
        let old = try #require(try scan(fake).items.first { $0.simulator?.identifier == FakeSimctl.old })
        #expect(old.name == "iOS 17.5 (21F79)")
        #expect(old.size == 7_116_534_202)
        #expect(old.targets.isEmpty) // 디스크 이미지 경로는 지울 대상이 되지 않는다
        #expect(old.displayPath == FakeSimctl.old)
        #expect(old.note?.contains("마지막 사용: 2025-03-0") == true)
        #expect(old.isRemovable)
    }

    @Test func unavailableDevicesGoFirstSoRuntimeDeletionDoesNotChangeTheConfirmedList() throws {
        let fake = FakeSimctl()
        fake.runtimeDeleteMakesDeviceUnavailable = true
        let result = try scan(fake)
        let temp = try TempDir()
        let report = Cleaner(locations: UserLocations(home: temp.url), simctl: fake)
            .clean(itemIDs: [SimulatorInventory.unavailableItemID, "simulatorRuntimes:\(FakeSimctl.old)"], in: result)
        #expect(fake.deletes == [.deleteUnavailable, .deleteRuntime(FakeSimctl.old)])
        #expect(report.processedCount == 2)
        #expect(report.skippedCount == 0)
    }

    @Test func noSimctlMeansNothingRuns() throws {
        let result = try scan(FakeSimctl())
        let temp = try TempDir()
        // 가짜 홈에는 실제 simctl을 넣지 않는다 → 런타임 항목은 건너뜀
        let report = Cleaner(locations: UserLocations(home: temp.url)).clean(itemIDs: ["simulatorRuntimes:\(FakeSimctl.old)"], in: result)
        #expect(report.processedCount == 0)
        #expect(report.skipped.first?.reason.contains("simctl") == true)
        #expect(JunkScanner(locations: UserLocations(home: temp.url)).simctl == nil)
    }

    @Test func manyUnavailableDevicesAreSummarized() throws {
        let fake = FakeSimctl()
        fake.deviceRows = (0..<8).map { ["udid": UUID().uuidString, "name": "기기 \($0)", "isAvailable": false] }
        let group = try #require(try scan(fake).items.first { $0.id == SimulatorInventory.unavailableItemID })
        #expect(group.fileCount == 8)
        #expect(group.note?.contains("외 3개") == true)
        #expect(group.simulator?.unavailableDevices?.count == 8)
    }
}

/// 디스크 여유 공간을 차례로 돌려준다(시험용)
final class FreeSpaceReadings: @unchecked Sendable {
    private let lock = NSLock()
    private var values: [Int64?]
    private(set) var count = 0
    init(_ values: [Int64?]) { self.values = values }
    func next() -> Int64? {
        lock.lock(); defer { lock.unlock() }
        count += 1
        return values.isEmpty ? nil : values.removeFirst()
    }
}
