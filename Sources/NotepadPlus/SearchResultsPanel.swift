import AppKit
import EditorCore

/// 검색 결과 한 줄 → 문서의 위치.
struct SearchHit {
    let documentID: UUID
    let range: NSRange
}

/// 한 문서에서 찾은 줄들.
struct SearchResultGroup {
    let documentID: UUID
    let title: String
    let lines: [(line: Int, text: String, matchesInLine: [NSRange], first: NSRange)]
    var hitCount: Int { lines.reduce(0) { $0 + $1.matchesInLine.count } }
}

/// Notepad++의 "검색 결과" 창. 편집 영역 아래에 붙고, 줄을 더블클릭하면 그 위치로 이동한다.
final class SearchResultsPanel: NSView {
    static let defaultHeight: CGFloat = 190

    var onOpen: ((SearchHit) -> Void)?
    var onClose: (() -> Void)?

    private let header = NSView()
    private let titleLabel = NSTextField(labelWithString: "검색 결과")
    private let closeButton = NSButton(title: "✕", target: nil, action: nil)
    private let scrollView = NSScrollView()
    private let textView = ResultsTextView()
    var resultText: String { textView.string }
    private var lineHits: [(range: NSRange, hit: SearchHit)] = []

    override init(frame: NSRect) {
        super.init(frame: frame)
        titleLabel.font = NSFont.systemFont(ofSize: 11.5)
        closeButton.isBordered = false
        closeButton.font = NSFont.systemFont(ofSize: 11)
        closeButton.target = self
        closeButton.action = #selector(close(_:))
        closeButton.toolTip = "검색 결과 창 닫기"

        textView.isEditable = false
        textView.isSelectable = true
        textView.isRichText = true
        textView.drawsBackground = true
        textView.backgroundColor = Theme.editorBackground
        textView.textContainerInset = NSSize(width: 2, height: 2)
        textView.isVerticallyResizable = true
        textView.isHorizontallyResizable = true
        textView.autoresizingMask = [.width]
        textView.textContainer?.widthTracksTextView = false
        textView.textContainer?.containerSize = NSSize(width: CGFloat.greatestFiniteMagnitude, height: CGFloat.greatestFiniteMagnitude)
        textView.maxSize = NSSize(width: CGFloat.greatestFiniteMagnitude, height: CGFloat.greatestFiniteMagnitude)
        textView.onDoubleClick = { [weak self] index in self?.open(at: index) }
        textView.setAccessibilityLabel("검색 결과")
        scrollView.documentView = textView
        scrollView.hasVerticalScroller = true
        scrollView.hasHorizontalScroller = true
        scrollView.autohidesScrollers = true
        scrollView.borderType = .noBorder

        for v in [header, titleLabel, closeButton, scrollView] { v.translatesAutoresizingMaskIntoConstraints = false }
        addSubview(header)
        header.addSubview(titleLabel)
        header.addSubview(closeButton)
        addSubview(scrollView)
        NSLayoutConstraint.activate([
            header.topAnchor.constraint(equalTo: topAnchor),
            header.leadingAnchor.constraint(equalTo: leadingAnchor),
            header.trailingAnchor.constraint(equalTo: trailingAnchor),
            header.heightAnchor.constraint(equalToConstant: 20),
            titleLabel.leadingAnchor.constraint(equalTo: header.leadingAnchor, constant: 6),
            titleLabel.centerYAnchor.constraint(equalTo: header.centerYAnchor),
            closeButton.trailingAnchor.constraint(equalTo: header.trailingAnchor, constant: -6),
            closeButton.centerYAnchor.constraint(equalTo: header.centerYAnchor),
            scrollView.topAnchor.constraint(equalTo: header.bottomAnchor),
            scrollView.leadingAnchor.constraint(equalTo: leadingAnchor),
            scrollView.trailingAnchor.constraint(equalTo: trailingAnchor),
            scrollView.bottomAnchor.constraint(equalTo: bottomAnchor),
        ])
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) is not supported")
    }

    override func draw(_ dirtyRect: NSRect) {
        Theme.chrome.setFill()
        bounds.fill()
        Theme.chromeBorder.setFill()
        NSRect(x: 0, y: bounds.maxY - 1, width: bounds.width, height: 1).fill()
    }

    @objc private func close(_ sender: Any?) {
        onClose?()
    }

    /// 결과를 표시한다. Notepad++처럼 "검색 → 파일 → 줄" 순서로 들여써서 보여 준다.
    func show(query: String, groups: [SearchResultGroup], searchedCount: Int, font: NSFont) {
        let out = NSMutableAttributedString()
        lineHits = []
        let plain: [NSAttributedString.Key: Any] = [.font: font, .foregroundColor: Theme.editorText]
        let bold = NSFontManager.shared.convert(font, toHaveTrait: .boldFontMask)
        let total = groups.reduce(0) { $0 + $1.hitCount }
        let fileCount = groups.filter { !$0.lines.isEmpty }.count

        out.append(NSAttributedString(
            string: "검색 \"\(query)\" (\(fileCount)개 파일에서 \(total)건 일치, \(searchedCount)개 파일 검색)\n",
            attributes: [.font: bold, .foregroundColor: Theme.hex(0x000080), .backgroundColor: Theme.hex(0xBBBBFF)]))
        for group in groups where !group.lines.isEmpty {
            out.append(NSAttributedString(
                string: "  \(group.title) (\(group.hitCount)건 일치)\n",
                attributes: [.font: bold, .foregroundColor: Theme.hex(0x008000), .backgroundColor: Theme.hex(0xFFFFBF)]))
            for entry in group.lines {
                let prefix = "\t줄 \(entry.line + 1): "
                let lineStart = out.length
                out.append(NSAttributedString(string: prefix, attributes: [.font: font, .foregroundColor: Theme.hex(0x808080)]))
                let textStart = out.length
                out.append(NSAttributedString(string: entry.text, attributes: plain))
                for m in entry.matchesInLine where NSMaxRange(m) <= (entry.text as NSString).length {
                    out.addAttributes([.foregroundColor: Theme.hex(0xFF0000), .backgroundColor: Theme.hex(0xFFFF80)],
                                      range: NSRange(location: textStart + m.location, length: m.length))
                }
                out.append(NSAttributedString(string: "\n", attributes: plain))
                lineHits.append((NSRange(location: lineStart, length: out.length - lineStart),
                                 SearchHit(documentID: group.documentID, range: entry.first)))
            }
        }
        textView.textStorage?.setAttributedString(out)
        textView.setSelectedRange(NSRange(location: 0, length: 0))
        textView.scroll(.zero)
        titleLabel.stringValue = "검색 결과 — \(total)건"
    }

    /// 결과 창의 글자 위치에 해당하는 줄로 이동 (더블클릭·엔터, 점검용으로도 쓴다)
    func open(at index: Int) {
        guard let entry = lineHits.first(where: { NSLocationInRange(index, $0.range) }) else { return }
        textView.setSelectedRange(entry.range)
        onOpen?(entry.hit)
    }

    private final class ResultsTextView: NSTextView {
        var onDoubleClick: ((Int) -> Void)?

        override func insertNewline(_ sender: Any?) {
            onDoubleClick?(selectedRange().location)
        }

        override func mouseDown(with event: NSEvent) {
            if event.clickCount == 2 {
                let p = convert(event.locationInWindow, from: nil)
                onDoubleClick?(characterIndexForInsertion(at: p))
                return
            }
            super.mouseDown(with: event)
        }
    }
}
