// 앱 아이콘(1024px PNG)을 그린다. 사용법: swift scripts/make-icon.swift <출력.png>
import AppKit

let size: CGFloat = 1024
let out = CommandLine.arguments.count > 1 ? CommandLine.arguments[1] : "icon.png"
let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: Int(size), pixelsHigh: Int(size), bitsPerSample: 8,
                           samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB,
                           bytesPerRow: 0, bitsPerPixel: 0)!
NSGraphicsContext.saveGraphicsState()
NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)

// 바탕: 초록 그라데이션 둥근 사각형
let bg = NSBezierPath(roundedRect: NSRect(x: 100, y: 100, width: 824, height: 824), xRadius: 185, yRadius: 185)
NSGradient(starting: NSColor(srgbRed: 0.42, green: 0.80, blue: 0.36, alpha: 1),
           ending: NSColor(srgbRed: 0.13, green: 0.55, blue: 0.27, alpha: 1))!.draw(in: bg, angle: -90)

// 종이
let paper = NSBezierPath(roundedRect: NSRect(x: 255, y: 190, width: 450, height: 600), xRadius: 36, yRadius: 36)
NSColor(white: 0, alpha: 0.18).setFill()
NSBezierPath(roundedRect: NSRect(x: 265, y: 176, width: 450, height: 600), xRadius: 36, yRadius: 36).fill()
NSColor.white.setFill()
paper.fill()

// 글줄
NSColor(srgbRed: 0.75, green: 0.80, blue: 0.85, alpha: 1).setFill()
for (i, w) in [300.0, 360, 250, 330, 200].enumerated() {
    NSBezierPath(roundedRect: NSRect(x: 310, y: 680 - Double(i) * 85, width: w, height: 28), xRadius: 14, yRadius: 14).fill()
}

// ++
let plus = NSColor(srgbRed: 0.10, green: 0.45, blue: 0.22, alpha: 1)
func drawPlus(cx: CGFloat, cy: CGFloat, s: CGFloat) {
    let t = s * 0.32
    let p = NSBezierPath()
    p.appendRoundedRect(NSRect(x: cx - s / 2, y: cy - t / 2, width: s, height: t), xRadius: t / 2, yRadius: t / 2)
    p.appendRoundedRect(NSRect(x: cx - t / 2, y: cy - s / 2, width: t, height: s), xRadius: t / 2, yRadius: t / 2)
    NSColor.white.setFill()
    NSBezierPath(ovalIn: NSRect(x: cx - s * 0.72, y: cy - s * 0.72, width: s * 1.44, height: s * 1.44)).fill()
    plus.setFill()
    p.fill()
}
drawPlus(cx: 640, cy: 290, s: 150)
drawPlus(cx: 800, cy: 290, s: 150)

NSGraphicsContext.restoreGraphicsState()
try! rep.representation(using: .png, properties: [:])!.write(to: URL(fileURLWithPath: out))
