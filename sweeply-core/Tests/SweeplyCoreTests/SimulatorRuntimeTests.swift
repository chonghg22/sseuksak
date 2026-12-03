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
    var commands: [SimctlCommand] = []
    func run(_ command: SimctlCommand) throws -> Data {
        commands.append(command)
        if command == failRead { throw SimulatorError("Xcode 없음") }
        let value: Any
        switch command {
        case .runtimes: value = runtimeRows
        case .matches: value = matchRows
        case .sdks: value = [["platform": "iphonesimulator", "sdkVersion": "18.2"], ["platform": "watchsimulator", "productVersion": "11.2"]]
        case .devices: value = ["devices": ["com.apple.CoreSimulator.SimRuntime.iOS-16-0": deviceRows]]
        case .deleteRuntime, .deleteUnavailable:
            if failDelete { throw SimulatorError("runtime is busy") }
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
        #expect(!report.notes.isEmpty)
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
