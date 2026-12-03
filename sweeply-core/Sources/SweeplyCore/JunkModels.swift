import Foundation

/// 정크 분류. 화면에 보이는 순서대로 둔다.
public enum JunkCategory: String, Codable, CaseIterable, Sendable, Identifiable {
    case userCaches
    case browserCaches
    case developerCaches
    case simulatorRuntimes
    case appUpdates
    case logs
    case trash
    case docker

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .userCaches: return "사용자 캐시"
        case .browserCaches: return "브라우저 캐시"
        case .developerCaches: return "개발 도구 캐시"
        case .simulatorRuntimes: return "시뮬레이터 런타임"
        case .appUpdates: return "앱 업데이트 잔여물"
        case .logs: return "로그"
        case .trash: return "휴지통"
        case .docker: return "Docker 데이터"
        }
    }

    public var summary: String {
        switch self {
        case .userCaches: return "앱이 쓰다 남긴 임시 데이터입니다. 앱이 필요할 때 다시 만듭니다. 실행 중인 앱은 끈 뒤 정리하면 좋습니다."
        case .browserCaches: return "웹 페이지 캐시만 지웁니다. 방문 기록 · 쿠키 · 로그인 정보는 그대로입니다."
        case .developerCaches: return "패키지 관리자와 빌드 도구의 캐시입니다. 일부는 다시 내려받아야 합니다."
        case .simulatorRuntimes: return "지우면 다시 받는 데 오래 걸림. 용량은 simctl이 알려 준 최대치라 실제로는 덜 비워질 수 있음. 버전별로 직접 고르세요."
        case .appUpdates: return "설치가 끝난 업데이트 내려받기 파일입니다. 진행 중인 업데이트가 있으면 다시 내려받습니다."
        case .logs: return "앱과 시스템 도구가 남긴 기록 파일입니다."
        case .trash: return "휴지통에 버린 파일입니다. 비우면 되돌릴 수 없습니다."
        case .docker: return "용량만 보여 줍니다. 정리는 Docker에서 하세요."
        }
    }

    /// SF Symbols 이름(화면용)
    public var symbolName: String {
        switch self {
        case .userCaches: return "shippingbox"
        case .browserCaches: return "globe"
        case .developerCaches: return "hammer"
        case .simulatorRuntimes: return "iphone"
        case .appUpdates: return "arrow.down.circle"
        case .logs: return "doc.text"
        case .trash: return "trash"
        case .docker: return "cube.transparent"
        }
    }
}

/// 안전 등급
public enum Safety: String, Codable, Sendable {
    /// 저절로 다시 만들어진다. 기본 선택.
    case safe
    /// 지우면 다시 내려받거나 되돌릴 수 없다. 기본 해제.
    case caution
    /// 보여 주기만 하고 지우지 않는다.
    case infoOnly

    public var title: String {
        switch self {
        case .safe: return "안전"
        case .caution: return "주의"
        case .infoOnly: return "안내"
        }
    }
}

/// 정크 항목 하나. `id`는 스캔 결과 안에서 유일하고, 같은 경로면 다음 스캔에서도 같다.
public struct JunkItem: Codable, Identifiable, Sendable, Hashable {
    /// 예: `userCaches:~/Library/Caches/com.example.app`
    public let id: String
    public let category: JunkCategory
    public let name: String
    /// 홈 기준 표시 경로(`~/…`)
    public let displayPath: String
    public let safety: Safety
    /// 지우면 무엇을 잃는지 한 줄 설명
    public let note: String?
    public var size: Int64
    public var fileCount: Int
    /// 실제로 지울 경로(폴더 자체가 아니라 그 안의 항목). 정리 때 하나하나 다시 검사한다.
    public let targets: [String]
    public var simulator: SimulatorItem? = nil

    public var isSelectedByDefault: Bool { safety == .safe && category != .simulatorRuntimes }
    /// 크기가 simctl이 알려 준 런타임 크기라 최대치일 뿐이다(실제로는 덜 비워질 수 있다).
    public var sizeIsUpperBound: Bool { category == .simulatorRuntimes && simulator?.sizeBytes != nil }
    public var isRemovable: Bool {
        if category == .simulatorRuntimes { return targets.isEmpty && simulator?.canDelete == true }
        return simulator == nil && safety != .infoOnly && !targets.isEmpty
    }
}

public struct ScanProgress: Sendable, Equatable {
    /// 0...1
    public var fraction: Double
    public var message: String
    public init(fraction: Double, message: String) {
        self.fraction = fraction
        self.message = message
    }
}

public struct JunkScanResult: Codable, Sendable {
    public var scannedAt: Date
    public var items: [JunkItem]
    /// 권한이 없어 읽지 못한 폴더(`~/…`)
    public var unreadable: [String]

    public init(scannedAt: Date, items: [JunkItem], unreadable: [String]) {
        self.scannedAt = scannedAt
        self.items = items
        self.unreadable = unreadable
    }

    public func items(in category: JunkCategory) -> [JunkItem] { items.filter { $0.category == category } }
    public func totalSize(of category: JunkCategory) -> Int64 { items(in: category).reduce(0) { $0 + $1.size } }
    public func item(id: String) -> JunkItem? { items.first { $0.id == id } }
    public var defaultSelection: Set<String> { Set(items.filter { $0.isRemovable && $0.isSelectedByDefault }.map(\.id)) }
    public var removableSize: Int64 { items.filter(\.isRemovable).reduce(0) { $0 + $1.size } }
    public func removableSize(of category: JunkCategory) -> Int64 {
        items(in: category).filter(\.isRemovable).reduce(0) { $0 + $1.size }
    }
}

/// 정리 · 휴지통 이동 결과
public struct CleanReport: Codable, Sendable, Equatable {
    public struct Skipped: Codable, Sendable, Equatable, Hashable {
        public var path: String
        public var reason: String
    }

    /// 지우거나 옮긴 경로 수
    public var processedCount: Int = 0
    /// 지워서 확보한 바이트(휴지통 이동은 0 — 휴지통을 비워야 확보된다)
    public var freedBytes: Int64 = 0
    /// 휴지통으로 옮긴 바이트
    public var trashedBytes: Int64 = 0
    public var skipped: [Skipped] = []
    /// 덧붙여 한 일(예: Launchpad 아이콘도 지움)
    public var notes: [String] = []
    /// `xcrun simctl`로 정리한 항목 수(런타임 · 지원 끝난 기기 묶음)
    public var simulatorCount: Int = 0
    /// simctl이 알려 준 런타임 크기의 합. 최대치일 뿐 실제 확보량이 아니다
    /// (Apple 원본 자산이 /System/Library/AssetsV2에 남으면 덜 비워진다).
    public var simulatorReportedBytes: Int64 = 0
    /// simctl 정리 전후에 잰 디스크 여유 공간 증가량(0 이상). 잴 수 없었으면 nil.
    /// 이 값은 `freedBytes`에도 들어 있다(결과 화면의 합계와 분류 목록이 맞게).
    public var simulatorMeasuredBytes: Int64?
    /// 잴 때 지운 런타임이 아직 simctl 목록에 남아 있었다(Xcode가 뒤에서 지우는 중 → 덜 잰 값)
    public var simulatorStillDeleting = false

    public var skippedCount: Int { skipped.count }

    /// 잰 확보량이 simctl이 알려 준 최대치의 절반에 못 미친다(0 포함). 이때 결과에 Apple 원본 파일 안내를 붙인다.
    /// 잴 수 없었거나 최대치를 모르면 false.
    public var simulatorFreedMuchLessThanReported: Bool {
        guard let measured = simulatorMeasuredBytes, simulatorReportedBytes > 0 else { return false }
        return measured < simulatorReportedBytes / 2
    }

    /// `simulatorFreedMuchLessThanReported`일 때 보여 주는 안내. macOS가 언제 정리하는지는 확인되지 않아 말하지 않는다
    /// (런타임 자산은 MobileAsset 속성이 `NeverCollected`이고, simctl로 지운 뒤에도 남은 사례가 있다).
    public static let simulatorAssetsNoticeKO = "나머지는 대부분 Apple 원본 파일(/System/Library/AssetsV2)에 남아 있을 수 있어요. macOS가 관리하는 시스템 폴더라 Sweeply는 손대지 않아요."
    public static let simulatorAssetsNoticeEN = "Most of the rest likely remains in Apple's source files under /System/Library/AssetsV2. That system folder is managed by macOS, and Sweeply does not touch it."

    public init() {}

    mutating func merge(_ other: CleanReport) {
        processedCount += other.processedCount
        freedBytes += other.freedBytes
        trashedBytes += other.trashedBytes
        skipped += other.skipped
        notes += other.notes
        simulatorCount += other.simulatorCount
        simulatorReportedBytes += other.simulatorReportedBytes
        simulatorStillDeleting = simulatorStillDeleting || other.simulatorStillDeleting
        if let measured = other.simulatorMeasuredBytes {
            simulatorMeasuredBytes = (simulatorMeasuredBytes ?? 0) + measured
        }
    }
}
