import SweeplyCore
import SwiftUI

/// 화면의 색 · 글자 · 모서리 · 간격 · 움직임을 한곳에 모은다("딥 글로우").
/// 다른 테마로 바꿀 때는 이 파일만 고친다. 화면 코드는 여기 값을 이름으로만 쓴다.
enum Theme {
    // MARK: 색

    enum Palette {
        /// 바탕(짙은 남색)
        static let base = Color(hex: 0x080D1C)
        /// 바탕 왼쪽 위 파랑 빛 번짐
        static let glowBlue = Color(red: 40 / 255, green: 92 / 255, blue: 220 / 255)
        /// 바탕 오른쪽 아래 청록 빛 번짐
        static let glowTeal = Color(red: 20 / 255, green: 150 / 255, blue: 140 / 255)

        static let teal = Color(hex: 0x2BE4C3)
        /// 스위치가 켜졌을 때(청록보다 약간 짙다)
        static let tealStrong = Color(hex: 0x22CFB1)
        static let blue = Color(hex: 0x3D86FF)
        static let blueSoft = Color(hex: 0x4D8DFF)
        static let blueText = Color(hex: 0x6FA5FF)
        static let link = Color(hex: 0x7FB2FF)
        static let amber = Color(hex: 0xFFB547)
        static let amberText = Color(hex: 0xFFC061)
        static let coral = Color(hex: 0xFF7A66)
        static let coralText = Color(hex: 0xFF8A78)
        static let violet = Color(hex: 0xA58BFF)
        static let rose = Color(hex: 0xFF8FB1)
        static let slate = Color(hex: 0xAEB9DA)

        /// 글자
        static let text = Color(hex: 0xE9EDFA)
        static let textSecondary = text.opacity(0.55)
        static let textTertiary = text.opacity(0.38)
        /// 버튼 위 글자(밝은 그라데이션 위)
        static let onAccent = Color(hex: 0x051226)

        /// 카드 면 · 테두리
        static let cardFill = Color.white.opacity(0.055)
        static let cardFillDim = Color.white.opacity(0.03)
        static let cardFillHover = Color.white.opacity(0.08)
        static let cardStroke = Color.white.opacity(0.07)
        static let cardStrokeHover = Color.white.opacity(0.13)
        static let divider = Color.white.opacity(0.06)
        /// 고른 줄 · 고른 이동 항목
        static let selectedFill = Color.white.opacity(0.09)
        /// 꺼진 스위치 · 빈 링
        static let track = Color.white.opacity(0.14)
        static let ringTrack = Color.white.opacity(0.05)
        /// 고르지 않은 용량(링의 회색 조각)
        static let unselected = slate.opacity(0.20)

        /// 주 버튼 그라데이션(청록 → 파랑)
        static let accentGradient = LinearGradient(colors: [teal, blue], startPoint: .leading, endPoint: .trailing)
        static let accentGradientDiagonal = LinearGradient(colors: [teal, blue], startPoint: .topLeading, endPoint: .bottomTrailing)
        /// 휴지통 이동 · 정리 확인 같은 지우는 버튼(산호 → 호박)
        static let dangerGradient = LinearGradient(colors: [Color(hex: 0xFF6B6B), Color(hex: 0xFF9A5C)], startPoint: .leading, endPoint: .trailing)
    }

    // MARK: 글자

    enum Font {
        static let title = SwiftUI.Font.system(size: 23, weight: .heavy)
        static let subtitle = SwiftUI.Font.system(size: 12.5)
        static let hero = SwiftUI.Font.system(size: 62, weight: .heavy).monospacedDigit()
        static let heroUnit = SwiftUI.Font.system(size: 22, weight: .bold)
        static let heroCaption = SwiftUI.Font.system(size: 13, weight: .medium)
        static let heroNote = SwiftUI.Font.system(size: 12, weight: .semibold)
        static let rowTitle = SwiftUI.Font.system(size: 14.5, weight: .semibold)
        static let rowSubtitle = SwiftUI.Font.system(size: 12)
        static let rowSize = SwiftUI.Font.system(size: 16.5, weight: .bold).monospacedDigit()
        static let rowUnit = SwiftUI.Font.system(size: 11.5, weight: .semibold)
        static let itemTitle = SwiftUI.Font.system(size: 13, weight: .medium)
        static let itemDetail = SwiftUI.Font.system(size: 11)
        static let itemSize = SwiftUI.Font.system(size: 13, weight: .semibold).monospacedDigit()
        static let button = SwiftUI.Font.system(size: 16.5, weight: .heavy)
        static let buttonSmall = SwiftUI.Font.system(size: 12.5, weight: .semibold)
        static let badge = SwiftUI.Font.system(size: 10.5, weight: .bold)
        static let nav = SwiftUI.Font.system(size: 13.5, weight: .medium)
        static let navSelected = SwiftUI.Font.system(size: 13.5, weight: .semibold)
        static let sectionLabel = SwiftUI.Font.system(size: 11, weight: .semibold)
        static let brand = SwiftUI.Font.system(size: 18, weight: .heavy)
        static let caption = SwiftUI.Font.system(size: 11.5)
        static let body = SwiftUI.Font.system(size: 13)
        static let bodyStrong = SwiftUI.Font.system(size: 13, weight: .semibold)
        static let headline = SwiftUI.Font.system(size: 15, weight: .bold)
        static let statValue = SwiftUI.Font.system(size: 19, weight: .bold).monospacedDigit()
        static let sheetTitle = SwiftUI.Font.system(size: 20, weight: .heavy)
        static let sheetHero = SwiftUI.Font.system(size: 34, weight: .heavy).monospacedDigit()
    }

    // MARK: 모서리 · 간격 · 크기

    enum Radius {
        static let window: CGFloat = 14
        static let card: CGFloat = 15
        static let panel: CGFloat = 18
        static let chip: CGFloat = 12
        static let nav: CGFloat = 10
        static let cta: CGFloat = 17
        static let badge: CGFloat = 7
        static let small: CGFloat = 9
    }

    enum Space {
        static let xs: CGFloat = 4
        static let s: CGFloat = 8
        static let m: CGFloat = 12
        static let l: CGFloat = 16
        static let xl: CGFloat = 24
        static let xxl: CGFloat = 30
        /// 본문 바깥 여백(위 · 오른쪽 · 아래 · 왼쪽)
        static let mainInsets = EdgeInsets(top: 26, leading: 34, bottom: 26, trailing: 30)
        /// 줄 사이
        static let rowGap: CGFloat = 9
    }

    enum Size {
        static let sidebarWidth: CGFloat = 212
        static let rowHeight: CGFloat = 64
        static let chip: CGFloat = 38
        static let cta: CGFloat = 54
        static let ringStroke: CGFloat = 22
        static let ringMax: CGFloat = 320
        static let ringMin: CGFloat = 200
        static let toggle = CGSize(width: 40, height: 24)
        static let windowMin = CGSize(width: 1000, height: 660)
        static let windowDefault = CGSize(width: 1120, height: 720)
        /// 큰 창에서 본문이 너무 넓게 퍼지지 않게 하는 폭
        static let contentMaxWidth: CGFloat = 1180
    }

    // MARK: 움직임

    enum Motion {
        /// 기본 스프링(짧고 부드럽게)
        static let spring = Animation.spring(response: 0.38, dampingFraction: 0.86)
        static let snappy = Animation.spring(response: 0.26, dampingFraction: 0.9)
        /// 링이 그려지는 움직임
        static let reveal = Animation.spring(response: 1.1, dampingFraction: 0.92)
        static let hover = Animation.easeOut(duration: 0.14)
    }
}

extension Color {
    init(hex: UInt32, alpha: Double = 1) {
        self.init(.sRGB,
                  red: Double((hex >> 16) & 0xFF) / 255,
                  green: Double((hex >> 8) & 0xFF) / 255,
                  blue: Double(hex & 0xFF) / 255,
                  opacity: alpha)
    }
}

// MARK: - 분류 순서

extension JunkCategory {
    /// 스캔이 실제로 훑는 순서(스캔 전 · 스캔 중 목록이 이 순서로 차오른다)
    static let scanOrder: [JunkCategory] = [.browserCaches, .developerCaches, .appUpdates, .userCaches, .logs, .trash, .docker]
}

// MARK: - 분류별 모양

/// 정크 분류의 색 · 아이콘 · 한 줄 설명(화면용)
struct CategoryStyle {
    let tint: Color
    let iconColor: Color
    let symbol: String

    static func of(_ category: JunkCategory) -> CategoryStyle {
        let p = Theme.Palette.self
        switch category {
        case .browserCaches: return CategoryStyle(tint: p.blueSoft, iconColor: p.blueText, symbol: "globe")
        case .appUpdates: return CategoryStyle(tint: p.teal, iconColor: p.teal, symbol: "arrow.down.to.line")
        case .userCaches: return CategoryStyle(tint: p.amber, iconColor: p.amber, symbol: "shippingbox")
        case .logs: return CategoryStyle(tint: p.coral, iconColor: p.coralText, symbol: "doc.text")
        case .developerCaches: return CategoryStyle(tint: p.violet, iconColor: p.violet, symbol: "chevron.left.forwardslash.chevron.right")
        case .simulatorRuntimes: return CategoryStyle(tint: p.violet, iconColor: p.violet, symbol: "iphone")
        case .trash: return CategoryStyle(tint: p.rose, iconColor: p.rose, symbol: "trash")
        case .docker: return CategoryStyle(tint: p.slate, iconColor: p.slate, symbol: "square.3.layers.3d")
        }
    }

    /// 줄 아래 한 줄 설명(스캔 전 · 결과 공통). 결과가 있으면 개수를 넣는다.
    static func subtitle(_ category: JunkCategory, items: [JunkItem]? = nil) -> String {
        switch category {
        case .browserCaches: return "방문 기록 · 쿠키 · 로그인은 그대로"
        case .appUpdates: return "이미 설치가 끝난 업데이트 파일"
        case .userCaches:
            if let n = items?.count, n > 0 { return "앱 \(n)개가 남긴 임시 데이터" }
            return "앱이 쓰다 남긴 임시 데이터"
        case .logs: return "앱과 시스템 도구의 기록 파일"
        case .developerCaches:
            if let items, items.allSatisfy({ $0.safety == .safe }) { return "다음 빌드 때 다시 만들어져요" }
            return "지우면 다시 내려받아야 해요"
        case .trash: return "비우면 되돌릴 수 없어요"
        case .simulatorRuntimes: return "용량은 최대치 · 다시 받는 데 오래 걸림 · 직접 골라요"
        case .docker: return "Docker에서 직접 정리하세요"
        }
    }
}

// MARK: - 용량 표시

/// 용량을 숫자와 단위로 나눈다("9.09" + "GB"). 10진 단위(Finder와 같다).
struct ByteParts: Equatable {
    var number: String
    var unit: String

    init(_ bytes: Double) {
        let units = ["B", "KB", "MB", "GB", "TB"]
        var value = max(0, bytes)
        var index = 0
        while value >= 1000, index < units.count - 1 {
            value /= 1000
            index += 1
        }
        unit = units[index]
        if index == 0 {
            number = String(Int(value.rounded()))
        } else if value >= 100 {
            number = String(format: "%.1f", value)
        } else {
            number = String(format: "%.2f", value)
        }
        // 끝의 0을 뺀다(6.60 → 6.6, 12.00 → 12)
        if number.contains(".") {
            while number.hasSuffix("0") { number.removeLast() }
            if number.hasSuffix(".") { number.removeLast() }
        }
    }

    init(_ bytes: Int64) { self.init(Double(bytes)) }

    var text: String { "\(number)\(unit)" }
}

/// 짧은 용량 글(예: "9.09GB")
func shortBytes(_ bytes: Int64) -> String { ByteParts(bytes).text }
