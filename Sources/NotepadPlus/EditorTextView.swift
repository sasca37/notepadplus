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
        // 이미지 링크가 있는 줄은 마지막 줄 조각 아래에 이미지 높이만큼 빈칸을 둔다 (글자 영역 높이는 그대로).
        // 링크만 있는 줄에 커서가 없으면 글자 줄은 접고 이미지만 보인다.
        if let (image, para) = inlineImageAndParagraph(endingAt: glyphRange) {
            let textHeight = textLineHeight(forImageParagraph: para)
            let total = textHeight + image.size.height + 2 * Self.imageGap
            lineFragmentRect.pointee.size.height = total
            lineFragmentUsedRect.pointee.size.height = textHeight > 0 ? textHeight : total
            baselineOffset.pointee = min(fixedBaseline, total)
        }
        return true
    }

    // MARK: - 이미지 링크 글자 숨기기 (커서가 그 줄에 있을 때만 보임)

    /// 커서(선택)가 있는 문단. 이 문단의 이미지 링크는 글자로 보여 준다.
    private(set) var revealedParagraph: NSRange?

    /// 선택이 바뀌면 호출. 커서가 들어오고 나간 이미지 줄만 다시 그린다.
    func updateRevealedParagraph(selection: NSRange) {
        guard let storage = textStorage else { return }
        let s = storage.mutableString
        let sel = NSRange(location: min(selection.location, s.length), length: min(selection.length, s.length - min(selection.location, s.length)))
        let para = s.paragraphRange(for: sel)
        let old = revealedParagraph
        guard old != para else { return }
        revealedParagraph = para
        for r in [old, para].compactMap({ $0 }) {
            // 범위는 편집으로 어긋났을 수 있으니 항상 줄 단위로 다시 잡는다
            let loc = min(r.location, s.length)
            let full = s.paragraphRange(for: NSRange(location: loc, length: min(r.length, s.length - loc)))
            guard full.length > 0, s.range(of: "![", options: .literal, range: full).location != NSNotFound else { continue }
            invalidateGlyphs(forCharacterRange: full, changeInLength: 0, actualCharacterRange: nil)
            invalidateLayout(forCharacterRange: full, actualCharacterRange: nil)
            for view in textContainers.compactMap(\.textView) { view.needsDisplay = true }
        }
    }

    /// 글자가 바뀌면 바뀐 줄을 "커서가 있는 줄"로 본다. 편집 직후 선택이 옮겨질 때
    /// 이 줄과 새 커서 줄을 비교해서 다시 그리므로, 편집 전 범위가 남아 숨김이 어긋나는 일이 없다.
    override func processEditing(for textStorage: NSTextStorage, edited editMask: NSTextStorageEditActions,
                                 range newCharRange: NSRange, changeInLength delta: Int, invalidatedRange invalidatedCharRange: NSRange) {
        if editMask.contains(.editedCharacters) {
            let s = textStorage.mutableString
            let loc = min(newCharRange.location, s.length)
            revealedParagraph = s.paragraphRange(for: NSRange(location: loc, length: min(newCharRange.length, s.length - loc)))
        }
        super.processEditing(for: textStorage, edited: editMask, range: newCharRange,
                             changeInLength: delta, invalidatedRange: invalidatedCharRange)
    }

    private func isRevealed(_ para: NSRange) -> Bool {
        guard let r = revealedParagraph else { return false }
        return NSIntersectionRange(para, r).length > 0 || (r.length == 0 && r.location == para.location)
    }

    /// 화면에서 숨기는 링크 글자 범위
    func hiddenLinkRanges(inParagraph para: NSRange) -> [NSRange] {
        guard showImages, !isRevealed(para), para.length <= ImageLinks.maxScanLength, let storage = textStorage else { return [] }
        let s = storage.mutableString
        // 줄바꿈이 없는 마지막 줄은 이미지를 붙일 글자가 남지 않으므로 숨기지 않는다
        guard NSMaxRange(para) <= s.length, para.length > 0, s.character(at: NSMaxRange(para) - 1) == 10 else { return [] }
        return ImageLinks.links(in: s, range: para).map(\.range)
    }

    /// 이미지 줄의 글자 줄 높이: 링크 말고 다른 글자가 없고 커서도 없으면 0 (접음)
    func textLineHeight(forImageParagraph para: NSRange) -> CGFloat {
        guard let storage = textStorage else { return fixedLineHeight }
        let hidden = hiddenLinkRanges(inParagraph: para)
        guard !hidden.isEmpty else { return fixedLineHeight }
        let s = storage.mutableString
        var rest = s.substring(with: para) as NSString
        for r in hidden.reversed() {
            rest = rest.replacingCharacters(in: NSRange(location: r.location - para.location, length: r.length), with: "") as NSString
        }
        return (rest as String).trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? 0 : fixedLineHeight
    }

    func layoutManager(_ layoutManager: NSLayoutManager,
                       shouldGenerateGlyphs glyphs: UnsafePointer<CGGlyph>,
                       properties props: UnsafePointer<NSLayoutManager.GlyphProperty>,
                       characterIndexes charIndexes: UnsafePointer<Int>,
                       font aFont: NSFont,
                       forGlyphRange glyphRange: NSRange) -> Int {
        guard showImages, glyphRange.length > 0, let storage = textStorage else { return 0 }
        let s = storage.mutableString
        let first = charIndexes[0]
        let last = charIndexes[glyphRange.length - 1]
        guard first <= last, last < s.length else { return 0 }
        let span = s.paragraphRange(for: NSRange(location: first, length: last - first + 1))
        guard s.range(of: "![", options: .literal, range: span).location != NSNotFound else { return 0 }
        var hidden: [NSRange] = []
        s.enumerateSubstrings(in: span, options: [.byParagraphs, .substringNotRequired]) { _, _, enclosing, _ in
            hidden += self.hiddenLinkRanges(inParagraph: enclosing)
        }
        guard !hidden.isEmpty else { return 0 }
        var newProps = Array(UnsafeBufferPointer(start: props, count: glyphRange.length))
        var changed = false
        for i in 0..<glyphRange.length where hidden.contains(where: { NSLocationInRange(charIndexes[i], $0) }) {
            newProps[i] = .null
            changed = true
        }
        guard changed else { return 0 }
        newProps.withUnsafeBufferPointer { buffer in
            setGlyphs(glyphs, properties: buffer.baseAddress!, characterIndexes: charIndexes, font: aFont, forGlyphRange: glyphRange)
        }
        return glyphRange.length
    }

    // MARK: - 줄 아래 이미지 (텍스트 저장소는 그대로, 화면에만 그림)

    var showImages = true
    /// 상대 경로 이미지의 기준 폴더 (문서가 있는 폴더)
    var imageBaseURL: (() -> URL?)?
    static let imageGap: CGFloat = 6
    static let maxImageSize = NSSize(width: 900, height: 640)

    struct InlineImage {
        let path: String
        let url: URL?
        let image: NSImage?
        let size: NSSize
    }

    /// 이 줄(문단)의 첫 이미지 링크
    func inlineImage(forParagraph para: NSRange) -> InlineImage? {
        guard showImages, let storage = textStorage, para.length > 4, para.length <= ImageLinks.maxScanLength,
              let link = ImageLinks.links(in: storage.mutableString, range: para).first else { return nil }
        let url = ImageLinks.resolve(link.path, base: imageBaseURL?())
        let image = url.flatMap { ImageCache.shared.image(at: $0) }
        let size = image.map { displaySize($0.size) } ?? NSSize(width: 420, height: fixedLineHeight + 10)
        return InlineImage(path: link.path, url: url, image: image, size: size)
    }

    /// 문단의 마지막 줄 조각이면 그 문단의 이미지와 문단 범위
    private func inlineImageAndParagraph(endingAt glyphRange: NSRange) -> (InlineImage, NSRange)? {
        guard showImages, let storage = textStorage, glyphRange.length > 0 else { return nil }
        let s = storage.mutableString
        let chars = characterRange(forGlyphRange: glyphRange, actualGlyphRange: nil)
        let end = NSMaxRange(chars)
        guard chars.length > 0, end <= s.length, end == s.length || s.character(at: end - 1) == 10 else { return nil }
        let para = s.paragraphRange(for: NSRange(location: chars.location, length: 0))
        return inlineImage(forParagraph: para).map { ($0, para) }
    }

    private func displaySize(_ s: NSSize) -> NSSize {
        var maxWidth = Self.maxImageSize.width
        if let c = textContainers.first, c.size.width < 100_000 {
            maxWidth = min(maxWidth, max(80, c.size.width - 2 * c.lineFragmentPadding - 4))
        }
        let scale = min(1, maxWidth / max(1, s.width), Self.maxImageSize.height / max(1, s.height))
        return NSSize(width: max(1, floor(s.width * scale)), height: max(1, floor(s.height * scale)))
    }

    /// 줄 조각 안에서 이미지가 그려지는 위치 (텍스트 컨테이너 좌표)
    private func imageFrame(lineRect: NSRect, image: InlineImage, paragraph: NSRange) -> NSRect {
        let padding = textContainers.first?.lineFragmentPadding ?? 0
        let top = lineRect.minY + textLineHeight(forImageParagraph: paragraph) + Self.imageGap
        return NSRect(x: lineRect.minX + padding, y: top,
                      width: image.size.width, height: image.size.height)
    }

    private func drawInlineImages(forGlyphRange glyphs: NSRange, at origin: NSPoint) {
        guard let storage = textStorage else { return }
        let s = storage.mutableString
        enumerateLineFragments(forGlyphRange: glyphs) { rect, _, _, glyphRange, _ in
            guard let (image, para) = self.inlineImageAndParagraph(endingAt: glyphRange) else { return }
            _ = s
            let frame = self.imageFrame(lineRect: rect, image: image, paragraph: para).offsetBy(dx: origin.x, dy: origin.y)
            if let img = image.image {
                img.draw(in: frame, from: .zero, operation: .sourceOver, fraction: 1, respectFlipped: true,
                         hints: [.interpolation: NSImageInterpolation.high.rawValue])
                Theme.chromeBorder.setStroke()
                NSBezierPath(rect: frame.insetBy(dx: -0.5, dy: -0.5)).stroke()
            } else {
                Theme.chrome.setFill()
                NSBezierPath(roundedRect: frame, xRadius: 3, yRadius: 3).fill()
                let text = "이미지를 찾을 수 없음: \(image.path)" as NSString
                let attrs: [NSAttributedString.Key: Any] = [.font: NSFont.systemFont(ofSize: 11.5), .foregroundColor: NSColor.secondaryLabelColor]
                let h = text.size(withAttributes: attrs).height
                text.draw(with: NSRect(x: frame.minX + 8, y: frame.midY - h / 2, width: frame.width - 16, height: h),
                          options: [.usesLineFragmentOrigin, .truncatesLastVisibleLine], attributes: attrs)
            }
        }
    }

    /// 텍스트 컨테이너 좌표의 점이 줄 아래 이미지 위면 그 이미지
    func inlineImage(at point: NSPoint) -> InlineImage? {
        guard showImages, let container = textContainers.first, let storage = textStorage, storage.length > 0 else { return nil }
        let gi = glyphIndex(for: point, in: container)
        var glyphRange = NSRange(location: 0, length: 0)
        let rect = lineFragmentRect(forGlyphAt: gi, effectiveRange: &glyphRange)
        guard rect.contains(point), let (image, para) = inlineImageAndParagraph(endingAt: glyphRange),
              imageFrame(lineRect: rect, image: image, paragraph: para).contains(point) else { return nil }
        return image
    }

    /// 텍스트 컨테이너 좌표의 점이 이미지 위면 그 이미지 링크 줄의 범위 (클릭하면 커서를 그 줄로)
    func inlineImageParagraph(at point: NSPoint) -> NSRange? {
        guard inlineImage(at: point) != nil, let container = textContainers.first else { return nil }
        let gi = glyphIndex(for: point, in: container)
        var glyphRange = NSRange(location: 0, length: 0)
        _ = lineFragmentRect(forGlyphAt: gi, effectiveRange: &glyphRange)
        return inlineImageAndParagraph(endingAt: glyphRange)?.1
    }

    /// 이미지 링크가 있는 줄들의 레이아웃을 다시 계산 (설정 변경, 문서 위치 변경 시)
    func invalidateInlineImages() {
        guard let storage = textStorage else { return }
        let s = storage.mutableString
        for link in ImageLinks.links(in: s) {
            invalidateLayout(forCharacterRange: s.paragraphRange(for: link.range), actualCharacterRange: nil)
        }
        for view in textContainers.compactMap(\.textView) { view.needsDisplay = true }
    }

    /// 문법 강조의 "굵게" 표시. 글꼴을 바꾸면 텍스트 저장소를 고쳐야 해서(한글 조합·되돌리기에 영향),
    /// 화면용 임시 속성으로 표시만 해 두고 그릴 때 살짝 옆으로 한 번 더 그린다.
    static let boldKey = NSAttributedString.Key("NotepadPlusBold")
    /// "모두 표시"(빨강)와 같은 단어 강조(초록). 서로 지우지 않도록 별도 키로 두고 직접 그린다.
    static let markKey = NSAttributedString.Key("NotepadPlusMark")
    static let smartKey = NSAttributedString.Key("NotepadPlusSmart")

    override func drawBackground(forGlyphRange glyphsToShow: NSRange, at origin: NSPoint) {
        super.drawBackground(forGlyphRange: glyphsToShow, at: origin)
        if showImages { drawInlineImages(forGlyphRange: glyphsToShow, at: origin) }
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
            // 글자 영역만 (이미지가 붙은 줄은 아래 이미지 영역까지 칠하지 않는다)
            let r1 = lm.lineFragmentUsedRect(forGlyphAt: first, effectiveRange: nil, withoutAdditionalLayout: true)
            let r2 = lm.lineFragmentUsedRect(forGlyphAt: last, effectiveRange: nil, withoutAdditionalLayout: true)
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
        revealImageLinkAtSelection()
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

    // MARK: - 이미지 붙여넣기

    enum PastedImage {
        case data(Data, ext: String)
        case file(URL)
    }

    override var readablePasteboardTypes: [NSPasteboard.PasteboardType] {
        super.readablePasteboardTypes + [.png, .tiff, .fileURL]
    }

    /// 클립보드(또는 끌어다 놓은 것)에 이미지가 있으면 꺼낸다. 글자가 같이 있으면 글자를 우선한다 (파일 복사는 예외).
    static func images(from pboard: NSPasteboard) -> [PastedImage]? {
        let allFiles = pboard.readObjects(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true]) as? [URL] ?? []
        if !allFiles.isEmpty {
            let images = allFiles.filter(Self.isImageFile)
            return images.count == allFiles.count ? images.map { .file($0) } : nil
        }
        guard pboard.string(forType: .string) == nil else { return nil }
        if let png = pboard.data(forType: .png) { return [.data(png, ext: "png")] }
        if let tiff = pboard.data(forType: .tiff), let png = Self.pngData(fromTIFF: tiff) { return [.data(png, ext: "png")] }
        return nil
    }

    static func isImageFile(_ url: URL) -> Bool {
        ["png", "jpg", "jpeg", "gif", "bmp", "tif", "tiff", "heic", "webp"].contains(url.pathExtension.lowercased())
    }

    /// 화면 캡처 등은 TIFF로 들어온다. 레티나 해상도 정보(크기)를 살려서 PNG로 바꾼다.
    static func pngData(fromTIFF tiff: Data) -> Data? {
        guard let rep = NSBitmapImageRep(data: tiff) else { return nil }
        if let image = NSImage(data: tiff) { rep.size = image.size }
        return rep.representation(using: .png, properties: [:])
    }

    /// 이미지 파일을 저장하고 그 자리에 `![](images/…)` 줄을 넣는다 (되돌리기 한 번으로 링크 제거).
    @discardableResult
    func insertImages(_ images: [PastedImage], at location: Int? = nil) -> Bool {
        guard let doc = editorDocument else { return false }
        var paths: [String] = []
        for image in images {
            do {
                paths.append(try doc.saveImage(image))
            } catch {
                let alert = NSAlert()
                alert.messageText = "이미지를 저장할 수 없습니다."
                alert.informativeText = error.localizedDescription
                alert.runModal()
                return false
            }
        }
        guard !paths.isEmpty else { return false }
        let s = nsString
        let range = location.map { NSRange(location: min($0, s.length), length: 0) } ?? selectedRange()
        var text = paths.map { ImageLinks.markdown(path: $0) }.joined(separator: "\n")
        let lineStart = s.lineRange(for: NSRange(location: range.location, length: 0)).location
        if range.location > lineStart { text = "\n" + text }
        let end = NSMaxRange(range)
        let nextIsNewline = end < s.length && s.character(at: end) == 10
        if !nextIsNewline { text += "\n" }
        let caret = range.location + (text as NSString).length + (nextIsNewline ? 1 : 0)
        return apply(TextEdit(range: range, replacement: text, selection: NSRange(location: caret, length: 0)),
                     actionName: images.count > 1 ? "이미지 \(images.count)개 붙여넣기" : "이미지 붙여넣기")
    }

    /// 여러 군데를 한 번에 고치고 되돌리기 한 번으로 돌아가게 한다 (뒤에서부터 적용).
    func apply(replacements: [ImageLinks.Replacement], actionName: String) {
        guard !replacements.isEmpty, let storage = textStorage else { return }
        commitComposition()
        breakUndoCoalescing()
        let sel = selectedRange()
        undoManager?.beginUndoGrouping()
        for r in replacements.sorted(by: { $0.range.location > $1.range.location }) {
            guard shouldChangeText(in: r.range, replacementString: r.text) else { continue }
            storage.replaceCharacters(in: r.range, with: NSAttributedString(string: r.text, attributes: typingAttributes))
            didChangeText()
        }
        undoManager?.endUndoGrouping()
        undoManager?.setActionName(actionName)
        setSelectedRange(NSRange(location: min(sel.location, storage.length), length: 0))
    }

    /// 커서가 있는 줄의 이미지 링크만 글자로 보이게 한다.
    /// 편집 처리 도중(텍스트 저장소 수정 중)에는 레이아웃을 건드리지 않고 다음 차례로 미룬다.
    private func revealImageLinkAtSelection() {
        guard let lm = layoutManager as? EditorLayoutManager, let storage = textStorage else { return }
        if storage.editedMask.isEmpty {
            lm.updateRevealedParagraph(selection: selectedRange())
        } else {
            DispatchQueue.main.async { [weak self] in
                guard let self else { return }
                lm.updateRevealedParagraph(selection: self.selectedRange())
            }
        }
    }

    private var lastClickedImage: URL?

    // 이미지를 클릭하면 커서가 그 링크 줄로 가서 경로가 보이고, 더블클릭하면 미리보기 앱으로 연다
    override func mouseDown(with event: NSEvent) {
        if let lm = layoutManager as? EditorLayoutManager {
            var p = convert(event.locationInWindow, from: nil)
            p.x -= textContainerOrigin.x
            p.y -= textContainerOrigin.y
            if event.clickCount == 1, let image = lm.inlineImage(at: p), let para = lm.inlineImageParagraph(at: p) {
                lastClickedImage = image.url
                var end = NSMaxRange(para)
                if end > para.location, nsString.character(at: end - 1) == 10 { end -= 1 }
                window?.makeFirstResponder(self)
                setSelectedRange(NSRange(location: end, length: 0))
                return
            }
            // 첫 클릭으로 경로 줄이 나타나 이미지가 아래로 밀려도 더블클릭은 그 이미지를 연다
            if event.clickCount == 2, let url = lastClickedImage ?? lm.inlineImage(at: p)?.url {
                lastClickedImage = nil
                if FileManager.default.fileExists(atPath: url.path) {
                    NSWorkspace.shared.open(url)
                } else {
                    NSSound.beep()
                }
                return
            }
        }
        lastClickedImage = nil
        super.mouseDown(with: event)
    }

    // 이미지가 붙은 줄에서도 커서는 글자 높이만큼만
    override func drawInsertionPoint(in rect: NSRect, color: NSColor, turnedOn flag: Bool) {
        var r = rect
        if let lm = layoutManager as? EditorLayoutManager, lm.fixedLineHeight > 0, r.height > lm.fixedLineHeight + 1 {
            r.size.height = lm.fixedLineHeight
        }
        super.drawInsertionPoint(in: r, color: color, turnedOn: flag)
    }

    // MARK: - 붙여넣기: 윈도우 줄바꿈(\r\n)을 \n으로

    override func readSelection(from pboard: NSPasteboard, type: NSPasteboard.PasteboardType) -> Bool {
        if let images = Self.images(from: pboard) {
            return insertImages(images)
        }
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
            // 이미지 파일은 놓은 자리에 넣고, 나머지 파일은 탭으로 연다
            if urls.allSatisfy(Self.isImageFile) {
                let point = convert(sender.draggingLocation, from: nil)
                return insertImages(urls.map { .file($0) }, at: characterIndexForInsertion(at: point))
            }
            onOpenFiles?(urls)
            return true
        }
        return super.performDragOperation(sender)
    }
}
