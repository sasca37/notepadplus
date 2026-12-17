import AppKit
import EditorCore

/// 탭 하나 = 문서 하나. 텍스트 저장소, 편집 뷰, 줄 번호, 되돌리기 기록을 각자 가진다.
final class EditorDocument: NSObject, NSTextStorageDelegate {
    let id: UUID
    var fileURL: URL?
    var untitledName: String?
    var encoding: FileEncoding = .utf8
    var lineEnding: LineEnding = .lf
    var language: Language = Languages.plain {
        didSet {
            if oldValue != language { highlighter.schedule(delay: 0) }
        }
    }
    var languageIsManual = false

    var isDirty = false
    /// 마지막 세션 백업 이후 내용이 바뀌었는지
    var needsBackup = false
    /// 백업 파일이 디스크에 있는지
    var backupWritten = false
    var fileModificationDate: Date?
    var fileMissing = false
    /// 글자가 바뀔 때마다 증가 (문법 강조 결과가 최신인지 확인용)
    private(set) var editVersion = 0
    var pendingScrollCharIndex: Int?
    /// 아직 저장 안 한 문서에 붙여넣은 이미지를 두는 곳 (세션 폴더/images)
    var sessionImagesDirectory: URL?
    var smartHighlightRange: NSRange?

    let undoManager = UndoManager()
    let textStorage = NSTextStorage()
    let layoutManager = EditorLayoutManager()
    let textContainer: NSTextContainer
    let textView: EditorTextView
    let scrollView: NSScrollView
    let ruler: LineNumberRulerView
    let lineIndex = LineIndex()
    private(set) lazy var highlighter = SyntaxHighlighter(document: self)
    var onScroll: (() -> Void)?

    private var appliedFontKey = ""
    private var appliedWrap: Bool?

    init(id: UUID = UUID(), text: String) {
        self.id = id
        textContainer = NSTextContainer(size: NSSize(width: CGFloat.greatestFiniteMagnitude,
                                                     height: CGFloat.greatestFiniteMagnitude))
        layoutManager.allowsNonContiguousLayout = true
        textStorage.addLayoutManager(layoutManager)
        layoutManager.addTextContainer(textContainer)

        scrollView = NSScrollView(frame: NSRect(x: 0, y: 0, width: 800, height: 600))
        textView = EditorTextView(frame: NSRect(x: 0, y: 0, width: 800, height: 600), textContainer: textContainer)
        ruler = LineNumberRulerView(scrollView: scrollView)
        super.init()

        textStorage.delegate = self
        configureTextView()
        configureScrollView()
        textView.editorDocument = self
        ruler.document = self
        layoutManager.imageBaseURL = { [weak self] in self?.fileURL?.deletingLastPathComponent() }
        setText(text)
    }

    private func configureTextView() {
        let tv = textView
        tv.isRichText = false
        tv.importsGraphics = false
        tv.allowsImageEditing = false
        tv.allowsUndo = true
        tv.usesFindBar = false
        tv.usesFindPanel = false
        tv.isIncrementalSearchingEnabled = false
        tv.usesRuler = false
        tv.usesFontPanel = false
        tv.allowsDocumentBackgroundColorChange = false
        tv.isAutomaticQuoteSubstitutionEnabled = false
        tv.isAutomaticDashSubstitutionEnabled = false
        tv.isAutomaticTextReplacementEnabled = false
        tv.isAutomaticSpellingCorrectionEnabled = false
        tv.isContinuousSpellCheckingEnabled = false
        tv.isGrammarCheckingEnabled = false
        tv.isAutomaticLinkDetectionEnabled = false
        tv.isAutomaticDataDetectionEnabled = false
        tv.isAutomaticTextCompletionEnabled = false
        tv.smartInsertDeleteEnabled = false
        tv.displaysLinkToolTips = false
        tv.enabledTextCheckingTypes = 0
        if #available(macOS 14.0, *) {
            tv.inlinePredictionType = .no
        }
        if #available(macOS 15.0, *) {
            tv.writingToolsBehavior = .none
        }
        tv.drawsBackground = true
        tv.backgroundColor = Theme.editorBackground
        tv.insertionPointColor = Theme.caret
        tv.textColor = Theme.editorText
        tv.selectedTextAttributes = [.backgroundColor: Theme.selection]
        tv.textContainerInset = NSSize(width: 2, height: 4)
        tv.isVerticallyResizable = true
        tv.minSize = NSSize(width: 0, height: 0)
        tv.maxSize = NSSize(width: CGFloat.greatestFiniteMagnitude, height: CGFloat.greatestFiniteMagnitude)
        tv.autoresizingMask = [.width]
        textContainer.lineFragmentPadding = 6
    }

    private func configureScrollView() {
        let sv = scrollView
        sv.borderType = .noBorder
        sv.hasVerticalScroller = true
        sv.hasHorizontalScroller = true
        sv.autohidesScrollers = false
        sv.drawsBackground = true
        sv.backgroundColor = Theme.editorBackground
        sv.documentView = textView
        sv.hasVerticalRuler = true
        sv.verticalRulerView = ruler
        sv.rulersVisible = true
        sv.contentView.postsBoundsChangedNotifications = true
        NotificationCenter.default.addObserver(self, selector: #selector(clipViewDidScroll(_:)),
                                               name: NSView.boundsDidChangeNotification, object: sv.contentView)
    }

    deinit {
        NotificationCenter.default.removeObserver(self)
    }

    @objc private func clipViewDidScroll(_ note: Notification) {
        ruler.needsDisplay = true
        onScroll?()
    }

    // MARK: - 정보

    var nsString: NSString { textStorage.mutableString }
    var length: Int { textStorage.length }

    var displayName: String {
        fileURL?.lastPathComponent ?? untitledName ?? "new"
    }

    var toolTip: String {
        fileURL?.path ?? displayName
    }

    var fullRange: NSRange { NSRange(location: 0, length: textStorage.length) }

    /// 화면 맨 위에 보이는 글자 위치 (세션 복원용).
    var firstVisibleCharIndex: Int {
        let origin = textView.textContainerOrigin
        let point = NSPoint(x: 0, y: textView.visibleRect.minY - origin.y + 1)
        let gi = layoutManager.glyphIndex(for: point, in: textContainer)
        return layoutManager.characterIndexForGlyph(at: gi)
    }

    /// 화면에 보이는 글자 범위.
    var visibleCharacterRange: NSRange {
        let origin = textView.textContainerOrigin
        let rect = textView.visibleRect.offsetBy(dx: -origin.x, dy: -origin.y)
        let glyphs = layoutManager.glyphRange(forBoundingRect: rect, in: textContainer)
        return layoutManager.characterRange(forGlyphRange: glyphs, actualGlyphRange: nil)
    }

    // MARK: - 텍스트

    /// 내용 전체를 바꾼다 (파일 열기/다시 읽기). 되돌리기 기록은 지운다.
    func setText(_ text: String) {
        textView.commitComposition()
        textStorage.setAttributedString(NSAttributedString(string: text, attributes: textView.typingAttributes))
        lineIndex.rebuild(textStorage.mutableString)
        undoManager.removeAllActions()
        textView.setSelectedRange(NSRange(location: 0, length: 0))
        ruler.updateThickness()
        ruler.needsDisplay = true
        highlighter.schedule(delay: 0)
    }

    func textStorage(_ textStorage: NSTextStorage, didProcessEditing editedMask: NSTextStorageEditActions,
                     range editedRange: NSRange, changeInLength delta: Int) {
        guard editedMask.contains(.editedCharacters) else { return }
        lineIndex.update(textStorage.mutableString, editedRange: editedRange, changeInLength: delta)
        editVersion &+= 1
    }

    func select(_ range: NSRange, scrollToCenter: Bool = false) {
        let loc = min(range.location, length)
        let r = NSRange(location: loc, length: min(range.length, length - loc))
        textView.setSelectedRange(r)
        textView.scrollRangeToVisible(r)
    }

    /// 지정한 글자가 화면 맨 위에 오도록 스크롤.
    func scroll(toTopCharacter index: Int) {
        guard length > 0 else { return }
        let ci = min(max(0, index), length - 1)
        layoutManager.ensureLayout(forCharacterRange: NSRange(location: ci, length: 1))
        let gi = layoutManager.glyphIndexForCharacter(at: ci)
        let rect = layoutManager.lineFragmentRect(forGlyphAt: gi, effectiveRange: nil)
        textView.scroll(NSPoint(x: 0, y: rect.minY))
    }

    // MARK: - 설정 적용

    func apply(_ settings: Settings) {
        let font = settings.font
        let fontKey = "\(font.fontName)-\(font.pointSize)-\(settings.tabWidth)"
        textView.tabWidth = settings.tabWidth
        textView.insertSpaces = settings.insertSpaces
        textView.highlightCurrentLine = settings.highlightCurrentLine

        if fontKey != appliedFontKey {
            appliedFontKey = fontKey
            textView.commitComposition()
            let para = NSMutableParagraphStyle()
            para.tabStops = []
            let spaceWidth = (" " as NSString).size(withAttributes: [.font: font]).width
            para.defaultTabInterval = spaceWidth * CGFloat(settings.tabWidth)
            let attrs: [NSAttributedString.Key: Any] = [
                .font: font,
                .foregroundColor: Theme.editorText,
                .paragraphStyle: para,
            ]
            layoutManager.configure(font: font)
            textView.defaultParagraphStyle = para
            textView.typingAttributes = attrs
            if textStorage.length > 0 {
                textStorage.beginEditing()
                textStorage.setAttributes(attrs, range: fullRange)
                textStorage.endEditing()
            }
            textView.font = font
            ruler.setEditorFont(font)
            layoutManager.invalidateLayout(forCharacterRange: fullRange, actualCharacterRange: nil)
        }

        if layoutManager.showImages != settings.showImages {
            layoutManager.showImages = settings.showImages
            layoutManager.invalidateLayout(forCharacterRange: fullRange, actualCharacterRange: nil)
            textView.needsDisplay = true
        }
        if layoutManager.showInvisibles != settings.showWhitespace {
            layoutManager.showInvisibles = settings.showWhitespace
            layoutManager.invalidateDisplay(forCharacterRange: fullRange)
            textView.needsDisplay = true
        }

        scrollView.rulersVisible = settings.showLineNumbers
        applyWrap(settings.wordWrap)
        textView.needsDisplay = true
    }

    private func applyWrap(_ wrap: Bool) {
        guard appliedWrap != wrap else { return }
        appliedWrap = wrap
        let contentWidth = scrollView.contentSize.width
        if wrap {
            scrollView.hasHorizontalScroller = false
            textView.isHorizontallyResizable = false
            textView.autoresizingMask = [.width]
            textContainer.widthTracksTextView = true
            textView.setFrameSize(NSSize(width: contentWidth, height: textView.frame.height))
            textContainer.containerSize = NSSize(width: max(0, contentWidth - textView.textContainerInset.width * 2),
                                                 height: CGFloat.greatestFiniteMagnitude)
        } else {
            scrollView.hasHorizontalScroller = true
            textContainer.widthTracksTextView = false
            textContainer.containerSize = NSSize(width: CGFloat.greatestFiniteMagnitude, height: CGFloat.greatestFiniteMagnitude)
            textView.isHorizontallyResizable = true
            textView.autoresizingMask = [.width, .height]
        }
        layoutManager.invalidateLayout(forCharacterRange: fullRange, actualCharacterRange: nil)
        textView.sizeToFit()
    }
}

/// 문법 강조: 백그라운드에서 토큰을 계산하고, 화면용 임시 속성(temporary attribute)으로 색을 입힌다.
/// 텍스트 저장소 자체는 건드리지 않으므로 되돌리기 기록이나 한글 조합에 영향이 없다.
final class SyntaxHighlighter {
    static let maxLength = 2_000_000
    private static let queue = DispatchQueue(label: "notepadplus.highlight", qos: .userInitiated)

    private weak var document: EditorDocument?
    private var pending: DispatchWorkItem?
    private var generation = 0
    private var hasColors = false

    init(document: EditorDocument) {
        self.document = document
    }

    func schedule(delay: TimeInterval = 0.15) {
        pending?.cancel()
        let work = DispatchWorkItem { [weak self] in self?.run() }
        pending = work
        DispatchQueue.main.asyncAfter(deadline: .now() + delay, execute: work)
    }

    private func run() {
        guard let doc = document else { return }
        guard let tokenizer = doc.language.tokenizer, doc.length <= Self.maxLength else {
            clear()
            return
        }
        if doc.textView.hasMarkedText() {
            schedule()
            return
        }
        let snapshot = doc.nsString.copy() as! NSString
        let version = doc.editVersion
        generation += 1
        let gen = generation
        Self.queue.async { [weak self] in
            let tokens = tokenizer.tokens(in: snapshot)
            DispatchQueue.main.async {
                guard let self, gen == self.generation, let doc = self.document else { return }
                guard doc.editVersion == version else { return } // 그사이 바뀜 → 다음 예약 실행에서 처리
                if doc.textView.hasMarkedText() {
                    self.schedule()
                    return
                }
                self.apply(tokens, to: doc)
            }
        }
    }

    private func apply(_ tokens: [Token], to doc: EditorDocument) {
        let lm = doc.layoutManager
        lm.removeTemporaryAttribute(.foregroundColor, forCharacterRange: doc.fullRange)
        lm.removeTemporaryAttribute(EditorLayoutManager.boldKey, forCharacterRange: doc.fullRange)
        for token in tokens {
            lm.addTemporaryAttribute(.foregroundColor, value: Theme.color(for: token.kind), forCharacterRange: token.range)
            if Theme.boldKinds.contains(token.kind) {
                lm.addTemporaryAttribute(EditorLayoutManager.boldKey, value: true, forCharacterRange: token.range)
            }
        }
        hasColors = !tokens.isEmpty
    }

    private func clear() {
        guard hasColors, let doc = document else { return }
        doc.layoutManager.removeTemporaryAttribute(.foregroundColor, forCharacterRange: doc.fullRange)
        doc.layoutManager.removeTemporaryAttribute(EditorLayoutManager.boldKey, forCharacterRange: doc.fullRange)
        hasColors = false
    }
}
