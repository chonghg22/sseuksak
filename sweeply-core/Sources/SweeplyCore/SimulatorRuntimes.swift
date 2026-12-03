import Foundation

/// 부를 수 있는 명령을 이것으로 닫아 둔다. 셸 · 임의 실행 파일 · 임의 옵션 · 경로는 없다.
public enum SimctlCommand: Equatable, Sendable {
    case runtimes, matches, devices, sdks
    case deleteRuntime(String)
    case deleteUnavailable

    var arguments: [String] {
        switch self {
        case .runtimes: return ["simctl", "runtime", "list", "-j"]
        case .matches: return ["simctl", "runtime", "match", "list", "-j"]
        case .devices: return ["simctl", "list", "devices", "-j"]
        case .sdks: return ["xcodebuild", "-showsdks", "-json"]
        case .deleteRuntime(let id): return ["simctl", "runtime", "delete", id]
        case .deleteUnavailable: return ["simctl", "delete", "unavailable"]
        }
    }
}

public protocol Simctl: Sendable {
    func run(_ command: SimctlCommand) throws -> Data
}

/// 실제 `xcrun simctl`(그리고 SDK 목록용 `xcrun xcodebuild`)을 부른다.
///
/// - 셸을 거치지 않고 `/usr/bin/xcrun`에 정해진 인자만 넘긴다. sudo · 관리자 권한은 쓰지 않는다.
/// - Xcode가 없는 맥에서 `xcrun`을 부르면 macOS가 "명령어 도구 설치" 창을 띄울 수 있다.
///   그래서 먼저 현재 개발자 폴더에 그 도구가 실제로 있는지 보고, 없으면 부르지 않고 실패로 돌린다.
public struct SystemSimctl: Simctl {
    public var timeout: TimeInterval

    public init(timeout: TimeInterval = 120) { self.timeout = timeout }

    public func run(_ command: SimctlCommand) throws -> Data {
        if case .deleteRuntime(let id) = command, UUID(uuidString: id) == nil {
            throw SimulatorError("올바른 런타임 ID가 아님")
        }
        guard let developer = Self.developerDirectory() else { throw SimulatorError("Xcode를 찾을 수 없음") }
        let tool = command.arguments[0]
        guard FileManager.default.isExecutableFile(atPath: developer.appendingPathComponent("usr/bin/\(tool)").path) else {
            throw SimulatorError("Xcode를 찾을 수 없음(\(tool) 없음)")
        }

        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/xcrun")
        process.arguments = command.arguments
        var environment = ProcessInfo.processInfo.environment
        environment["DEVELOPER_DIR"] = developer.path
        process.environment = environment
        process.standardInput = FileHandle.nullDevice
        let out = Pipe(), err = Pipe()
        process.standardOutput = out
        process.standardError = err
        try process.run()

        // 두 파이프를 동시에 비운다(한쪽이 가득 차서 멈추는 일을 막는다).
        let errorBox = DataBox()
        let group = DispatchGroup()
        group.enter()
        DispatchQueue.global().async {
            errorBox.set(err.fileHandleForReading.readDataToEndOfFile())
            group.leave()
        }
        let timer = DispatchWorkItem { if process.isRunning { process.terminate() } }
        DispatchQueue.global().asyncAfter(deadline: .now() + timeout, execute: timer)
        let data = out.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        group.wait()
        timer.cancel()
        guard process.terminationReason == .exit, process.terminationStatus == 0 else {
            let message = String(decoding: errorBox.get().prefix(2000), as: UTF8.self)
                .trimmingCharacters(in: .whitespacesAndNewlines)
            throw SimulatorError(message.isEmpty ? "simctl 실패(코드 \(process.terminationStatus))" : message)
        }
        return data
    }

    /// `xcode-select`가 가리키는 개발자 폴더. `DEVELOPER_DIR`이 있으면 그것을 쓴다.
    static func developerDirectory() -> URL? {
        let fm = FileManager.default
        var candidates: [String] = []
        if let env = ProcessInfo.processInfo.environment["DEVELOPER_DIR"], !env.isEmpty { candidates.append(env) }
        if let link = try? fm.destinationOfSymbolicLink(atPath: "/var/db/xcode_select_link") { candidates.append(link) }
        candidates.append("/Applications/Xcode.app/Contents/Developer")
        for path in candidates {
            var dir = URL(fileURLWithPath: path, isDirectory: true)
            if dir.pathExtension == "app" { dir.appendPathComponent("Contents/Developer", isDirectory: true) }
            if fm.fileExists(atPath: dir.path) { return dir }
        }
        return nil
    }
}

private final class DataBox: @unchecked Sendable {
    private let lock = NSLock()
    private var data = Data()
    func set(_ value: Data) { lock.lock(); data = value; lock.unlock() }
    func get() -> Data { lock.lock(); defer { lock.unlock() }; return data }
}

struct SimulatorError: LocalizedError {
    let message: String
    init(_ message: String) { self.message = message }
    var errorDescription: String? { message }
}

/// simctl이 알려 준 값만 담는다(파일 경로에서 용량 · 날짜를 추측하지 않는다).
public struct SimulatorItem: Codable, Hashable, Sendable {
    public let identifier: String
    public let platform: String?
    public let version: String?
    public let build: String?
    public let sizeBytes: Int64?
    public let lastUsedAt: String?
    public let deletable: Bool?
    public let isInUse: Bool
    public let protectionReason: String?
    /// "지원 끝난 시뮬레이터 기기" 묶음일 때만 값이 있다(그 기기들의 UDID).
    public let unavailableDevices: [String]?

    var canDelete: Bool {
        if let devices = unavailableDevices { return !devices.isEmpty }
        return deletable == true && !isInUse && protectionReason == nil && UUID(uuidString: identifier) != nil
    }
}

struct SimulatorInventory {
    struct Runtime: Decodable {
        let identifier: String?
        let platformIdentifier: String?
        let version: String?
        let build: String?
        let sizeBytes: Int64?
        let lastUsedAt: String?
        let deletable: Bool?
    }
    struct Match: Decodable {
        let platform: String?
        let sdkVersion: String?
        let chosenRuntimeBuild: String?
        let userOverriddenBuild: String?
        let preferredBuild: String?
        let defaultBuild: String?
        var chosen: String? { userOverriddenBuild ?? chosenRuntimeBuild ?? preferredBuild ?? defaultBuild }
    }
    struct Device: Decodable {
        let udid: String
        let name: String
        let isAvailable: Bool?
    }
    struct Devices: Decodable { let devices: [String: [Device]] }
    struct SDK: Decodable {
        let platform: String?
        let sdkVersion: String?
        let productVersion: String?
    }

    static let unavailableItemID = "simulatorRuntimes:unavailable"

    let items: [JunkItem]

    init(simctl: any Simctl) throws {
        let decoder = JSONDecoder()
        let runtimes = try decoder.decode([String: Runtime].self, from: simctl.run(.runtimes))
        let matches = try decoder.decode([String: Match].self, from: simctl.run(.matches))
        let sdks = try decoder.decode([SDK].self, from: simctl.run(.sdks))
        let devices = try decoder.decode(Devices.self, from: simctl.run(.devices)).devices
        var items: [JunkItem] = []
        for (key, runtime) in runtimes.sorted(by: { $0.key < $1.key }) {
            // runtime delete에는 이미지 UUID만 넘긴다(runtimeIdentifier나 디스크 경로가 아니다).
            guard let id = runtime.identifier, UUID(uuidString: id) != nil,
                  key.caseInsensitiveCompare(id) == .orderedSame else { continue }
            let platform = runtime.platformIdentifier
            let platformMatches = matches.values.filter { match in
                Self.platform(match.platform) == Self.platform(platform) && platform != nil && sdks.contains { sdk in
                    Self.platform(sdk.platform) == Self.platform(platform) && match.sdkVersion != nil &&
                        (match.sdkVersion == sdk.productVersion || match.sdkVersion == sdk.sdkVersion)
                }
            }
            let chosen = platformMatches.contains { $0.chosen != nil && $0.chosen == runtime.build }
            // 플랫폼마다 가장 높은 버전(같은 버전의 베타 · 정식 모두)도 "사용 중"으로 지킨다.
            // iOS를 watchOS · tvOS · visionOS와 비교하지 않는다.
            let latest = runtime.version.map { version in
                !runtimes.values.contains { other in
                    other.platformIdentifier == platform && other.version.map {
                        $0.compare(version, options: .numeric) == .orderedDescending
                    } == true
                }
            } ?? false
            let inUse = chosen || (platform != nil && latest)
            let reason: String? = inUse ? (chosen ? "현재 Xcode의 SDK가 선택한 런타임" : "이 플랫폼의 최신 설치 런타임")
                : platformMatches.isEmpty ? "현재 Xcode의 기본 런타임을 확인할 수 없음" : nil
            let info = SimulatorItem(identifier: id, platform: platform, version: runtime.version, build: runtime.build,
                                     sizeBytes: runtime.sizeBytes.flatMap { $0 >= 0 ? $0 : nil },
                                     lastUsedAt: runtime.lastUsedAt, deletable: runtime.deletable,
                                     isInUse: inUse, protectionReason: reason, unavailableDevices: nil)
            let name = "\(Self.platformName(platform)) \(runtime.version ?? "버전 정보 없음") (\(runtime.build ?? "빌드 정보 없음"))"
            let note = [reason,
                        runtime.deletable == true ? "simctl 삭제 가능" : runtime.deletable == false ? "simctl 삭제 불가" : "삭제 가능 여부 정보 없음",
                        "마지막 사용: \(Self.day(runtime.lastUsedAt) ?? "정보 없음")", "지우면 다시 받는 데 오래 걸림",
                        "용량은 최대치 · 실제로는 덜 비워질 수 있음"].compactMap { $0 }.joined(separator: " · ")
            items.append(JunkItem(id: "simulatorRuntimes:\(id)", category: .simulatorRuntimes, name: name,
                                  displayPath: id, safety: .caution, note: note, size: info.sizeBytes ?? 0,
                                  fileCount: 0, targets: [], simulator: info))
        }
        let unavailable = devices.values.flatMap { $0 }.filter { $0.isAvailable == false }.sorted { $0.udid < $1.udid }
        if !unavailable.isEmpty {
            let info = SimulatorItem(identifier: "unavailable", platform: nil, version: nil, build: nil,
                                     sizeBytes: nil, lastUsedAt: nil, deletable: true, isInUse: false,
                                     protectionReason: nil, unavailableDevices: unavailable.map(\.udid))
            items.append(JunkItem(id: Self.unavailableItemID, category: .simulatorRuntimes,
                                  name: "지원 끝난 시뮬레이터 기기", displayPath: "simctl delete unavailable",
                                  safety: .caution,
                                  note: "\(unavailable.count)개 · 기기와 그 안의 앱 데이터를 지웁니다 · 용량 정보 없음 · "
                                      + Self.deviceList(unavailable.map(\.name)),
                                  size: 0, fileCount: unavailable.count, targets: [], simulator: info))
        }
        self.items = items
    }

    /// simctl의 ISO 8601 시각을 "2025-01-01"(이 맥의 시간대)로. 읽지 못하면 nil.
    static func day(_ value: String?) -> String? {
        guard let value else { return nil }
        let parser = ISO8601DateFormatter()
        parser.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        var date = parser.date(from: value)
        if date == nil {
            parser.formatOptions = [.withInternetDateTime]
            date = parser.date(from: value)
        }
        guard let date else { return value }
        let out = DateFormatter()
        out.locale = Locale(identifier: "en_US_POSIX")
        out.dateFormat = "yyyy-MM-dd"
        return out.string(from: date)
    }

    static func deviceList(_ names: [String]) -> String {
        let shown = names.prefix(5).joined(separator: ", ")
        return names.count > 5 ? "\(shown) 외 \(names.count - 5)개" : shown
    }

    static func platform(_ value: String?) -> String? {
        switch value {
        case "iphoneos", "iphonesimulator", "com.apple.platform.iphoneos", "com.apple.platform.iphonesimulator": return "iOS"
        case "appletvos", "appletvsimulator", "com.apple.platform.appletvos", "com.apple.platform.appletvsimulator": return "tvOS"
        case "watchos", "watchsimulator", "com.apple.platform.watchos", "com.apple.platform.watchsimulator": return "watchOS"
        case "xros", "xrsimulator", "com.apple.platform.xros", "com.apple.platform.xrsimulator": return "visionOS"
        default: return value
        }
    }
    static func platformName(_ value: String?) -> String { platform(value) ?? "플랫폼 정보 없음" }
}
