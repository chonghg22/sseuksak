// Sweeply 앱 아이콘(1024×1024 PNG)을 그린다. "딥 글로우" 정체성:
// 청록 → 파랑 그라데이션 둥근 사각형 위에 짙은 남색으로 쓸어 낸 곡선 두 줄과 작은 반짝임.
// 앱 안의 표식(BrandMark · SweepGlyph)과 같은 그림이다.
// 사용: swift scripts/make-icon.swift <출력.png>
import AppKit

let size: CGFloat = 1024
guard CommandLine.arguments.count >= 2 else {
    FileHandle.standardError.write("사용: make-icon.swift <출력.png>\n".data(using: .utf8)!)
    exit(2)
}
let output = URL(fileURLWithPath: CommandLine.arguments[1])

let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: Int(size), pixelsHigh: Int(size),
                           bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
                           colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
NSGraphicsContext.saveGraphicsState()
NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
let ctx = NSGraphicsContext.current!.cgContext
let space = CGColorSpaceCreateDeviceRGB()

func color(_ hex: UInt32, _ alpha: CGFloat = 1) -> CGColor {
    CGColor(red: CGFloat((hex >> 16) & 0xFF) / 255, green: CGFloat((hex >> 8) & 0xFF) / 255,
            blue: CGFloat(hex & 0xFF) / 255, alpha: alpha)
}

// 1. 바탕: macOS 아이콘 격자(824px 본체, 둥근 사각형)와 그림자
let body = CGRect(x: 100, y: 100, width: 824, height: 824)
let radius: CGFloat = 185
let bodyPath = CGPath(roundedRect: body, cornerWidth: radius, cornerHeight: radius, transform: nil)
ctx.saveGState()
ctx.setShadow(offset: CGSize(width: 0, height: -14), blur: 30, color: color(0x02081A, 0.45))
ctx.addPath(bodyPath)
ctx.setFillColor(color(0x2A7FF0))
ctx.fillPath()
ctx.restoreGState()

ctx.saveGState()
ctx.addPath(bodyPath)
ctx.clip()
// 청록(왼쪽 위) → 파랑(오른쪽 아래)
let gradient = CGGradient(colorsSpace: space,
                          colors: [color(0x2BE4C3), color(0x2FB5E6), color(0x3D86FF), color(0x3466F0)] as CFArray,
                          locations: [0, 0.4, 0.78, 1])!
ctx.drawLinearGradient(gradient, start: CGPoint(x: 100, y: 924), end: CGPoint(x: 924, y: 100), options: [])
// 왼쪽 위 은은한 빛
let gloss = CGGradient(colorsSpace: space, colors: [color(0xFFFFFF, 0.28), color(0xFFFFFF, 0)] as CFArray, locations: [0, 1])!
ctx.drawRadialGradient(gloss, startCenter: CGPoint(x: 300, y: 860), startRadius: 0,
                       endCenter: CGPoint(x: 300, y: 860), endRadius: 600, options: [])
// 오른쪽 아래 살짝 깊게
let depth = CGGradient(colorsSpace: space, colors: [color(0x10225A, 0.30), color(0x10225A, 0)] as CFArray, locations: [0, 1])!
ctx.drawRadialGradient(depth, startCenter: CGPoint(x: 900, y: 120), startRadius: 0,
                       endCenter: CGPoint(x: 900, y: 120), endRadius: 640, options: [])
// 위쪽 테두리 빛
ctx.addPath(CGPath(roundedRect: body.insetBy(dx: 3, dy: 3), cornerWidth: radius - 3, cornerHeight: radius - 3, transform: nil))
ctx.setStrokeColor(color(0xFFFFFF, 0.22))
ctx.setLineWidth(6)
ctx.strokePath()

// 2. 쓸어 낸 곡선: 24×24 격자 그림(앱 안의 SweepGlyph와 같다)을 키운다. 격자는 y가 아래로 커진다.
// 곡선과 반짝임을 합친 범위(격자 x 4~22, y 2~20)의 가운데가 아이콘 가운데에 오게 둔다.
let glyphBox = CGRect(x: 187, y: 187, width: 600, height: 600)
let unit = glyphBox.width / 24
func p(_ x: CGFloat, _ y: CGFloat) -> CGPoint { CGPoint(x: glyphBox.minX + x * unit, y: glyphBox.maxY - y * unit) }

func sweepPath() -> CGPath {
    let path = CGMutablePath()
    path.move(to: p(4, 16))
    path.addCurve(to: p(14, 5), control1: p(8, 15), control2: p(12, 11))
    path.move(to: p(5, 20))
    path.addCurve(to: p(19, 8), control1: p(11, 19.5), control2: p(17, 15))
    return path
}

ctx.setLineCap(.round)
ctx.setLineJoin(.round)
// 곡선 아래 얇은 빛 그림자
ctx.saveGState()
ctx.setShadow(offset: CGSize(width: 0, height: -10), blur: 24, color: color(0x02081A, 0.35))
ctx.addPath(sweepPath())
ctx.setLineWidth(unit * 2.05)
ctx.setStrokeColor(color(0x061226))
ctx.strokePath()
ctx.restoreGState()

// 3. 반짝임: 네 갈래 별(오른쪽 위)
func sparkle(center: CGPoint, radius r: CGFloat, fill: CGColor) {
    let path = CGMutablePath()
    let inner = r * 0.18
    path.move(to: CGPoint(x: center.x, y: center.y + r))
    path.addQuadCurve(to: CGPoint(x: center.x + r, y: center.y), control: CGPoint(x: center.x + inner, y: center.y + inner))
    path.addQuadCurve(to: CGPoint(x: center.x, y: center.y - r), control: CGPoint(x: center.x + inner, y: center.y - inner))
    path.addQuadCurve(to: CGPoint(x: center.x - r, y: center.y), control: CGPoint(x: center.x - inner, y: center.y - inner))
    path.addQuadCurve(to: CGPoint(x: center.x, y: center.y + r), control: CGPoint(x: center.x - inner, y: center.y + inner))
    ctx.addPath(path)
    ctx.setFillColor(fill)
    ctx.fillPath()
}
ctx.saveGState()
ctx.setShadow(offset: .zero, blur: 30, color: color(0xFFFFFF, 0.6))
sparkle(center: p(19, 5.2), radius: unit * 3.1, fill: color(0xFFFFFF))
ctx.restoreGState()
sparkle(center: p(15.6, 2.2), radius: unit * 1.15, fill: color(0xFFFFFF, 0.85))
ctx.restoreGState()

NSGraphicsContext.restoreGraphicsState()
guard let png = rep.representation(using: .png, properties: [:]) else { exit(1) }
try png.write(to: output)
