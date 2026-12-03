import AppKit
import SweeplyCore
import SwiftUI

// 딥 글로우 화면 조각: 바탕, 유리 카드, 스위치, 배지, 버튼, 링, 올라가는 숫자, 체크, 칩, 안내 카드.
// 색 · 크기는 모두 Theme에서 가져온다.

private typealias P = Theme.Palette
private typealias F = Theme.Font

// MARK: - 움직임

extension View {
    /// "동작 줄이기"를 켜면 움직이지 않는 animation(_:value:)
    func motion<V: Equatable>(_ animation: Animation = Theme.Motion.spring, value: V) -> some View {
        modifier(MotionModifier(animation: animation, value: value))
    }
}

private struct MotionModifier<V: Equatable>: ViewModifier {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    let animation: Animation
    let value: V
    func body(content: Content) -> some View {
        content.animation(reduceMotion ? nil : animation, value: value)
    }
}

/// "동작 줄이기"를 따르는 withAnimation
@MainActor
func withMotion(_ animation: Animation = Theme.Motion.spring, _ body: () -> Void) {
    if NSWorkspace.shared.accessibilityDisplayShouldReduceMotion {
        body()
    } else {
        withAnimation(animation, body)
    }
}

// MARK: - 바탕

/// 짙은 남색 위에 파랑 · 청록 빛 번짐 두 개
struct DeepGlowBackground: View {
    var body: some View {
        ZStack {
            P.base
            EllipticalGradient(colors: [P.glowBlue.opacity(0.42), P.glowBlue.opacity(0)],
                               center: UnitPoint(x: 0.34, y: 0.34), startRadiusFraction: 0, endRadiusFraction: 0.44)
            EllipticalGradient(colors: [P.glowTeal.opacity(0.30), P.glowTeal.opacity(0)],
                               center: UnitPoint(x: 0.92, y: 0.96), startRadiusFraction: 0, endRadiusFraction: 0.38)
        }
        .ignoresSafeArea()
    }
}

// MARK: - 유리 카드

struct GlassCardModifier: ViewModifier {
    var radius: CGFloat = Theme.Radius.card
    var dim = false
    var highlighted = false
    var hoverable = false
    @State private var hovering = false

    func body(content: Content) -> some View {
        content
            .background(fill, in: RoundedRectangle(cornerRadius: radius, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: radius, style: .continuous)
                    .strokeBorder(stroke, lineWidth: 1)
            )
            .onHover { inside in
                guard hoverable else { return }
                withAnimation(Theme.Motion.hover) { hovering = inside }
            }
    }

    private var fill: Color {
        if hovering && hoverable { return P.cardFillHover }
        return dim ? P.cardFillDim : P.cardFill
    }

    private var stroke: Color {
        if highlighted { return P.teal.opacity(0.45) }
        return hovering && hoverable ? P.cardStrokeHover : P.cardStroke
    }
}

extension View {
    func glassCard(radius: CGFloat = Theme.Radius.card, dim: Bool = false, highlighted: Bool = false, hoverable: Bool = false) -> some View {
        modifier(GlassCardModifier(radius: radius, dim: dim, highlighted: highlighted, hoverable: hoverable))
    }
}

// MARK: - 스위치

/// 켜고 끄는 스위치(40×24). VoiceOver에는 기본 스위치로 읽힌다.
struct GlowToggleStyle: ToggleStyle {
    /// 일부만 고른 상태(켜진 색을 흐리게)
    var mixed = false

    func makeBody(configuration: Configuration) -> some View {
        GlowSwitchBody(configuration: configuration, mixed: mixed)
    }
}

private struct GlowSwitchBody: View {
    let configuration: ToggleStyleConfiguration
    let mixed: Bool
    @State private var hovering = false
    @Environment(\.isEnabled) private var isEnabled

    var body: some View {
        let size = Theme.Size.toggle
        let isOn = configuration.isOn
        Button {
            withMotion(Theme.Motion.snappy) { configuration.isOn.toggle() }
        } label: {
            ZStack(alignment: isOn ? .trailing : .leading) {
                Capsule()
                    .fill(isOn ? AnyShapeStyle(P.tealStrong.opacity(mixed ? 0.55 : 1)) : AnyShapeStyle(P.track.opacity(hovering ? 1.4 : 1)))
                    .shadow(color: isOn ? P.teal.opacity(0.35) : .clear, radius: 8)
                Circle()
                    .fill(.white)
                    .frame(width: size.height - 6, height: size.height - 6)
                    .shadow(color: .black.opacity(0.4), radius: 1.5, y: 1)
                    .overlay {
                        if mixed && isOn {
                            Capsule().fill(P.tealStrong).frame(width: 8, height: 2)
                        }
                    }
                    .padding(3)
            }
            .frame(width: size.width, height: size.height)
            .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .opacity(isEnabled ? 1 : 0.4)
        .onHover { hovering = $0 }
        .accessibilityRepresentation {
            Toggle(isOn: configuration.$isOn) { configuration.label }
        }
    }
}

// MARK: - 배지

struct Badge: View {
    enum Tone { case warning, info, accent, danger }
    let text: String
    var tone: Tone = .info

    var body: some View {
        Text(text)
            .font(F.badge)
            .foregroundStyle(foreground)
            .padding(.horizontal, 7)
            .padding(.vertical, 2.5)
            .background(foreground.opacity(0.16), in: RoundedRectangle(cornerRadius: Theme.Radius.badge, style: .continuous))
            .fixedSize()
    }

    private var foreground: Color {
        switch tone {
        case .warning: return P.amberText
        case .info: return P.slate
        case .accent: return P.teal
        case .danger: return P.coralText
        }
    }
}

// MARK: - 버튼

/// 큰 알약 버튼(청록 → 파랑 그라데이션, 빛 그림자)
struct PrimaryButtonStyle: ButtonStyle {
    var gradient: LinearGradient = P.accentGradient
    var glow: Color = Color(red: 50 / 255, green: 150 / 255, blue: 1)
    var height: CGFloat = Theme.Size.cta
    var font: Font = F.button

    func makeBody(configuration: Configuration) -> some View {
        PrimaryButtonBody(configuration: configuration, style: self)
    }
}

private struct PrimaryButtonBody: View {
    let configuration: ButtonStyleConfiguration
    let style: PrimaryButtonStyle
    @State private var hovering = false
    @Environment(\.isEnabled) private var isEnabled

    var body: some View {
        configuration.label
            .font(style.font)
            .foregroundStyle(P.onAccent)
            .padding(.horizontal, 22)
            .frame(maxWidth: .infinity)
            .frame(height: style.height)
            .background {
                RoundedRectangle(cornerRadius: style.height * 0.315, style: .continuous)
                    .fill(style.gradient)
                    .overlay(
                        RoundedRectangle(cornerRadius: style.height * 0.315, style: .continuous)
                            .fill(.white.opacity(hovering && isEnabled ? 0.10 : 0))
                    )
                    .overlay(alignment: .top) {
                        // 위쪽 얇은 빛(유리 느낌)
                        RoundedRectangle(cornerRadius: style.height * 0.315, style: .continuous)
                            .strokeBorder(LinearGradient(colors: [.white.opacity(0.45), .white.opacity(0)], startPoint: .top, endPoint: .center), lineWidth: 1)
                    }
            }
            .shadow(color: style.glow.opacity(isEnabled ? (hovering ? 0.5 : 0.38) : 0), radius: hovering ? 20 : 16, y: 10)
            .saturation(isEnabled ? 1 : 0.15)
            .opacity(isEnabled ? 1 : 0.45)
            .scaleEffect(configuration.isPressed ? 0.98 : 1)
            .motion(Theme.Motion.snappy, value: configuration.isPressed)
            .onHover { inside in withAnimation(Theme.Motion.hover) { hovering = inside } }
            .contentShape(Rectangle())
    }
}

/// 테두리만 있는 작은 알약 버튼(다시 스캔 · 취소 등)
struct GhostButtonStyle: ButtonStyle {
    var height: CGFloat = 32
    var prominent = false
    /// 주어진 폭을 다 채운다
    var expand = false

    func makeBody(configuration: Configuration) -> some View {
        GhostButtonBody(configuration: configuration, height: height, prominent: prominent, expand: expand)
    }
}

private struct GhostButtonBody: View {
    let configuration: ButtonStyleConfiguration
    let height: CGFloat
    let prominent: Bool
    let expand: Bool
    @State private var hovering = false
    @Environment(\.isEnabled) private var isEnabled

    var body: some View {
        configuration.label
            .font(height > 36 ? .system(size: 13.5, weight: .semibold) : F.buttonSmall)
            .foregroundStyle(P.text.opacity(0.88))
            .padding(.horizontal, 14)
            .frame(maxWidth: expand ? .infinity : nil)
            .frame(height: height)
            .background(Capsule().fill(Color.white.opacity(configuration.isPressed ? 0.14 : (hovering ? 0.08 : (prominent ? 0.06 : 0)))))
            .overlay(Capsule().strokeBorder(Color.white.opacity(hovering ? 0.24 : 0.14), lineWidth: 1))
            .opacity(isEnabled ? 1 : 0.4)
            .contentShape(Capsule())
            .onHover { inside in withAnimation(Theme.Motion.hover) { hovering = inside } }
    }
}

/// 글자만 있는 링크 버튼("권한 주기 ›")
struct LinkButtonStyle: ButtonStyle {
    var color: Color = P.link

    func makeBody(configuration: Configuration) -> some View {
        LinkButtonBody(configuration: configuration, color: color)
    }
}

private struct LinkButtonBody: View {
    let configuration: ButtonStyleConfiguration
    let color: Color
    @State private var hovering = false

    var body: some View {
        configuration.label
            .font(.system(size: 12, weight: .semibold))
            .foregroundStyle(color.opacity(configuration.isPressed ? 0.6 : 1))
            .underline(hovering)
            .contentShape(Rectangle())
            .onHover { hovering = $0 }
    }
}

/// 둥근 아이콘 버튼(닫기 · Finder에서 보기)
struct IconButtonStyle: ButtonStyle {
    var size: CGFloat = 26

    func makeBody(configuration: Configuration) -> some View {
        IconButtonBody(configuration: configuration, size: size)
    }
}

private struct IconButtonBody: View {
    let configuration: ButtonStyleConfiguration
    let size: CGFloat
    @State private var hovering = false

    var body: some View {
        configuration.label
            .font(.system(size: size * 0.46, weight: .semibold))
            .foregroundStyle(P.text.opacity(hovering ? 0.95 : 0.6))
            .frame(width: size, height: size)
            .background(Circle().fill(Color.white.opacity(configuration.isPressed ? 0.16 : (hovering ? 0.09 : 0))))
            .contentShape(Circle())
            .onHover { inside in withAnimation(Theme.Motion.hover) { hovering = inside } }
    }
}

// MARK: - 아이콘 칩

/// 색 아이콘 칩(둥근 사각형 위 SF Symbol)
struct IconChip: View {
    let symbol: String
    let color: Color
    var iconColor: Color?
    var size: CGFloat = Theme.Size.chip
    var dim = false

    var body: some View {
        let tint = dim ? P.slate : color
        RoundedRectangle(cornerRadius: size * 0.32, style: .continuous)
            .fill(tint.opacity(dim ? 0.12 : 0.17))
            .frame(width: size, height: size)
            .overlay {
                Image(systemName: symbol)
                    .font(.system(size: size * 0.45, weight: .medium))
                    .foregroundStyle(dim ? P.slate : (iconColor ?? color))
            }
            .accessibilityHidden(true)
    }
}

/// 앱 표식(청록 → 파랑 둥근 사각형에 쓸어 내는 곡선)
struct BrandMark: View {
    var size: CGFloat = 32

    var body: some View {
        RoundedRectangle(cornerRadius: size * 0.31, style: .continuous)
            .fill(P.accentGradientDiagonal)
            .frame(width: size, height: size)
            .overlay { SweepGlyph().stroke(P.onAccent.opacity(0.9), style: StrokeStyle(lineWidth: size * 0.07, lineCap: .round)).padding(size * 0.2) }
            .shadow(color: P.teal.opacity(0.35), radius: size * 0.28, y: size * 0.18)
            .accessibilityHidden(true)
    }
}

/// 쓸어 낸 자국 두 줄과 작은 반짝임(24×24 기준 그림을 크기에 맞춰 그린다)
struct SweepGlyph: Shape {
    func path(in rect: CGRect) -> Path {
        let s = min(rect.width, rect.height) / 24
        let o = CGPoint(x: rect.midX - 12 * s, y: rect.midY - 12 * s)
        func p(_ x: CGFloat, _ y: CGFloat) -> CGPoint { CGPoint(x: o.x + x * s, y: o.y + y * s) }
        var path = Path()
        path.move(to: p(4, 16))
        path.addCurve(to: p(14, 5), control1: p(8, 15), control2: p(12, 11))
        path.move(to: p(5, 20))
        path.addCurve(to: p(19, 8), control1: p(11, 19.5), control2: p(17, 15))
        path.move(to: p(19, 4)); path.addLine(to: p(19, 7))
        path.move(to: p(17.5, 5.5)); path.addLine(to: p(20.5, 5.5))
        return path
    }
}

// MARK: - 링

struct RingSegment: Identifiable, Equatable {
    let id: String
    var value: Double
    var color: Color
}

/// 분류별 비율로 나눈 도넛(둥근 끝, 은은한 빛). 값이 바뀌면 조각이 부드럽게 늘고 준다.
/// `reveal`(0...1)을 올리면 12시 방향부터 시계 방향으로 그려진다.
struct DonutRing: View {
    var segments: [RingSegment]
    var reveal: Double = 1
    var lineWidth: CGFloat = Theme.Size.ringStroke
    /// 조각 사이 틈(pt)
    var gap: CGFloat = 7

    var body: some View {
        GeometryReader { geo in
            let diameter = min(geo.size.width, geo.size.height) - lineWidth
            let circumference = .pi * diameter
            let total = max(segments.reduce(0) { $0 + max(0, $1.value) }, 1e-9)
            let spans = layout(total: total, circumference: circumference)
            ZStack {
                Circle()
                    .stroke(P.ringTrack, lineWidth: lineWidth)
                ForEach(spans, id: \.id) { span in
                    Circle()
                        .trim(from: span.from * reveal, to: span.to * reveal)
                        .stroke(span.color, style: StrokeStyle(lineWidth: lineWidth, lineCap: .round))
                        .opacity(span.visible ? 1 : 0)
                }
                .rotationEffect(.degrees(-90))
                .shadow(color: Color(red: 60 / 255, green: 140 / 255, blue: 1).opacity(0.35), radius: 16)
            }
            .frame(width: diameter, height: diameter)
            .position(x: geo.size.width / 2, y: geo.size.height / 2)
        }
        .accessibilityHidden(true)
    }

    private struct Span { let id: String; let from: Double; let to: Double; let color: Color; let visible: Bool }

    private func layout(total: Double, circumference: CGFloat) -> [Span] {
        var offset = 0.0
        let inset = Double((gap / 2 + lineWidth / 2) / circumference)
        // 둥근 끝이 양쪽으로 lineWidth/2씩 나오므로 그만큼 줄인다. 아주 작은 조각은 점으로 남는다.
        let minimum = 0.0005
        return segments.map { segment in
            let length = max(0, segment.value) / total
            let start = offset + inset
            let drawn = max(length - 2 * inset, minimum)
            offset += length
            return Span(id: segment.id, from: start, to: min(start + drawn, 1), color: segment.color, visible: segment.value > 0)
        }
    }
}

/// 스캔 중 링: 진행만큼 그라데이션으로 차고, 끝에 빛나는 점이 돈다
struct ProgressRing: View {
    var fraction: Double
    var lineWidth: CGFloat = Theme.Size.ringStroke
    var spinning = true
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var angle = 0.0

    var body: some View {
        GeometryReader { geo in
            let diameter = min(geo.size.width, geo.size.height) - lineWidth
            ZStack {
                Circle().stroke(P.ringTrack, lineWidth: lineWidth)
                Circle()
                    .trim(from: 0, to: max(0.002, min(1, fraction)))
                    .stroke(AngularGradient(colors: [P.teal.opacity(0.35), P.teal, P.blue], center: .center,
                                            startAngle: .degrees(0), endAngle: .degrees(360 * max(fraction, 0.05))),
                            style: StrokeStyle(lineWidth: lineWidth, lineCap: .round))
                    .rotationEffect(.degrees(-90))
                    .shadow(color: P.teal.opacity(0.35), radius: 14)
                    .motion(Theme.Motion.spring, value: fraction)
                if spinning {
                    // 링 안쪽을 도는 얇은 빛줄기
                    Circle()
                        .trim(from: 0, to: 0.18)
                        .stroke(AngularGradient(colors: [P.blue.opacity(0), P.blueText.opacity(0.9)], center: .center,
                                                startAngle: .degrees(0), endAngle: .degrees(65)),
                                style: StrokeStyle(lineWidth: 3, lineCap: .round))
                        .padding(lineWidth + 8)
                        .rotationEffect(.degrees(angle - 90))
                }
            }
            .frame(width: diameter, height: diameter)
            .position(x: geo.size.width / 2, y: geo.size.height / 2)
        }
        .onAppear {
            guard spinning, !reduceMotion else { return }
            withAnimation(.linear(duration: 1.6).repeatForever(autoreverses: false)) { angle = 360 }
        }
        .accessibilityHidden(true)
    }
}

/// 다 끝난 링(청록 → 파랑 → 청록, 이음매 없이). `fraction`만큼 그려진다.
struct CompleteRing: View {
    var fraction: Double
    var lineWidth: CGFloat = Theme.Size.ringStroke

    var body: some View {
        GeometryReader { geo in
            let diameter = min(geo.size.width, geo.size.height) - lineWidth
            ZStack {
                Circle().stroke(P.ringTrack, lineWidth: lineWidth)
                Circle()
                    .trim(from: 0, to: max(0.001, min(1, fraction)))
                    .stroke(AngularGradient(colors: [P.teal, P.blue, P.blueSoft, P.teal], center: .center),
                            style: StrokeStyle(lineWidth: lineWidth, lineCap: .round))
                    .rotationEffect(.degrees(-90))
                    .shadow(color: P.teal.opacity(0.4), radius: 18)
            }
            .frame(width: diameter, height: diameter)
            .position(x: geo.size.width / 2, y: geo.size.height / 2)
        }
        .accessibilityHidden(true)
    }
}

// MARK: - 올라가는 숫자

/// 바뀌면 숫자가 부드럽게 올라가거나 내려가는 용량(큰 숫자 + 작은 단위)
struct CountingBytes: View, Animatable {
    var bytes: Double
    var numberFont: Font = F.hero
    var unitFont: Font = F.heroUnit
    var unitColor: Color = P.text.opacity(0.75)
    var tracking: CGFloat = -2.6

    var animatableData: Double {
        get { bytes }
        set { bytes = newValue }
    }

    var body: some View {
        let parts = ByteParts(bytes)
        HStack(alignment: .firstTextBaseline, spacing: 4) {
            Text(parts.number)
                .font(numberFont)
                .tracking(tracking)
                .foregroundStyle(P.text)
            Text(parts.unit)
                .font(unitFont)
                .foregroundStyle(unitColor)
        }
        .lineLimit(1)
        .fixedSize()
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(parts.text)
    }
}

/// 줄의 용량(숫자 + 작은 단위)
struct SizeText: View {
    let bytes: Int64
    var dim = false
    var font: Font = F.rowSize
    var unitFont: Font = F.rowUnit
    /// 숫자 앞에 붙는 작은 말(예: simctl 런타임 크기는 "최대")
    var prefix: String? = nil

    var body: some View {
        let parts = ByteParts(bytes)
        HStack(alignment: .firstTextBaseline, spacing: 2) {
            if let prefix {
                Text(prefix).font(unitFont).foregroundStyle(P.text.opacity(0.55)).padding(.trailing, 2)
            }
            Text(parts.number).font(font).tracking(-0.3)
                .foregroundStyle(dim ? P.text.opacity(0.6) : P.text)
            Text(parts.unit).font(unitFont).foregroundStyle(P.text.opacity(0.55))
        }
        .lineLimit(1)
        .fixedSize()
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(prefix.map { "\($0) \(parts.text)" } ?? parts.text)
    }
}

// MARK: - 체크

/// 둥근 체크(항목 고르기). 일부만 고른 상태는 가로줄.
struct RoundCheck: View {
    let isOn: Bool
    var mixed = false
    let label: String
    let action: () -> Void
    @State private var hovering = false

    var body: some View {
        Button(action: { withMotion(Theme.Motion.snappy, action) }) {
            ZStack {
                Circle()
                    .strokeBorder(Color.white.opacity(isOn || mixed ? 0 : (hovering ? 0.45 : 0.25)), lineWidth: 1.5)
                    .background(Circle().fill(isOn || mixed ? AnyShapeStyle(P.accentGradientDiagonal) : AnyShapeStyle(Color.white.opacity(hovering ? 0.06 : 0))))
                if mixed {
                    Capsule().fill(P.onAccent).frame(width: 8, height: 2)
                } else if isOn {
                    Image(systemName: "checkmark").font(.system(size: 9.5, weight: .heavy)).foregroundStyle(P.onAccent)
                }
            }
            .frame(width: 20, height: 20)
            .shadow(color: isOn ? P.teal.opacity(0.35) : .clear, radius: 5)
            .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .onHover { hovering = $0 }
        .accessibilityLabel(label)
        .accessibilityValue(isOn ? "선택됨" : (mixed ? "일부 선택됨" : "선택 안 됨"))
        .accessibilityAddTraits(isOn ? .isSelected : [])
    }
}

// MARK: - 작은 돌이

/// 작은 회전 표시(스캔 중인 줄). 동작 줄이기면 멈춘 호.
struct Spinner: View {
    var size: CGFloat = 14
    var color: Color = P.teal
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var spin = false

    var body: some View {
        Circle()
            .trim(from: 0.1, to: 0.8)
            .stroke(color, style: StrokeStyle(lineWidth: 2, lineCap: .round))
            .frame(width: size, height: size)
            .rotationEffect(.degrees(spin ? 360 : 0))
            .onAppear {
                guard !reduceMotion else { return }
                withAnimation(.linear(duration: 0.9).repeatForever(autoreverses: false)) { spin = true }
            }
            .accessibilityLabel("진행 중")
    }
}

// MARK: - 칩 고르기

/// 알약 칩 여러 개 중 하나 고르기(기준 크기 등)
struct ChipPicker<Value: Hashable>: View {
    let options: [Value]
    @Binding var selection: Value
    let title: (Value) -> String
    var accessibilityName: String

    var body: some View {
        HStack(spacing: 6) {
            ForEach(options, id: \.self) { option in
                ChipButton(title: title(option), isOn: option == selection) {
                    withMotion(Theme.Motion.snappy) { selection = option }
                }
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel(accessibilityName)
    }
}

struct ChipButton: View {
    let title: String
    let isOn: Bool
    let action: () -> Void
    @State private var hovering = false

    var body: some View {
        Button(action: action) {
            Text(title)
                .font(.system(size: 12, weight: isOn ? .bold : .medium).monospacedDigit())
                .foregroundStyle(isOn ? P.onAccent : P.text.opacity(hovering ? 0.95 : 0.72))
                .padding(.horizontal, 12)
                .frame(height: 28)
                .background {
                    Capsule().fill(isOn ? AnyShapeStyle(P.accentGradient) : AnyShapeStyle(Color.white.opacity(hovering ? 0.10 : 0.06)))
                }
                .overlay(Capsule().strokeBorder(Color.white.opacity(isOn ? 0 : 0.08), lineWidth: 1))
                .shadow(color: isOn ? P.teal.opacity(0.3) : .clear, radius: 8, y: 3)
                .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .onHover { inside in withAnimation(Theme.Motion.hover) { hovering = inside } }
        .accessibilityAddTraits(isOn ? .isSelected : [])
    }
}

// MARK: - 검색 칸

struct GlassSearchField: View {
    let placeholder: String
    @Binding var text: String
    @FocusState private var focused: Bool

    var body: some View {
        HStack(spacing: 8) {
            Image(systemName: "magnifyingglass")
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(P.textSecondary)
            TextField(placeholder, text: $text, prompt: Text(placeholder).foregroundStyle(P.textTertiary))
                .textFieldStyle(.plain)
                .font(F.body)
                .foregroundStyle(P.text)
                .focused($focused)
            if !text.isEmpty {
                Button { text = "" } label: { Image(systemName: "xmark.circle.fill") }
                    .buttonStyle(.plain)
                    .foregroundStyle(P.textTertiary)
                    .accessibilityLabel("검색어 지우기")
            }
        }
        .padding(.horizontal, 12)
        .frame(height: 34)
        .background(Color.white.opacity(focused ? 0.08 : 0.05), in: RoundedRectangle(cornerRadius: 11, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 11, style: .continuous)
            .strokeBorder(focused ? P.teal.opacity(0.5) : P.cardStroke, lineWidth: 1))
        .motion(Theme.Motion.hover, value: focused)
    }
}

// MARK: - 안내 카드

/// 권한 · 오류 · 결과 안내(색 띠가 있는 유리 카드)
struct NoticeCard<Actions: View>: View {
    enum Tone { case info, warning, success, danger }
    let tone: Tone
    let symbol: String
    let title: String
    var message: String?
    var onClose: (() -> Void)?
    @ViewBuilder var actions: () -> Actions

    var body: some View {
        HStack(alignment: .center, spacing: 12) {
            IconChip(symbol: symbol, color: color, size: 34)
            VStack(alignment: .leading, spacing: 3) {
                Text(title).font(F.bodyStrong).foregroundStyle(P.text)
                if let message {
                    Text(message).font(F.rowSubtitle).foregroundStyle(P.textSecondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            Spacer(minLength: 8)
            actions()
            if let onClose {
                Button(action: onClose) { Image(systemName: "xmark") }
                    .buttonStyle(IconButtonStyle())
                    .accessibilityLabel("닫기")
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 12)
        .background(color.opacity(0.07), in: RoundedRectangle(cornerRadius: Theme.Radius.card, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: Theme.Radius.card, style: .continuous).strokeBorder(color.opacity(0.22), lineWidth: 1))
    }

    private var color: Color {
        switch tone {
        case .info: return P.blueText
        case .warning: return P.amber
        case .success: return P.teal
        case .danger: return P.coral
        }
    }
}

extension NoticeCard where Actions == EmptyView {
    init(tone: Tone, symbol: String, title: String, message: String? = nil, onClose: (() -> Void)? = nil) {
        self.init(tone: tone, symbol: symbol, title: title, message: message, onClose: onClose) { EmptyView() }
    }
}

// MARK: - 빈 상태

/// 빈 화면 · 시작 전 화면(큰 칩 + 제목 + 설명 + 버튼)
struct EmptyStateView<Action: View>: View {
    let symbol: String
    var color: Color = P.teal
    let title: String
    let message: String
    @ViewBuilder var action: () -> Action

    var body: some View {
        VStack(spacing: 16) {
            ZStack {
                Circle().fill(color.opacity(0.12)).frame(width: 120, height: 120).blur(radius: 18)
                IconChip(symbol: symbol, color: color, size: 72)
            }
            VStack(spacing: 6) {
                Text(title).font(.system(size: 19, weight: .heavy)).foregroundStyle(P.text)
                Text(message).font(F.body).foregroundStyle(P.textSecondary)
                    .multilineTextAlignment(.center)
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: 380)
            }
            action()
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .padding(24)
    }
}

extension EmptyStateView where Action == EmptyView {
    init(symbol: String, color: Color = P.teal, title: String, message: String) {
        self.init(symbol: symbol, color: color, title: title, message: message) { EmptyView() }
    }
}

// MARK: - 화면 머리

/// 본문 위 제목 · 부제 · 오른쪽 버튼
struct ScreenHeader<Trailing: View>: View {
    let title: String
    var subtitle: String?
    @ViewBuilder var trailing: () -> Trailing

    var body: some View {
        HStack(alignment: .bottom) {
            VStack(alignment: .leading, spacing: 4) {
                Text(title)
                    .font(F.title)
                    .tracking(-0.5)
                    .foregroundStyle(P.text)
                    .accessibilityAddTraits(.isHeader)
                if let subtitle {
                    Text(subtitle).font(F.subtitle).foregroundStyle(P.textSecondary).lineLimit(1)
                }
            }
            Spacer(minLength: 12)
            trailing()
        }
    }
}

// MARK: - 확인 시트

/// 지우기 전에 띄우는 시트의 틀(어두운 바탕, 제목, 내용, 취소 · 실행 버튼)
struct ConfirmSheet<Content: View>: View {
    let symbol: String
    let title: String
    let confirmTitle: String
    var confirmSymbol = "trash"
    let onCancel: () -> Void
    let onConfirm: () -> Void
    @ViewBuilder var content: () -> Content

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            HStack(spacing: 12) {
                IconChip(symbol: symbol, color: P.coral, iconColor: P.coralText, size: 40)
                Text(title)
                    .font(F.sheetTitle)
                    .tracking(-0.3)
                    .foregroundStyle(P.text)
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityAddTraits(.isHeader)
            }
            content()
            HStack(spacing: 10) {
                Button("취소", action: onCancel)
                    .buttonStyle(GhostButtonStyle(height: 44, prominent: true, expand: true))
                    .keyboardShortcut(.cancelAction)
                    .frame(width: 120)
                Button(action: onConfirm) {
                    Label(confirmTitle, systemImage: confirmSymbol)
                }
                .buttonStyle(PrimaryButtonStyle(gradient: P.dangerGradient, glow: P.coral, height: 44, font: .system(size: 14.5, weight: .heavy)))
            }
        }
        .padding(24)
        .frame(width: 470)
        .background(SheetBackground())
        .environment(\.colorScheme, .dark)
    }
}

struct SheetBackground: View {
    var body: some View {
        ZStack {
            Color(hex: 0x0C1326)
            EllipticalGradient(colors: [P.glowBlue.opacity(0.28), .clear], center: UnitPoint(x: 0.2, y: 0), startRadiusFraction: 0, endRadiusFraction: 0.7)
        }
        .ignoresSafeArea()
    }
}

/// 시트 안의 한 줄 경고 · 안내
struct SheetNote: View {
    enum Tone { case neutral, warning, danger }
    let tone: Tone
    let symbol: String
    let text: String

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 9) {
            Image(systemName: symbol)
                .font(.system(size: 12, weight: .bold))
                .foregroundStyle(color)
                .frame(width: 16)
            Text(text)
                .font(.system(size: 12.5))
                .foregroundStyle(tone == .neutral ? P.textSecondary : P.text.opacity(0.88))
                .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 9)
        .background(color.opacity(tone == .neutral ? 0.05 : 0.10), in: RoundedRectangle(cornerRadius: 11, style: .continuous))
    }

    private var color: Color {
        switch tone {
        case .neutral: return P.slate
        case .warning: return P.amber
        case .danger: return P.coral
        }
    }
}

// MARK: - 건너뜀 목록

/// 정리 결과의 건너뛴 항목(이유별 개수 + 펼치면 경로)
struct SkippedList: View {
    let skipped: [CleanReport.Skipped]
    var home: URL = Services.locations.home
    @State private var expanded = false

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text("건너뛴 항목 \(skipped.count)개").font(F.bodyStrong).foregroundStyle(P.text)
                Spacer()
                Button(expanded ? "접기" : "자세히") { withMotion { expanded.toggle() } }
                    .buttonStyle(LinkButtonStyle())
            }
            ForEach(reasons, id: \.0) { reason, count in
                HStack(spacing: 8) {
                    Circle().fill(Theme.Palette.amber).frame(width: 6, height: 6)
                    Text(reason).font(F.rowSubtitle).foregroundStyle(P.text.opacity(0.8))
                    Spacer()
                    Text("\(count)개").font(F.rowSubtitle.monospacedDigit()).foregroundStyle(P.textSecondary)
                }
            }
            if expanded {
                ScrollView {
                    VStack(alignment: .leading, spacing: 4) {
                        ForEach(Array(skipped.enumerated()), id: \.offset) { _, entry in
                            Text(tildePath(URL(fileURLWithPath: entry.path), home: home))
                                .font(F.itemDetail.monospaced())
                                .foregroundStyle(P.textTertiary)
                                .lineLimit(1)
                                .truncationMode(.middle)
                                .textSelection(.enabled)
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
                .frame(maxHeight: 120)
                .transition(.opacity)
            }
        }
        .padding(14)
        .glassCard()
    }

    private var reasons: [(String, Int)] {
        var counts: [String: Int] = [:]
        for entry in skipped { counts[entry.reason, default: 0] += 1 }
        return counts.sorted { $0.value > $1.value }.map { ($0.key, $0.value) }
    }
}

// MARK: - 본문 틀

extension View {
    /// 본문 여백과 최대 폭(큰 창에서는 가운데로 모은다)
    func mainContainer(maxWidth: CGFloat = Theme.Size.contentMaxWidth) -> some View {
        self
            .padding(Theme.Space.mainInsets)
            .padding(.top, 8)
            .frame(maxWidth: maxWidth)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    /// 스크롤 목록 아래 끝을 흐리게(더 있다는 표시)
    func fadeBottomEdge(_ height: CGFloat = 28) -> some View {
        mask {
            VStack(spacing: 0) {
                Color.black
                LinearGradient(colors: [.black, .black.opacity(0)], startPoint: .top, endPoint: .bottom).frame(height: height)
            }
        }
    }
}

// MARK: - 스크롤 막대 숨기기 없이 어두운 스크롤

extension View {
    /// 어두운 바탕에서 스크롤 막대가 밝게 보이도록
    func darkScroll() -> some View {
        scrollContentBackground(.hidden)
            .scrollIndicators(.automatic)
    }
}
