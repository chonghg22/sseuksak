import Foundation
import Testing
@testable import SweeplyCore
@testable import SweeplyMCP

private final class SimulatorMCPFake: Simctl, @unchecked Sendable {
    let old = "11111111-1111-1111-1111-111111111111"
    let current = "22222222-2222-2222-2222-222222222222"
    var deletes: [SimctlCommand] = []
    func run(_ command: SimctlCommand) throws -> Data {
        let value: Any
        switch command {
        case .runtimes:
            value = [old: ["identifier": old, "platformIdentifier": "com.apple.platform.iphonesimulator", "version": "17.5", "build": "21F79", "sizeBytes": 8_000_000_000, "deletable": true],
                     current: ["identifier": current, "platformIdentifier": "com.apple.platform.iphonesimulator", "version": "18.2", "build": "22C150", "sizeBytes": 9_000_000_000, "deletable": true]]
                .filter { id, _ in !deletes.contains(.deleteRuntime(id)) } // 지운 런타임은 목록에서 사라진다
        case .matches: value = ["iphoneos18.2": ["platform": "com.apple.platform.iphoneos", "sdkVersion": "18.2", "chosenRuntimeBuild": "22C150"]]
        case .sdks: value = [["platform": "iphonesimulator", "sdkVersion": "18.2"]]
        case .devices: value = ["devices": [String: [[String: Any]]]()] as [String: Any]
        case .deleteRuntime, .deleteUnavailable: deletes.append(command); return Data()
        }
        return try JSONSerialization.data(withJSONObject: value)
    }
}

@Suite("MCP 시뮬레이터도 화면 확인 필수")
struct SimulatorMCPTests {
    @Test func exposesFactsAndRequiresCautionAndScannedIDs() throws {
        let fake = SimulatorMCPFake()
        let home = try FakeHome(simctl: fake)
        _ = try home.initialize()
        let scan = try home.structured("scan_junk", ["category": "simulatorRuntimes"])
        let items = try #require(scan["items"]?.arrayValue)
        #expect(items.count == 2)
        #expect(items.allSatisfy { $0["selected_by_default"] == false && $0["grade"] == "caution" })
        let old = try #require(items.first { $0["version"] == "17.5" })
        #expect(old["size_bytes"] == .int(8_000_000_000))
        #expect(old["last_used_at"] == .null)
        let current = try #require(items.first { $0["version"] == "18.2" })
        #expect(current["in_use"] == true)
        #expect(current["removable"] == false)
        let args: JSONValue = ["scan_id": try #require(scan["scan_id"]), "item_ids": .array([try #require(old["id"])])]
        #expect(try home.errorText("clean_junk", args).contains("allow_caution"))
        #expect(try home.errorText("clean_junk", args.setting("item_ids", .array([.string(fake.old)]))).contains("not in this result"))
        #expect(try home.errorText("clean_junk", args.setting("identifier", .string(fake.old))).contains("identifier"))
        #expect(fake.deletes.isEmpty)
        #expect(home.confirmer.requests.isEmpty)
    }

    @Test(arguments: ["approved", "cancelled", "timedOut", "unavailable"])
    func requiresNativeConfirmationAfterPreview(_ decision: String) throws {
        let fake = SimulatorMCPFake()
        let outcome: ConfirmationOutcome
        switch decision {
        case "approved": outcome = .approved
        case "cancelled": outcome = .cancelled
        case "timedOut": outcome = .timedOut
        default: outcome = .unavailable("no GUI session")
        }
        let home = try FakeHome(confirm: outcome, simctl: fake)
        _ = try home.initialize()
        let scan = try home.structured("scan_junk", ["category": "simulatorRuntimes"])
        let old = try #require(scan["items"]?.arrayValue?.first { $0["version"] == "17.5" })
        let args: JSONValue = ["scan_id": try #require(scan["scan_id"]), "item_ids": .array([try #require(old["id"])]), "allow_caution": true]
        let preview = try home.structured("clean_junk", args)
        #expect(preview["status"] == "preview")
        #expect(fake.deletes.isEmpty)
        #expect(home.confirmer.requests.isEmpty)
        let confirmed = args.setting("confirm_token", try #require(preview["confirm_token"]))
        let response = try home.call("clean_junk", confirmed)
        #expect(home.confirmer.requests.count == 1)
        #expect(home.confirmer.requests.first?.lines.contains { $0.contains("17.5") && $0.contains("8 GB") } == true)
        if decision == "approved" {
            #expect(response["isError"] != true)
            #expect(fake.deletes == [.deleteRuntime(fake.old)])
        } else { #expect(fake.deletes.isEmpty) }
        home.expectOutsideUntouched()
    }

    @Test func runtimeSizesAreUpperBoundsAndResultReportsMeasuredSpace() throws {
        let fake = SimulatorMCPFake()
        let box = FreeSpaceBox([50_000_000_000, 53_500_000_000])
        let home = try FakeHome(simctl: fake, freeSpace: { box.next() })
        _ = try home.initialize()
        let scan = try home.structured("scan_junk", ["category": "simulatorRuntimes"])
        let old = try #require(scan["items"]?.arrayValue?.first { $0["version"] == "17.5" })
        #expect(old["size"] == "최대 8 GB")
        #expect(old["size_is_upper_bound"] == true)
        let args: JSONValue = ["scan_id": try #require(scan["scan_id"]), "item_ids": .array([try #require(old["id"])]), "allow_caution": true]
        let preview = try home.structured("clean_junk", args)
        #expect(preview["total_is_upper_bound"] == true)
        #expect(preview["summary"]?.stringValue?.contains("up to 8 GB") == true)
        #expect(preview["warnings"]?.arrayValue?.contains { $0.stringValue?.contains("upper bounds") == true } == true)
        let done = try home.structured("clean_junk", args.setting("confirm_token", try #require(preview["confirm_token"])))
        let request = try #require(home.confirmer.requests.first)
        #expect(request.totalIsUpperBound)
        #expect(request.message.contains("최대 8 GB"))
        #expect(request.message.contains("덜 비워질 수 있어요"))
        #expect(done["status"] == "done")
        #expect(done["simulator_count"] == .int(1))
        #expect(done["simulator_measured_freed_bytes"] == .int(3_500_000_000))
        #expect(done["simulator_reported_bytes"] == .int(8_000_000_000))
        #expect(done["freed_bytes"] == .int(3_500_000_000))
        #expect(done["summary"]?.stringValue?.contains("freed 3.5 GB, measured") == true)
        // 3.5GB < 8GB의 절반 → Apple 원본 파일 안내
        #expect(done["simulator_freed_much_less_than_reported"] == true)
        #expect(done["summary"]?.stringValue?.contains(CleanReport.simulatorAssetsNoticeEN) == true)
    }

    @Test(arguments: [(Int64(0), true), (Int64(4_000_000_000), false), (Int64(7_000_000_000), false)])
    func assetsNoticeOnlyWhenFreedIsUnderHalf(_ freed: Int64, _ expected: Bool) throws {
        let fake = SimulatorMCPFake()
        let box = FreeSpaceBox([50_000_000_000, 50_000_000_000 + freed])
        let home = try FakeHome(simctl: fake, freeSpace: { box.next() })
        _ = try home.initialize()
        let scan = try home.structured("scan_junk", ["category": "simulatorRuntimes"])
        let old = try #require(scan["items"]?.arrayValue?.first { $0["version"] == "17.5" })
        let args: JSONValue = ["scan_id": try #require(scan["scan_id"]), "item_ids": .array([try #require(old["id"])]), "allow_caution": true]
        let preview = try home.structured("clean_junk", args)
        let done = try home.structured("clean_junk", args.setting("confirm_token", try #require(preview["confirm_token"])))
        #expect(done["simulator_measured_freed_bytes"] == .int(freed))
        #expect(done["simulator_freed_much_less_than_reported"] == .bool(expected))
        #expect((done["summary"]?.stringValue?.contains("AssetsV2") == true) == expected)
    }

    @Test func unmeasuredSimulatorSpaceIsNullNotTheReportedSize() throws {
        let fake = SimulatorMCPFake()
        let home = try FakeHome(simctl: fake)
        _ = try home.initialize()
        let scan = try home.structured("scan_junk", ["category": "simulatorRuntimes"])
        let old = try #require(scan["items"]?.arrayValue?.first { $0["version"] == "17.5" })
        let args: JSONValue = ["scan_id": try #require(scan["scan_id"]), "item_ids": .array([try #require(old["id"])]), "allow_caution": true]
        let preview = try home.structured("clean_junk", args)
        let done = try home.structured("clean_junk", args.setting("confirm_token", try #require(preview["confirm_token"])))
        #expect(done["simulator_measured_freed_bytes"] == .null)
        #expect(done["freed_bytes"] == .int(0))
        #expect(done["summary"]?.stringValue?.contains("could not be measured") == true)
        #expect(done["simulator_freed_much_less_than_reported"] == false) // 잴 수 없으면 안내하지 않는다
    }
}

private final class FreeSpaceBox: @unchecked Sendable {
    private let lock = NSLock()
    private var values: [Int64]
    init(_ values: [Int64]) { self.values = values }
    func next() -> Int64? { lock.lock(); defer { lock.unlock() }; return values.isEmpty ? nil : values.removeFirst() }
}
