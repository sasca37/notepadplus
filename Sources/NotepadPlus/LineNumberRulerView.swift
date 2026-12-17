import AppKit
import EditorCore

/// 왼쪽 줄 번호 영역. 클릭/드래그하면 줄 단위로 선택한다.
final class LineNumberRulerView: NSRulerView {
    weak var document: EditorDocument?
    private var labelFont = NSFont.monospacedDigitSystemFont(ofSize: 11, weight: .regular)
    private var digitWidth: CGFloat = 7
    private var dragAnchorLine: Int?

    init(scrollView: NSScrollView) {
        super.init(scrollView: scrollView, orientation: .verticalRuler)
        reservedThicknessForMarkers = 0
        reservedThicknessForAccessoryView = 0
        ruleThickness = 40
    }

    required init(coder: NSCoder) {
        fatalError("init(coder:) is not supported")
    }

    override var isFlipped: Bool { true }

    func setEditorFont(_ font: NSFont) {
        labelFont = NSFontManager.shared.convert(font, toSize: max(9, font.pointSize - 1))
        digitWidth = ("8" as NSString).size(withAttributes: [.font: labelFont]).width
        updateThickness(force: true)
        needsDisplay = true
    }

    func updateThickness(force: Bool = false) {
        let lines = document?.lineIndex.lineCount ?? 1
        let digits = max(3, String(lines).count)
        let width = ceil(digitWidth * CGFloat(digits) + 16)
        if force || abs(ruleThickness - width) > 0.5 {
            ruleThickness = width
        }
    }

    override func draw(_ dirtyRect: NSRect) {
        Theme.gutterBackground.setFill()
        dirtyRect.fill()
        // 줄 번호 여백과 본문 사이의 흰 띠 (Notepad++의 접기 여백 자리)
        Theme.editorBackground.setFill()
        NSRect(x: bounds.maxX - 4, y: dirtyRect.minY, width: 4, height: dirtyRect.height).fill()
        drawHashMarksAndLabels(in: dirtyRect)
    }

    override func drawHashMarksAndLabels(in rect: NSRect) {
        guard let doc = document, let lm = doc.textView.layoutManager, let tc = doc.textView.textContainer else { return }
        let tv = doc.textView
        let origin = tv.textContainerOrigin
        let visible = tv.visibleRect
        let glyphRange = lm.glyphRange(forBoundingRect: visible.offsetBy(dx: -origin.x, dy: -origin.y), in: tc)
        let charRange = lm.characterRange(forGlyphRange: glyphRange, actualGlyphRange: nil)
        let length = doc.length
        let index = doc.lineIndex
        let sel = tv.selectedRange()
        let caretLine = index.lineNumber(at: sel.location)

        let normal: [NSAttributedString.Key: Any] = [.font: labelFont, .foregroundColor: Theme.gutterText]
        let current: [NSAttributedString.Key: Any] = [.font: labelFont, .foregroundColor: Theme.gutterCurrentText]
        let labelHeight = labelFont.ascender - labelFont.descender
        let rightEdge = bounds.maxX - 8

        var line = index.lineNumber(at: charRange.location)
        let lastChar = NSMaxRange(charRange)
        while line < index.lineCount {
            let start = index.starts[line]
            if start > lastChar { break }
            var fragment: NSRect
            if start >= length {
                fragment = lm.extraLineFragmentRect
                if fragment.height == 0 { break }
            } else {
                let gi = lm.glyphIndexForCharacter(at: start)
                if lm.propertyForGlyph(at: gi) == .null {
                    // 경로가 숨겨진 이미지 줄: 글자가 없으니 이미지가 있는 줄 끝 조각 위치에 번호를 쓴다
                    let lineEnd = (line + 1 < index.lineCount ? index.starts[line + 1] : length) - 1
                    fragment = lm.lineFragmentRect(forGlyphAt: lm.glyphIndexForCharacter(at: max(start, lineEnd)), effectiveRange: nil)
                } else {
                    fragment = lm.lineFragmentRect(forGlyphAt: gi, effectiveRange: nil)
                }
            }
            let y = convert(NSPoint(x: 0, y: fragment.minY + origin.y), from: tv).y
            if y > rect.maxY { break }
            let label = "\(line + 1)" as NSString
            let attrs = line == caretLine ? current : normal
            let width = label.size(withAttributes: attrs).width
            // 이미지가 붙은 줄은 조각이 길쭉하므로 글자 줄 높이 기준으로 가운데
            let fixed = doc.layoutManager.fixedLineHeight
            let textHeight = fixed > 0 ? min(fragment.height, fixed) : fragment.height
            label.draw(at: NSPoint(x: rightEdge - width, y: y + (textHeight - labelHeight) / 2), withAttributes: attrs)
            line += 1
        }
    }

    // MARK: - 줄 선택

    private func line(at event: NSEvent) -> Int? {
        guard let doc = document else { return nil }
        let tv = doc.textView
        let p = tv.convert(event.locationInWindow, from: nil)
        let idx = tv.characterIndexForInsertion(at: NSPoint(x: tv.textContainerOrigin.x + 1, y: p.y))
        return doc.lineIndex.lineNumber(at: min(idx, doc.length))
    }

    private func selectLines(_ a: Int, _ b: Int) {
        guard let doc = document else { return }
        let first = doc.lineIndex.range(ofLine: min(a, b), length: doc.length)
        let last = doc.lineIndex.range(ofLine: max(a, b), length: doc.length)
        doc.textView.setSelectedRange(NSRange(location: first.location, length: NSMaxRange(last) - first.location))
    }

    override func mouseDown(with event: NSEvent) {
        guard let doc = document, let line = line(at: event) else { return }
        doc.textView.commitComposition()
        window?.makeFirstResponder(doc.textView)
        if event.modifierFlags.contains(.shift) {
            let anchor = doc.lineIndex.lineNumber(at: doc.textView.selectedRange().location)
            dragAnchorLine = anchor
            selectLines(anchor, line)
        } else {
            dragAnchorLine = line
            selectLines(line, line)
        }
    }

    override func mouseDragged(with event: NSEvent) {
        guard let anchor = dragAnchorLine, let line = line(at: event) else { return }
        selectLines(anchor, line)
        document?.textView.autoscroll(with: event)
    }

    override func mouseUp(with event: NSEvent) {
        dragAnchorLine = nil
    }
}
