// 쓱싹 앱 아이콘(1024×1024 PNG)을 그린다.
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

func color(_ hex: UInt32, _ alpha: CGFloat = 1) -> CGColor {
    CGColor(red: CGFloat((hex >> 16) & 0xFF) / 255, green: CGFloat((hex >> 8) & 0xFF) / 255,
            blue: CGFloat(hex & 0xFF) / 255, alpha: alpha)
}

// 1. 바탕: macOS 아이콘 격자(824px 본체, 둥근 사각형)와 그림자
let body = CGRect(x: 100, y: 100, width: 824, height: 824)
let radius: CGFloat = 185
let bodyPath = CGPath(roundedRect: body, cornerWidth: radius, cornerHeight: radius, transform: nil)
ctx.saveGState()
ctx.setShadow(offset: CGSize(width: 0, height: -12), blur: 28, color: color(0x000000, 0.28))
ctx.addPath(bodyPath)
ctx.setFillColor(color(0x1E6FD9))
ctx.fillPath()
ctx.restoreGState()

ctx.saveGState()
ctx.addPath(bodyPath)
ctx.clip()
let gradient = CGGradient(colorsSpace: CGColorSpaceCreateDeviceRGB(),
                          colors: [color(0x5BE3C4), color(0x2C9BE8), color(0x2C5FD8)] as CFArray,
                          locations: [0, 0.55, 1])!
ctx.drawLinearGradient(gradient, start: CGPoint(x: 100, y: 924), end: CGPoint(x: 924, y: 100), options: [])
// 위쪽 은은한 빛
let gloss = CGGradient(colorsSpace: CGColorSpaceCreateDeviceRGB(),
                       colors: [color(0xFFFFFF, 0.22), color(0xFFFFFF, 0)] as CFArray, locations: [0, 1])!
ctx.drawRadialGradient(gloss, startCenter: CGPoint(x: 330, y: 860), startRadius: 0,
                       endCenter: CGPoint(x: 330, y: 860), endRadius: 560, options: [])

// 2. 쓸어 낸 자국: 세 줄의 곡선(굵기 · 투명도를 달리해 움직임을 준다)
ctx.setLineCap(.round)
let strokes: [(CGFloat, CGFloat, CGFloat)] = [(0, 70, 1.0), (-110, 46, 0.75), (-205, 28, 0.5)]
for (offset, width, alpha) in strokes {
    let path = CGMutablePath()
    path.move(to: CGPoint(x: 250, y: 380 + offset))
    path.addCurve(to: CGPoint(x: 700, y: 600 + offset * 0.4),
                  control1: CGPoint(x: 380, y: 250 + offset),
                  control2: CGPoint(x: 600, y: 330 + offset * 0.6))
    ctx.addPath(path)
    ctx.setLineWidth(width)
    ctx.setStrokeColor(color(0xFFFFFF, alpha))
    ctx.strokePath()
}

// 3. 반짝임: 네 갈래 별 두 개
func sparkle(center: CGPoint, radius r: CGFloat, alpha: CGFloat) {
    let path = CGMutablePath()
    let inner = r * 0.2
    path.move(to: CGPoint(x: center.x, y: center.y + r))
    path.addQuadCurve(to: CGPoint(x: center.x + r, y: center.y), control: CGPoint(x: center.x + inner, y: center.y + inner))
    path.addQuadCurve(to: CGPoint(x: center.x, y: center.y - r), control: CGPoint(x: center.x + inner, y: center.y - inner))
    path.addQuadCurve(to: CGPoint(x: center.x - r, y: center.y), control: CGPoint(x: center.x - inner, y: center.y - inner))
    path.addQuadCurve(to: CGPoint(x: center.x, y: center.y + r), control: CGPoint(x: center.x - inner, y: center.y + inner))
    ctx.addPath(path)
    ctx.setFillColor(color(0xFFFFFF, alpha))
    ctx.fillPath()
}
sparkle(center: CGPoint(x: 735, y: 715), radius: 120, alpha: 1)
sparkle(center: CGPoint(x: 590, y: 790), radius: 55, alpha: 0.85)
sparkle(center: CGPoint(x: 820, y: 560), radius: 38, alpha: 0.7)
ctx.restoreGState()

NSGraphicsContext.restoreGraphicsState()
guard let png = rep.representation(using: .png, properties: [:]) else { exit(1) }
try png.write(to: output)
