import AppKit
import EditorCore

/// 줄 높이를 일정하게 맞추고(한글/영문 섞여도 들쭉날쭉하지 않게) 공백 문자를 그려 주는 레이아웃 매니저.
final class EditorLayoutManager: NSLayoutManager, NSLayoutManagerDelegate {
    var showInvisibles = false
    private(set) var fixedLineHeight: CGFloat = 0
    private(set) var fixedBaseline: CGFloat = 0
    private var invisibleAttributes: [NSAttributedString.Key: Any] = [:]
    private var invisibleAscender: CGFloat = 0

    override init() {
        super.init()
        delegate = self
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) is not supported")
    }

    func configure(font: NSFont) {
        let korean = NSFont(name: "AppleSDGothicNeo-Regular", size: font.pointSize) ?? font
        let ascent = max(font.ascender, korean.ascender)
        let descent = max(-font.descender, -korean.descender)
        let natural = ascent + descent
        fixedLineHeight = ceil(natural + font.pointSize * 0.3)
        fixedBaseline = round((fixedLineHeight - natural) / 2 + ascent)
        invisibleAttributes = [.font: font, .foregroundColor: Theme.invisible]
        invisibleAscender = font.ascender
    }

    func layoutManager(_ layoutManager: NSLayoutManager,
                       shouldSetLineFragmentRect lineFragmentRect: UnsafeMutablePointer<NSRect>,
                       lineFragmentUsedRect: UnsafeMutablePointer<NSRect>,
                       baselineOffset: UnsafeMutablePointer<CGFloat>,
                       in textContainer: NSTextContainer,
                       forGlyphRange glyphRange: NSRange) -> Bool {
        guard fixedLineHeight > 0 else { return false }
        lineFragmentRect.pointee.size.height = fixedLineHeight
        lineFragmentUsedRect.pointee.size.height = fixedLineHeight
        baselineOffset.pointee = fixedBaseline
        return true
    }

    /// 문법 강조의 "굵게" 표시. 글꼴을 바꾸면 텍스트 저장소를 고쳐야 해서(한글 조합·되돌리기에 영향),
    /// 화면용 임시 속성으로 표시만 해 두고 그릴 때 살짝 옆으로 한 번 더 그린다.
    static let boldKey = NSAttributedString.Key("NotepadPlusBold")
    /// "모두 표시"(빨강)와 같은 단어 강조(초록). 서로 지우지 않도록 별도 키로 두고 직접 그린다.
    static let markKey = NSAttributedString.Key("NotepadPlusMark")
    static let smartKey = NSAttributedString.Key("NotepadPlusSmart")

    override func drawBackground(forGlyphRange glyphsToShow: NSRange, at origin: NSPoint) {
        super.drawBackground(forGlyphRange: glyphsToShow, at: origin)
        guard let container = textContainers.first else { return }
        let chars = characterRange(forGlyphRange: glyphsToShow, actualGlyphRange: nil)
        for (key, color) in [(Self.markKey, Theme.markHighlight), (Self.smartKey, Theme.smartHighlight)] {
            var i = chars.location
            while i < NSMaxRange(chars) {
                var effective = NSRange(location: 0, length: 0)
                let value = temporaryAttribute(key, atCharacterIndex: i, longestEffectiveRange: &effective, in: chars)
                let run = NSIntersectionRange(effective, chars)
                if value != nil, run.length > 0 {
                    let glyphs = glyphRange(forCharacterRange: run, actualCharacterRange: nil)
                    color.setFill()
                    enumerateEnclosingRects(forGlyphRange: glyphs, withinSelectedGlyphRange: NSRange(location: NSNotFound, length: 0),
                                            in: container) { rect, _ in
                        rect.offsetBy(dx: origin.x, dy: origin.y).fill(using: .sourceOver)
                    }
                }
                i = max(NSMaxRange(run), i + 1)
            }
        }
    }

    override func drawGlyphs(forGlyphRange glyphsToShow: NSRange, at origin: NSPoint) {
        super.drawGlyphs(forGlyphRange: glyphsToShow, at: origin)
        let chars = characterRange(forGlyphRange: glyphsToShow, actualGlyphRange: nil)
        var i = chars.location
        while i < NSMaxRange(chars) {
            var effective = NSRange(location: 0, length: 0)
            let bold = temporaryAttribute(Self.boldKey, atCharacterIndex: i, longestEffectiveRange: &effective, in: chars)
            let run = NSIntersectionRange(effective, chars)
            if bold != nil, run.length > 0 {
                let glyphs = glyphRange(forCharacterRange: run, actualCharacterRange: nil)
                super.drawGlyphs(forGlyphRange: glyphs, at: NSPoint(x: origin.x + 0.6, y: origin.y))
            }
            i = max(NSMaxRange(run), i + 1)
        }
        guard showInvisibles, let storage = textStorage else { return }
        let s = storage.mutableString
        for i in chars.location..<NSMaxRange(chars) {
            let symbol: String
            switch s.character(at: i) {
            case 32: symbol = "·"
            case 9: symbol = "→"
            case 10: symbol = "¬"
            case 0x3000: symbol = "□"
            default: continue
            }
            let gi = glyphIndexForCharacter(at: i)
            let lineRect = lineFragmentRect(forGlyphAt: gi, effectiveRange: nil, withoutAdditionalLayout: true)
            let loc = location(forGlyphAt: gi)
            let point = NSPoint(x: origin.x + lineRect.minX + loc.x,
                                y: origin.y + lineRect.minY + fixedBaseline - invisibleAscender)
            (symbol as NSString).draw(at: point, withAttributes: invisibleAttributes)
        }
    }
}

/// 편집 영역. 한글 입력(IME)은 NSTextView 기본 동작을 그대로 쓰고, 그 위에 편집기 기능만 덧붙인다.
/// keyDown을 가로채지 않고 insertNewline/insertTab 같은 명령 메서드만 재정의해서 조합 중인 글자를 건드리지 않는다.
final class EditorTextView: NSTextView {
    weak var editorDocument: EditorDocument?
    var highlightCurrentLine = true { didSet { needsDisplay = true } }
    var tabWidth = 4
    var insertSpaces = false
    var onOpenFiles: (([URL]) -> Void)?
    private var lastHighlightedLine = -1

    var nsString: NSString { textStorage?.mutableString ?? "" }

    /// 조합 중인 한글이 있으면 확정한다 (메뉴 명령 실행 전에 호출).
    func commitComposition() {
        guard hasMarkedText() else { return }
        unmarkText()
        inputContext?.discardMarkedText()
    }

    /// 되돌리기가 되는 한 번의 편집.
    @discardableResult
    func apply(_ edit: TextEdit, actionName: String) -> Bool {
        guard let storage = textStorage else { return false }
        commitComposition()
        breakUndoCoalescing()
        guard shouldChangeText(in: edit.range, replacementString: edit.replacement) else { return false }
        storage.beginEditing()
        storage.replaceCharacters(in: edit.range, with: NSAttributedString(string: edit.replacement, attributes: typingAttributes))
        storage.endEditing()
        didChangeText()
        undoManager?.setActionName(actionName)
        let loc = min(edit.selection.location, storage.length)
        let sel = NSRange(location: loc, length: min(edit.selection.length, storage.length - loc))
        setSelectedRange(sel)
        scrollRangeToVisible(sel)
        return true
    }

    // MARK: - 현재 줄 강조

    override func drawBackground(in rect: NSRect) {
        super.drawBackground(in: rect)
        guard highlightCurrentLine, let lineRect = currentLineRect() else { return }
        Theme.currentLine.setFill()
        lineRect.intersection(rect).fill()
    }

    private func currentLineRect() -> NSRect? {
        guard let lm = layoutManager, let storage = textStorage, let doc = editorDocument else { return nil }
        let sel = selectedRange()
        guard sel.length == 0 else { return nil }
        let len = storage.length
        var rect: NSRect
        if len == 0 || (sel.location >= len && nsString.character(at: len - 1) == 10) {
            rect = lm.extraLineFragmentRect
        } else {
            let line = doc.lineIndex.lineNumber(at: sel.location)
            var para = doc.lineIndex.range(ofLine: line, length: len)
            if para.length > 1, nsString.character(at: NSMaxRange(para) - 1) == 10 { para.length -= 1 }
            let first = lm.glyphIndexForCharacter(at: min(para.location, len - 1))
            let last = lm.glyphIndexForCharacter(at: min(max(para.location, NSMaxRange(para) - 1), len - 1))
            let r1 = lm.lineFragmentRect(forGlyphAt: first, effectiveRange: nil, withoutAdditionalLayout: true)
            let r2 = lm.lineFragmentRect(forGlyphAt: last, effectiveRange: nil, withoutAdditionalLayout: true)
            rect = r1.union(r2)
        }
        guard rect.height > 0 else { return nil }
        rect.origin.y += textContainerOrigin.y
        rect.origin.x = 0
        rect.size.width = bounds.width
        return rect
    }

    override func setSelectedRanges(_ ranges: [NSValue], affinity: NSSelectionAffinity, stillSelecting stillSelectingFlag: Bool) {
        super.setSelectedRanges(ranges, affinity: affinity, stillSelecting: stillSelectingFlag)
        guard highlightCurrentLine, let doc = editorDocument else { return }
        let sel = selectedRange()
        let line = sel.length == 0 ? doc.lineIndex.lineNumber(at: sel.location) : -2
        if line != lastHighlightedLine {
            lastHighlightedLine = line
            setNeedsDisplay(visibleRect, avoidAdditionalLayout: true)
        }
    }

    // MARK: - 자동 들여쓰기, 탭

    override func insertNewline(_ sender: Any?) {
        guard !hasMarkedText(), selectedRanges.count == 1 else {
            super.insertNewline(sender)
            return
        }
        let s = nsString
        let sel = selectedRange()
        let lineStart = s.lineRange(for: NSRange(location: sel.location, length: 0)).location
        var i = lineStart
        while i < sel.location {
            let c = s.character(at: i)
            guard c == 32 || c == 9 else { break }
            i += 1
        }
        let indent = s.substring(with: NSRange(location: lineStart, length: i - lineStart))
        insertText("\n" + indent, replacementRange: sel)
    }

    private var indentUnit: String {
        insertSpaces ? String(repeating: " ", count: tabWidth) : "\t"
    }

    override func insertTab(_ sender: Any?) {
        guard !hasMarkedText(), selectedRanges.count == 1 else {
            super.insertTab(sender)
            return
        }
        let s = nsString
        let sel = selectedRange()
        if TextOperations.spansMultipleLines(s, sel) {
            apply(TextOperations.indent(s, sel, unit: indentUnit), actionName: "들여쓰기")
            return
        }
        if insertSpaces {
            let lineStart = s.lineRange(for: NSRange(location: sel.location, length: 0)).location
            let col = TextOperations.visualColumn(s, at: sel.location, lineStart: lineStart, tabWidth: tabWidth)
            insertText(String(repeating: " ", count: tabWidth - col % tabWidth), replacementRange: sel)
        } else {
            super.insertTab(sender)
        }
    }

    override func insertBacktab(_ sender: Any?) {
        guard !hasMarkedText() else { return }
        if let edit = TextOperations.outdent(nsString, selectedRange(), tabWidth: tabWidth) {
            apply(edit, actionName: "내어쓰기")
        }
    }

    // MARK: - 붙여넣기: 윈도우 줄바꿈(\r\n)을 \n으로

    override func readSelection(from pboard: NSPasteboard, type: NSPasteboard.PasteboardType) -> Bool {
        if type == .string, let str = pboard.string(forType: .string), str.utf8.contains(13) {
            let normalized = LineEnding.normalize(str)
            let range = rangeForUserTextChange
            guard range.location != NSNotFound,
                  shouldChangeText(in: range, replacementString: normalized),
                  let storage = textStorage else { return false }
            storage.replaceCharacters(in: range, with: NSAttributedString(string: normalized, attributes: typingAttributes))
            didChangeText()
            setSelectedRange(NSRange(location: range.location + (normalized as NSString).length, length: 0))
            return true
        }
        return super.readSelection(from: pboard, type: type)
    }

    // MARK: - 파일 끌어다 놓기 → 열기

    override var acceptableDragTypes: [NSPasteboard.PasteboardType] {
        super.acceptableDragTypes + [.fileURL]
    }

    private func droppedFileURLs(_ info: NSDraggingInfo) -> [URL]? {
        guard info.draggingSource == nil else { return nil }
        let urls = info.draggingPasteboard.readObjects(forClasses: [NSURL.self],
                                                        options: [.urlReadingFileURLsOnly: true]) as? [URL]
        return urls?.isEmpty == false ? urls : nil
    }

    override func draggingEntered(_ sender: NSDraggingInfo) -> NSDragOperation {
        droppedFileURLs(sender) != nil ? .copy : super.draggingEntered(sender)
    }

    override func draggingUpdated(_ sender: NSDraggingInfo) -> NSDragOperation {
        droppedFileURLs(sender) != nil ? .copy : super.draggingUpdated(sender)
    }

    override func performDragOperation(_ sender: NSDraggingInfo) -> Bool {
        if let urls = droppedFileURLs(sender) {
            onOpenFiles?(urls)
            return true
        }
        return super.performDragOperation(sender)
    }
}
