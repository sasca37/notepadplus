import AppKit

protocol TabBarViewDelegate: AnyObject {
    func tabBar(_ bar: TabBarView, didSelectTabAt index: Int)
    func tabBar(_ bar: TabBarView, didRequestCloseAt index: Int)
    func tabBar(_ bar: TabBarView, didMoveTabFrom from: Int, to: Int)
    func tabBarDidRequestNewTab(_ bar: TabBarView)
    func tabBar(_ bar: TabBarView, contextMenuForTabAt index: Int) -> NSMenu?
    func tabBar(_ bar: TabBarView, didReceiveFiles urls: [URL])
}

struct TabBarItem: Equatable {
    var title: String
    var toolTip: String
    var isDirty: Bool
}

/// Notepad++ 스타일 탭 바.
/// 선택된 탭은 흰 바탕 + 주황 윗줄, 탭마다 디스크 아이콘(저장됨 파랑 / 수정됨 빨강)과 닫기 버튼.
/// - 클릭: 선택 / ×·가운데 클릭: 닫기 / 끌기: 순서 바꾸기 / 빈 곳 더블클릭: 새 탭 / 우클릭: 메뉴
final class TabBarView: NSView, NSViewToolTipOwner {
    static let height: CGFloat = 27

    weak var delegate: TabBarViewDelegate?

    var items: [TabBarItem] = [] {
        didSet { if items != oldValue { relayout() } }
    }

    var selectedIndex = 0 {
        didSet {
            needsDisplay = true
            if selectedIndex != oldValue { scrollSelectedIntoView() }
        }
    }

    private var tabRects: [NSRect] = []
    private var hoverIndex: Int?
    private var hoverClose = false
    private var pressedClose: Int?
    private var dragIndex: Int?
    private var dragStartX: CGFloat = 0
    private var didDrag = false
    private let font = NSFont.systemFont(ofSize: 12)
    private let topInset: CGFloat = 3

    override init(frame: NSRect) {
        super.init(frame: frame)
        registerForDraggedTypes([.fileURL])
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) is not supported")
    }

    override var isFlipped: Bool { true }

    // MARK: - 배치

    func relayout() {
        var x: CGFloat = 2
        tabRects = items.map { item in
            let textWidth = ceil((item.title as NSString).size(withAttributes: [.font: font]).width)
            let w = min(280, max(80, textWidth + 24 + 26))
            defer { x += w - 1 }
            return NSRect(x: x, y: topInset, width: w, height: Self.height - topInset)
        }
        let visibleWidth = enclosingScrollView?.contentSize.width ?? 0
        setFrameSize(NSSize(width: max(x + 60, visibleWidth), height: Self.height))
        removeAllToolTips()
        for r in tabRects { addToolTip(r, owner: self, userData: nil) }
        needsDisplay = true
    }

    func scrollSelectedIntoView() {
        guard tabRects.indices.contains(selectedIndex) else { return }
        scrollToVisible(tabRects[selectedIndex])
    }

    private func closeRect(_ r: NSRect) -> NSRect {
        NSRect(x: r.maxX - 20, y: r.midY - 7, width: 14, height: 14)
    }

    private func index(at point: NSPoint) -> Int? {
        tabRects.firstIndex { $0.contains(point) }
    }

    func view(_ view: NSView, stringForToolTip tag: NSView.ToolTipTag, point: NSPoint,
              userData data: UnsafeMutableRawPointer?) -> String {
        guard let i = index(at: point), items.indices.contains(i) else { return "" }
        return items[i].toolTip
    }

    // MARK: - 그리기

    override func draw(_ dirtyRect: NSRect) {
        Theme.chrome.setFill()
        bounds.fill()
        // 탭 아래 경계선 (선택된 탭 부분은 끊어서 편집 영역과 이어지게)
        Theme.tabBorder.setFill()
        NSRect(x: 0, y: bounds.maxY - 1, width: bounds.width, height: 1).fill()

        let para = NSMutableParagraphStyle()
        para.lineBreakMode = .byTruncatingMiddle
        let lineHeight = font.ascender - font.descender

        for (i, r) in tabRects.enumerated() where r.intersects(dirtyRect) && i != selectedIndex {
            drawTab(i, r, para: para, lineHeight: lineHeight)
        }
        if tabRects.indices.contains(selectedIndex) {
            drawTab(selectedIndex, tabRects[selectedIndex], para: para, lineHeight: lineHeight)
        }
    }

    private func drawTab(_ i: Int, _ rect: NSRect, para: NSParagraphStyle, lineHeight: CGFloat) {
        let item = items[i]
        let selected = i == selectedIndex
        let hovered = i == hoverIndex
        // 선택된 탭은 살짝 위로 솟아 있고 아래 경계선을 덮는다
        let r = selected ? NSRect(x: rect.minX, y: rect.minY - 2, width: rect.width, height: rect.height + 2) : rect

        (selected ? Theme.tabActive : (hovered ? Theme.tabHover : Theme.tabInactive)).setFill()
        r.fill()

        Theme.tabBorder.setFill()
        NSRect(x: r.minX, y: r.minY, width: 1, height: r.height - (selected ? 0 : 1)).fill()
        NSRect(x: r.maxX - 1, y: r.minY, width: 1, height: r.height - (selected ? 0 : 1)).fill()
        NSRect(x: r.minX, y: r.minY, width: r.width, height: 1).fill()
        if selected {
            Theme.tabActiveTop.setFill()
            NSRect(x: r.minX, y: r.minY, width: r.width, height: 3).fill()
        }

        // 디스크 아이콘
        let iconRect = NSRect(x: r.minX + 7, y: r.midY - 5.5 + (selected ? 1 : 0), width: 11, height: 11)
        Icons.drawFloppy(in: iconRect, color: item.isDirty ? Theme.unsavedIcon : Theme.savedIcon)

        let attrs: [NSAttributedString.Key: Any] = [
            .font: font,
            .foregroundColor: selected ? Theme.chromeText : Theme.tabInactiveText,
            .paragraphStyle: para,
        ]
        let titleRect = NSRect(x: r.minX + 24, y: r.midY - lineHeight / 2 + (selected ? 1 : 0),
                               width: r.width - 24 - 24, height: lineHeight)
        (item.title as NSString).draw(with: titleRect, options: [.usesLineFragmentOrigin, .truncatesLastVisibleLine],
                                      attributes: attrs)

        // 닫기 버튼
        let cr = closeRect(r).offsetBy(dx: 0, dy: selected ? 1 : 0)
        let closeHot = hovered && hoverClose
        if closeHot {
            Theme.closeHover.setFill()
            NSBezierPath(roundedRect: cr, xRadius: 2, yRadius: 2).fill()
        }
        let c = cr.insetBy(dx: 4, dy: 4)
        let path = NSBezierPath()
        path.move(to: NSPoint(x: c.minX, y: c.minY))
        path.line(to: NSPoint(x: c.maxX, y: c.maxY))
        path.move(to: NSPoint(x: c.maxX, y: c.minY))
        path.line(to: NSPoint(x: c.minX, y: c.maxY))
        path.lineWidth = 1.4
        (closeHot ? NSColor.white : (selected || hovered ? NSColor(white: 0.35, alpha: 1) : NSColor(white: 0.6, alpha: 1))).setStroke()
        path.stroke()
    }

    // MARK: - 마우스

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        trackingAreas.forEach(removeTrackingArea)
        addTrackingArea(NSTrackingArea(rect: .zero, options: [.mouseMoved, .mouseEnteredAndExited, .activeAlways, .inVisibleRect],
                                       owner: self, userInfo: nil))
    }

    override func mouseMoved(with event: NSEvent) {
        let p = convert(event.locationInWindow, from: nil)
        let i = index(at: p)
        let onClose = i.map { closeRect(tabRects[$0]).insetBy(dx: -2, dy: -2).contains(p) } ?? false
        if i != hoverIndex || onClose != hoverClose {
            hoverIndex = i
            hoverClose = onClose
            needsDisplay = true
        }
    }

    override func mouseExited(with event: NSEvent) {
        hoverIndex = nil
        hoverClose = false
        needsDisplay = true
    }

    override func mouseDown(with event: NSEvent) {
        let p = convert(event.locationInWindow, from: nil)
        guard let i = index(at: p) else {
            if event.clickCount == 2 { delegate?.tabBarDidRequestNewTab(self) }
            return
        }
        if closeRect(tabRects[i]).insetBy(dx: -2, dy: -2).contains(p) {
            pressedClose = i
            return
        }
        delegate?.tabBar(self, didSelectTabAt: i)
        dragIndex = i
        dragStartX = p.x
        didDrag = false
    }

    override func mouseDragged(with event: NSEvent) {
        guard let di = dragIndex else { return }
        let p = convert(event.locationInWindow, from: nil)
        if abs(p.x - dragStartX) > 5 { didDrag = true }
        guard didDrag, let h = tabRects.firstIndex(where: { p.x >= $0.minX && p.x < $0.maxX }), h != di else { return }
        if (h > di && p.x > tabRects[h].midX) || (h < di && p.x < tabRects[h].midX) {
            delegate?.tabBar(self, didMoveTabFrom: di, to: h)
            dragIndex = h
        }
        autoscroll(with: event)
    }

    override func mouseUp(with event: NSEvent) {
        let p = convert(event.locationInWindow, from: nil)
        if let pc = pressedClose {
            pressedClose = nil
            if let i = index(at: p), i == pc, closeRect(tabRects[i]).insetBy(dx: -2, dy: -2).contains(p) {
                delegate?.tabBar(self, didRequestCloseAt: i)
            }
        }
        dragIndex = nil
    }

    override func otherMouseUp(with event: NSEvent) {
        guard event.buttonNumber == 2 else { return }
        if let i = index(at: convert(event.locationInWindow, from: nil)) {
            delegate?.tabBar(self, didRequestCloseAt: i)
        }
    }

    override func menu(for event: NSEvent) -> NSMenu? {
        guard let i = index(at: convert(event.locationInWindow, from: nil)) else { return nil }
        return delegate?.tabBar(self, contextMenuForTabAt: i)
    }

    override func scrollWheel(with event: NSEvent) {
        guard let clip = enclosingScrollView?.contentView else { return super.scrollWheel(with: event) }
        if abs(event.scrollingDeltaY) > abs(event.scrollingDeltaX) {
            var origin = clip.bounds.origin
            origin.x = min(max(0, origin.x - event.scrollingDeltaY * (event.hasPreciseScrollingDeltas ? 1 : 10)),
                           max(0, bounds.width - clip.bounds.width))
            clip.scroll(to: origin)
            enclosingScrollView?.reflectScrolledClipView(clip)
        } else {
            super.scrollWheel(with: event)
        }
    }

    // MARK: - 파일 끌어다 놓기

    private func fileURLs(_ info: NSDraggingInfo) -> [URL]? {
        let urls = info.draggingPasteboard.readObjects(forClasses: [NSURL.self],
                                                        options: [.urlReadingFileURLsOnly: true]) as? [URL]
        return urls?.isEmpty == false ? urls : nil
    }

    override func draggingEntered(_ sender: NSDraggingInfo) -> NSDragOperation {
        fileURLs(sender) != nil ? .copy : []
    }

    override func performDragOperation(_ sender: NSDraggingInfo) -> Bool {
        guard let urls = fileURLs(sender) else { return false }
        delegate?.tabBar(self, didReceiveFiles: urls)
        return true
    }
}

/// Notepad++ 스타일 상태 표시줄:
/// [파일 종류] | 길이 : n   줄 : n | 줄 : n   열 : n   위치 : n | 줄바꿈 | 인코딩 | INS
final class StatusBarView: NSView {
    static let height: CGFloat = 22

    let typeLabel = StatusBarView.makeLabel()
    let lengthLabel = StatusBarView.makeLabel()
    let positionLabel = StatusBarView.makeLabel()
    let eolButton = StatusBarView.makeButton()
    let encodingButton = StatusBarView.makeButton()
    let modeLabel = StatusBarView.makeLabel()

    var languageMenu: (() -> NSMenu)?
    var eolMenu: (() -> NSMenu)?
    var encodingMenu: (() -> NSMenu)?

    /// 오른쪽부터 고정 폭 칸들
    private let widths: [CGFloat] = [210, 280, 130, 120, 44]
    private var separators: [CGFloat] = []

    private static func makeLabel() -> NSTextField {
        let l = NSTextField(labelWithString: "")
        l.font = NSFont.systemFont(ofSize: 11.5)
        l.textColor = Theme.chromeText
        l.lineBreakMode = .byTruncatingTail
        return l
    }

    private static func makeButton() -> NSButton {
        let b = NSButton(title: "", target: nil, action: nil)
        b.isBordered = false
        b.font = NSFont.systemFont(ofSize: 11.5)
        b.contentTintColor = Theme.chromeText
        b.alignment = .left
        return b
    }

    override init(frame: NSRect) {
        super.init(frame: frame)
        for v in [typeLabel, lengthLabel, positionLabel, eolButton, encodingButton, modeLabel] as [NSView] {
            addSubview(v)
        }
        modeLabel.stringValue = "INS"
        typeLabel.isSelectable = false
        eolButton.target = self
        eolButton.action = #selector(showEOLMenu(_:))
        encodingButton.target = self
        encodingButton.action = #selector(showEncodingMenu(_:))
        eolButton.toolTip = "줄바꿈 형식 (클릭해서 변환)"
        encodingButton.toolTip = "인코딩 (클릭해서 변환)"
        typeLabel.toolTip = "클릭해서 언어 선택"
        let click = NSClickGestureRecognizer(target: self, action: #selector(showLanguageMenu(_:)))
        typeLabel.addGestureRecognizer(click)
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) is not supported")
    }

    override func layout() {
        super.layout()
        let h = bounds.height
        var x = bounds.width
        var frames: [NSRect] = []
        for w in widths.reversed() {
            x -= w
            frames.insert(NSRect(x: x, y: 0, width: w, height: h), at: 0)
        }
        let typeFrame = NSRect(x: 0, y: 0, width: max(0, x), height: h)
        separators = frames.map(\.minX)
        let views: [NSView] = [lengthLabel, positionLabel, eolButton, encodingButton, modeLabel]
        place(typeLabel, in: typeFrame)
        for (v, f) in zip(views, frames) { place(v, in: f) }
    }

    private func place(_ v: NSView, in f: NSRect) {
        let fitting: CGFloat = 16
        v.frame = NSRect(x: f.minX + 6, y: (f.height - fitting) / 2 - 1, width: max(0, f.width - 10), height: fitting)
    }

    override func draw(_ dirtyRect: NSRect) {
        Theme.chrome.setFill()
        bounds.fill()
        Theme.chromeBorder.setFill()
        NSRect(x: 0, y: bounds.maxY - 1, width: bounds.width, height: 1).fill()
        for x in separators {
            NSRect(x: x, y: 3, width: 1, height: bounds.height - 6).fill()
        }
    }

    private func popUp(_ menu: NSMenu?, from view: NSView) {
        guard let menu else { return }
        menu.popUp(positioning: nil, at: NSPoint(x: 0, y: view.bounds.height + 2), in: view)
    }

    @objc private func showLanguageMenu(_ sender: Any?) { popUp(languageMenu?(), from: typeLabel) }
    @objc private func showEOLMenu(_ sender: NSButton) { popUp(eolMenu?(), from: sender) }
    @objc private func showEncodingMenu(_ sender: NSButton) { popUp(encodingMenu?(), from: sender) }
}
