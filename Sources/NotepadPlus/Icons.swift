import AppKit

/// 툴바·탭 아이콘. Notepad++ 툴바처럼 작고 색이 있는 16pt 아이콘을 코드로 그린다.
enum Icons {
    private static func image(_ draw: @escaping (NSRect) -> Void) -> NSImage {
        let img = NSImage(size: NSSize(width: 16, height: 16), flipped: true) { rect in
            draw(rect)
            return true
        }
        return img
    }

    private static func symbol(_ name: String, _ colors: [NSColor], size: CGFloat = 13, weight: NSFont.Weight = .regular) -> NSImage {
        let config = NSImage.SymbolConfiguration(pointSize: size, weight: weight)
            .applying(NSImage.SymbolConfiguration(paletteColors: colors))
        let base = NSImage(systemSymbolName: name, accessibilityDescription: nil) ?? NSImage()
        return base.withSymbolConfiguration(config) ?? base
    }

    // MARK: - 그리기 도구

    static func drawFloppy(in r: NSRect, color: NSColor) {
        let body = NSBezierPath(roundedRect: r.insetBy(dx: 0.5, dy: 0.5), xRadius: 1.5, yRadius: 1.5)
        color.setFill()
        body.fill()
        color.blended(withFraction: 0.35, of: .black)?.setStroke()
        body.lineWidth = 1
        body.stroke()
        let w = r.width, h = r.height
        // 위쪽 셔터
        NSColor(white: 0.92, alpha: 1).setFill()
        NSRect(x: r.minX + w * 0.25, y: r.minY + 1, width: w * 0.5, height: h * 0.33).fill()
        color.blended(withFraction: 0.35, of: .black)?.setFill()
        NSRect(x: r.minX + w * 0.55, y: r.minY + 1 + h * 0.06, width: w * 0.12, height: h * 0.2).fill()
        // 아래쪽 라벨
        NSColor.white.setFill()
        NSRect(x: r.minX + w * 0.18, y: r.minY + h * 0.55, width: w * 0.64, height: h * 0.38).fill()
    }

    private static func drawPage(_ r: NSRect, fill: NSColor = .white) {
        let fold: CGFloat = 4
        let p = NSBezierPath()
        p.move(to: NSPoint(x: r.minX, y: r.minY))
        p.line(to: NSPoint(x: r.maxX - fold, y: r.minY))
        p.line(to: NSPoint(x: r.maxX, y: r.minY + fold))
        p.line(to: NSPoint(x: r.maxX, y: r.maxY))
        p.line(to: NSPoint(x: r.minX, y: r.maxY))
        p.close()
        fill.setFill()
        p.fill()
        NSColor(white: 0.45, alpha: 1).setStroke()
        p.lineWidth = 1
        p.stroke()
        let f = NSBezierPath()
        f.move(to: NSPoint(x: r.maxX - fold, y: r.minY))
        f.line(to: NSPoint(x: r.maxX - fold, y: r.minY + fold))
        f.line(to: NSPoint(x: r.maxX, y: r.minY + fold))
        f.stroke()
    }

    private static func drawLines(in r: NSRect) {
        NSColor(srgbRed: 0.55, green: 0.65, blue: 0.85, alpha: 1).setFill()
        var y = r.minY + 5.5
        while y < r.maxY - 2 {
            NSRect(x: r.minX + 2.5, y: y, width: r.width - 6, height: 1).fill()
            y += 2.5
        }
    }

    private static func drawCross(center c: NSPoint, size s: CGFloat) {
        let p = NSBezierPath()
        p.move(to: NSPoint(x: c.x - s, y: c.y - s))
        p.line(to: NSPoint(x: c.x + s, y: c.y + s))
        p.move(to: NSPoint(x: c.x + s, y: c.y - s))
        p.line(to: NSPoint(x: c.x - s, y: c.y + s))
        p.lineWidth = 2
        p.lineCapStyle = .round
        NSColor(srgbRed: 0.85, green: 0.12, blue: 0.12, alpha: 1).setStroke()
        p.stroke()
    }

    // MARK: - 아이콘

    static let newFile = image { _ in
        drawPage(NSRect(x: 2.5, y: 1.5, width: 10, height: 13))
        let c = NSPoint(x: 12.5, y: 4)
        NSColor(srgbRed: 0.98, green: 0.78, blue: 0.1, alpha: 1).setFill()
        NSBezierPath(ovalIn: NSRect(x: c.x - 3, y: c.y - 3, width: 6, height: 6)).fill()
    }

    static let open = image { _ in
        let back = NSBezierPath(roundedRect: NSRect(x: 1, y: 3, width: 13, height: 10.5), xRadius: 1, yRadius: 1)
        NSColor(srgbRed: 0.86, green: 0.65, blue: 0.18, alpha: 1).setFill()
        back.fill()
        NSRect(x: 1, y: 2, width: 5.5, height: 2).fill()
        let front = NSBezierPath()
        front.move(to: NSPoint(x: 3, y: 6.5))
        front.line(to: NSPoint(x: 15.5, y: 6.5))
        front.line(to: NSPoint(x: 13.5, y: 13.5))
        front.line(to: NSPoint(x: 1, y: 13.5))
        front.close()
        NSColor(srgbRed: 0.99, green: 0.84, blue: 0.36, alpha: 1).setFill()
        front.fill()
        NSColor(srgbRed: 0.7, green: 0.5, blue: 0.1, alpha: 1).setStroke()
        front.lineWidth = 0.8
        front.stroke()
    }

    static let save = image { _ in
        drawFloppy(in: NSRect(x: 1.5, y: 1.5, width: 13, height: 13), color: NSColor(srgbRed: 0.18, green: 0.42, blue: 0.82, alpha: 1))
    }

    static let saveAll = image { _ in
        drawFloppy(in: NSRect(x: 0.5, y: 0.5, width: 10.5, height: 10.5), color: NSColor(srgbRed: 0.18, green: 0.42, blue: 0.82, alpha: 1))
        drawFloppy(in: NSRect(x: 5, y: 5, width: 10.5, height: 10.5), color: NSColor(srgbRed: 0.18, green: 0.42, blue: 0.82, alpha: 1))
    }

    static let close = image { _ in
        let r = NSRect(x: 1.5, y: 1.5, width: 10, height: 13)
        drawPage(r)
        drawLines(in: r)
        drawCross(center: NSPoint(x: 11.5, y: 11.5), size: 2.8)
    }

    static let closeAll = image { _ in
        drawPage(NSRect(x: 4.5, y: 0.5, width: 9, height: 11.5))
        let r = NSRect(x: 1.5, y: 3.5, width: 9, height: 11.5)
        drawPage(r)
        drawLines(in: r)
        drawCross(center: NSPoint(x: 11.5, y: 11.5), size: 2.8)
    }

    static let print = symbol("printer.fill", [NSColor(white: 0.35, alpha: 1), NSColor(white: 0.85, alpha: 1)])
    static let cut = symbol("scissors", [NSColor(srgbRed: 0.2, green: 0.35, blue: 0.65, alpha: 1)])
    static let copy = symbol("doc.on.doc.fill", [NSColor(srgbRed: 0.3, green: 0.45, blue: 0.75, alpha: 1), NSColor(srgbRed: 0.75, green: 0.82, blue: 0.95, alpha: 1)])
    static let paste = symbol("doc.on.clipboard.fill", [NSColor(srgbRed: 0.55, green: 0.38, blue: 0.18, alpha: 1), NSColor(srgbRed: 0.93, green: 0.85, blue: 0.7, alpha: 1)])
    static let undo = symbol("arrow.uturn.backward", [NSColor(srgbRed: 0.15, green: 0.4, blue: 0.8, alpha: 1)], weight: .bold)
    static let redo = symbol("arrow.uturn.forward", [NSColor(srgbRed: 0.15, green: 0.4, blue: 0.8, alpha: 1)], weight: .bold)
    static let find = symbol("binoculars.fill", [NSColor(white: 0.2, alpha: 1)])
    static let replace = symbol("arrow.left.arrow.right.square.fill", [.white, NSColor(srgbRed: 0.2, green: 0.5, blue: 0.3, alpha: 1)])
    static let zoomIn = symbol("plus.magnifyingglass", [NSColor(srgbRed: 0.15, green: 0.4, blue: 0.75, alpha: 1)])
    static let zoomOut = symbol("minus.magnifyingglass", [NSColor(srgbRed: 0.15, green: 0.4, blue: 0.75, alpha: 1)])
    static let wordWrap = symbol("arrow.turn.down.left", [NSColor(srgbRed: 0.15, green: 0.4, blue: 0.75, alpha: 1)], weight: .semibold)
    static let showAll = symbol("paragraphsign", [NSColor(srgbRed: 0.15, green: 0.4, blue: 0.75, alpha: 1)], weight: .semibold)
    static let lineNumbers = symbol("list.number", [NSColor(srgbRed: 0.15, green: 0.4, blue: 0.75, alpha: 1)])
}
