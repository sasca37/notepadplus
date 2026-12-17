import AppKit
import EditorCore

final class FindPanel: NSPanel {
    override func cancelOperation(_ sender: Any?) {
        orderOut(sender)
    }
}

/// Notepad++의 찾기 대화상자: [찾기 | 바꾸기 | 표시] 탭, 입력 기록이 남는 콤보 상자, 찾기 모드 묶음.
final class FindPanelController: NSWindowController, NSWindowDelegate {
    enum Tab: Int { case find = 0, replace, mark }

    private weak var mainController: MainWindowController?
    private(set) var tab: Tab = .find

    private let tabs = NSSegmentedControl(labels: ["찾기", "바꾸기", "표시"], trackingMode: .selectOne, target: nil, action: nil)
    let findField = NSComboBox()
    let replaceField = NSComboBox()
    private let grid = NSGridView()

    private let wholeWord = NSButton(checkboxWithTitle: "단어 단위로", target: nil, action: nil)
    private let matchCase = NSButton(checkboxWithTitle: "대/소문자 구분", target: nil, action: nil)
    private let wrapAround = NSButton(checkboxWithTitle: "처음부터 다시 찾기", target: nil, action: nil)
    private let backward = NSButton(checkboxWithTitle: "위쪽으로 찾기", target: nil, action: nil)
    private let inSelection = NSButton(checkboxWithTitle: "선택 영역에서", target: nil, action: nil)
    private let purgeMarks = NSButton(checkboxWithTitle: "찾을 때마다 이전 표시 지우기", target: nil, action: nil)

    private let modeNormal = NSButton(radioButtonWithTitle: "일반", target: nil, action: nil)
    private let modeExtended = NSButton(radioButtonWithTitle: "확장 (\\n, \\r, \\t, \\0, \\x...)", target: nil, action: nil)
    private let modeRegex = NSButton(radioButtonWithTitle: "정규 표현식", target: nil, action: nil)
    private let dotNewline = NSButton(checkboxWithTitle: ". 은 줄바꿈과 일치", target: nil, action: nil)

    private let statusLabel = NSTextField(labelWithString: "")
    private var buttons: [(button: NSButton, tabs: Set<Tab>)] = []
    private let root = NSStackView()

    init(owner: MainWindowController) {
        self.mainController = owner
        let panel = FindPanel(contentRect: NSRect(x: 0, y: 0, width: 640, height: 260),
                              styleMask: [.titled, .closable, .utilityWindow],
                              backing: .buffered, defer: true)
        panel.title = "찾기"
        // Notepad++처럼 메인 창에 딸린 창: 편집 창 위에 떠 있지만 다른 앱 위로 올라오지 않고, 앱을 바꿔도 사라지지 않는다.
        panel.isFloatingPanel = false
        panel.hidesOnDeactivate = false
        panel.becomesKeyOnlyIfNeeded = false
        panel.isReleasedWhenClosed = false
        super.init(window: panel)
        panel.delegate = self
        buildUI()
        loadOptions()
        select(.find)
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) is not supported")
    }

    // MARK: - 화면 구성

    private func addButton(_ title: String, _ action: Selector, tabs: Set<Tab>) -> NSButton {
        let b = NSButton(title: title, target: self, action: action)
        b.bezelStyle = .rounded
        b.translatesAutoresizingMaskIntoConstraints = false
        b.widthAnchor.constraint(equalToConstant: 210).isActive = true
        buttons.append((b, tabs))
        return b
    }

    private func buildUI() {
        guard let content = window?.contentView else { return }

        tabs.target = self
        tabs.action = #selector(tabChanged(_:))

        for (combo, key) in [(findField, "find.history"), (replaceField, "replace.history")] {
            combo.font = NSFont.systemFont(ofSize: 13)
            combo.completes = false
            combo.numberOfVisibleItems = 12
            combo.target = self
            combo.action = #selector(fieldEnter(_:))
            combo.translatesAutoresizingMaskIntoConstraints = false
            combo.widthAnchor.constraint(equalToConstant: 330).isActive = true
            combo.addItems(withObjectValues: UserDefaults.standard.stringArray(forKey: key) ?? [])
        }

        grid.addRow(with: [NSTextField(labelWithString: "찾을 내용 :"), findField])
        grid.addRow(with: [NSTextField(labelWithString: "바꿀 내용 :"), replaceField])
        grid.column(at: 0).xPlacement = .trailing
        grid.rowAlignment = .firstBaseline
        grid.rowSpacing = 8
        grid.columnSpacing = 6
        grid.setContentHuggingPriority(.required, for: .vertical)

        for b in [modeNormal, modeExtended, modeRegex] {
            b.target = self
            b.action = #selector(modeChanged(_:))
        }
        for b in [matchCase, wholeWord, wrapAround, backward, dotNewline, inSelection, purgeMarks] {
            b.target = self
            b.action = #selector(optionChanged(_:))
        }

        let options = NSStackView(views: [backward, wholeWord, matchCase, wrapAround, inSelection, purgeMarks])
        options.orientation = .vertical
        options.alignment = .leading
        options.spacing = 4

        let regexRow = NSStackView(views: [modeRegex, dotNewline])
        regexRow.spacing = 12
        let modes = NSStackView(views: [modeNormal, modeExtended, regexRow])
        modes.orientation = .vertical
        modes.alignment = .leading
        modes.spacing = 4
        let modeBox = NSBox()
        modeBox.title = "찾기 모드"
        modeBox.titleFont = NSFont.systemFont(ofSize: 11)
        modeBox.translatesAutoresizingMaskIntoConstraints = false
        modes.translatesAutoresizingMaskIntoConstraints = false
        if let inner = modeBox.contentView {
            inner.addSubview(modes)
            NSLayoutConstraint.activate([
                modes.leadingAnchor.constraint(equalTo: inner.leadingAnchor, constant: 8),
                modes.trailingAnchor.constraint(equalTo: inner.trailingAnchor, constant: -8),
                modes.topAnchor.constraint(equalTo: inner.topAnchor, constant: 6),
                modes.bottomAnchor.constraint(equalTo: inner.bottomAnchor, constant: -8),
            ])
        }

        let lower = NSStackView(views: [options, modeBox])
        lower.orientation = .horizontal
        lower.alignment = .top
        lower.spacing = 14

        statusLabel.font = NSFont.systemFont(ofSize: 12)
        statusLabel.lineBreakMode = .byTruncatingTail

        let left = NSStackView(views: [grid, lower])
        left.orientation = .vertical
        left.alignment = .leading
        left.spacing = 14

        let buttonStack = NSStackView(views: [
            addButton("다음 찾기", #selector(findNext(_:)), tabs: [.find, .replace]),
            addButton("개수 세기", #selector(countMatches(_:)), tabs: [.find]),
            addButton("현재 문서에서 모두 찾기", #selector(findAllInCurrent(_:)), tabs: [.find]),
            addButton("열린 모든 문서에서 모두 찾기", #selector(findAllInAll(_:)), tabs: [.find]),
            addButton("바꾸기", #selector(replaceOne(_:)), tabs: [.replace]),
            addButton("모두 바꾸기", #selector(replaceAll(_:)), tabs: [.replace]),
            addButton("열린 모든 문서에서 모두 바꾸기", #selector(replaceAllInAllDocuments(_:)), tabs: [.replace]),
            addButton("모두 표시", #selector(markAll(_:)), tabs: [.mark]),
            addButton("모든 표시 지우기", #selector(clearMarks(_:)), tabs: [.mark]),
            addButton("닫기", #selector(closePanel(_:)), tabs: [.find, .replace, .mark]),
        ])
        buttonStack.orientation = .vertical
        buttonStack.alignment = .leading
        buttonStack.spacing = 4

        let body = NSStackView(views: [left, buttonStack])
        body.orientation = .horizontal
        body.alignment = .top
        body.spacing = 16

        root.setViews([tabs, body, statusLabel], in: .leading)
        root.orientation = .vertical
        root.alignment = .leading
        root.spacing = 12
        root.edgeInsets = NSEdgeInsets(top: 12, left: 14, bottom: 12, right: 14)
        root.translatesAutoresizingMaskIntoConstraints = false
        content.addSubview(root)
        NSLayoutConstraint.activate([
            root.leadingAnchor.constraint(equalTo: content.leadingAnchor),
            root.topAnchor.constraint(equalTo: content.topAnchor),
        ])
    }

    private func loadOptions() {
        let o = Settings.shared.findOptions
        matchCase.state = o.matchCase ? .on : .off
        wholeWord.state = o.wholeWord ? .on : .off
        dotNewline.state = o.dotMatchesNewline ? .on : .off
        wrapAround.state = Settings.shared.findWrapAround ? .on : .off
        modeNormal.state = o.mode == .normal ? .on : .off
        modeExtended.state = o.mode == .extended ? .on : .off
        modeRegex.state = o.mode == .regex ? .on : .off
        dotNewline.isEnabled = o.mode == .regex
        purgeMarks.state = UserDefaults.standard.bool(forKey: "find.purgeMarks") ? .on : .off
    }

    var options: SearchOptions {
        SearchOptions(
            matchCase: matchCase.state == .on,
            wholeWord: wholeWord.state == .on,
            mode: modeRegex.state == .on ? .regex : (modeExtended.state == .on ? .extended : .normal),
            dotMatchesNewline: dotNewline.state == .on
        )
    }

    @objc private func modeChanged(_ sender: NSButton) {
        for b in [modeNormal, modeExtended, modeRegex] { b.state = b === sender ? .on : .off }
        optionChanged(sender)
    }

    @objc private func optionChanged(_ sender: Any?) {
        Settings.shared.findOptions = options
        Settings.shared.findWrapAround = wrapAround.state == .on
        UserDefaults.standard.set(purgeMarks.state == .on, forKey: "find.purgeMarks")
        dotNewline.isEnabled = options.mode == .regex
    }

    @objc private func tabChanged(_ sender: NSSegmentedControl) {
        select(Tab(rawValue: sender.selectedSegment) ?? .find)
    }

    private func select(_ t: Tab) {
        tab = t
        tabs.selectedSegment = t.rawValue
        window?.title = ["찾기", "바꾸기", "표시"][t.rawValue]
        grid.row(at: 1).isHidden = t != .replace
        backward.isHidden = t == .mark
        purgeMarks.isHidden = t != .mark
        inSelection.isHidden = t == .find
        for (b, ts) in buttons { b.isHidden = !ts.contains(t) }
        fitWindow()
    }

    private func fitWindow() {
        guard let window else { return }
        root.layoutSubtreeIfNeeded()
        let size = root.fittingSize
        var frame = window.frameRect(forContentRect: NSRect(origin: .zero, size: size))
        frame.origin = NSPoint(x: window.frame.minX, y: window.frame.maxY - frame.height)
        window.setFrame(frame, display: true)
    }

    // MARK: - 표시

    func show(_ t: Tab) {
        guard let window else { return }
        select(t)
        if let doc = mainController?.activeDocument {
            let sel = doc.textView.selectedRange()
            let selected = sel.length > 0 ? doc.nsString.substring(with: sel) : ""
            if !selected.isEmpty, sel.length < 500, !selected.contains("\n") { findField.stringValue = selected }
            // 여러 줄을 선택한 상태면 Notepad++처럼 "선택 영역에서"를 켠다
            inSelection.state = selected.contains("\n") ? .on : .off
            inSelection.isEnabled = sel.length > 0
        }
        if !window.isVisible, let main = mainController?.window {
            let f = main.frame
            window.setFrameTopLeftPoint(NSPoint(x: f.maxX - window.frame.width - 40, y: f.maxY - 110))
        }
        if let main = mainController?.window, window.parent !== main {
            main.addChildWindow(window, ordered: .above)
        }
        window.makeKeyAndOrderFront(nil)
        let field = t == .replace && !findField.stringValue.isEmpty ? replaceField : findField
        window.makeFirstResponder(field)
        field.currentEditor()?.selectAll(nil)
        statusLabel.stringValue = ""
    }

    var findString: String {
        get { findField.stringValue }
        set { findField.stringValue = newValue }
    }

    private func setStatus(_ text: String, error: Bool = false) {
        statusLabel.stringValue = text
        statusLabel.textColor = error ? .systemRed : Theme.hex(0x0000C0)
    }

    private func remember(_ combo: NSComboBox, key: String) {
        let value = combo.stringValue
        guard !value.isEmpty else { return }
        var list = (UserDefaults.standard.stringArray(forKey: key) ?? []).filter { $0 != value }
        list.insert(value, at: 0)
        list = Array(list.prefix(20))
        UserDefaults.standard.set(list, forKey: key)
        combo.removeAllItems()
        combo.addItems(withObjectValues: list)
        combo.stringValue = value
    }

    func makeQuery() -> SearchQuery? {
        do {
            let q = try SearchQuery(find: findField.stringValue, options: options)
            remember(findField, key: "find.history")
            return q
        } catch {
            setStatus(error.localizedDescription, error: true)
            if window?.isVisible != true { NSSound.beep() }
            return nil
        }
    }

    private func selectionRange(_ doc: EditorDocument) -> NSRange? {
        guard !inSelection.isHidden, inSelection.isEnabled, inSelection.state == .on else { return nil }
        let sel = doc.textView.selectedRange()
        return sel.length > 0 ? sel : nil
    }

    // MARK: - 동작

    @objc private func fieldEnter(_ sender: NSComboBox) {
        guard NSApp.currentEvent?.type == .keyDown else { return }
        let shift = NSApp.currentEvent?.modifierFlags.contains(.shift) ?? false
        if tab == .mark {
            markAll(sender)
        } else {
            find(forward: shift == (backward.state == .on))
        }
    }

    @objc private func closePanel(_ sender: Any?) {
        window?.orderOut(sender)
    }

    @objc func findNext(_ sender: Any?) {
        find(forward: backward.state != .on)
    }

    func find(forward: Bool) {
        guard let doc = mainController?.activeDocument, let q = makeQuery() else { return }
        let s = doc.nsString
        let sel = doc.textView.selectedRange()
        let wrap = wrapAround.state == .on
        var wrapped = false
        var found: NSRange?
        if forward {
            found = q.nextMatch(in: s, from: NSMaxRange(sel), excluding: sel)
            if found == nil, wrap {
                found = q.nextMatch(in: s, from: 0, excluding: sel)
                wrapped = found != nil
            }
        } else {
            found = q.previousMatch(in: s, before: sel.location, excluding: sel)
            if found == nil, wrap {
                found = q.previousMatch(in: s, before: s.length, excluding: sel)
                wrapped = found != nil
            }
        }
        guard let r = found else {
            setStatus("찾기: \"\(findField.stringValue)\"을(를) 찾을 수 없습니다.", error: true)
            NSSound.beep()
            return
        }
        doc.select(r)
        doc.textView.showFindIndicator(for: r)
        setStatus(wrapped ? "찾기: 문서 \(forward ? "끝" : "처음")에 도달해서 \(forward ? "처음" : "끝")부터 다시 찾았습니다." : "")
    }

    @objc func countMatches(_ sender: Any?) {
        guard let doc = mainController?.activeDocument, let q = makeQuery() else { return }
        let n = q.matches(in: doc.nsString, range: selectionRange(doc)).count
        setStatus("개수 세기: \(n)건 일치", error: n == 0)
    }

    @objc func findAllInCurrent(_ sender: Any?) {
        guard let main = mainController, let doc = main.activeDocument, let q = makeQuery() else { return }
        let group = Self.findAll(in: doc, query: q)
        main.showSearchResults(query: findField.stringValue, groups: [group], searchedCount: 1)
        setStatus("모두 찾기: \(group.hitCount)건 일치", error: group.hitCount == 0)
    }

    @objc func findAllInAll(_ sender: Any?) {
        guard let main = mainController, let q = makeQuery() else { return }
        let groups = main.documents.map { Self.findAll(in: $0, query: q) }
        let total = groups.reduce(0) { $0 + $1.hitCount }
        main.showSearchResults(query: findField.stringValue, groups: groups, searchedCount: groups.count)
        setStatus("모두 찾기: 문서 \(groups.filter { $0.hitCount > 0 }.count)개에서 \(total)건 일치", error: total == 0)
    }

    @objc func replaceOne(_ sender: Any?) {
        guard let doc = mainController?.activeDocument, let q = makeQuery() else { return }
        remember(replaceField, key: "replace.history")
        let s = doc.nsString
        let sel = doc.textView.selectedRange()
        if let m = q.exactMatch(in: s, range: sel) {
            let rep = q.replacementString(for: m, in: s, replacement: replaceField.stringValue)
            let end = sel.location + (rep as NSString).length
            doc.textView.apply(TextEdit(range: sel, replacement: rep, selection: NSRange(location: end, length: 0)),
                               actionName: "바꾸기")
        }
        find(forward: backward.state != .on)
    }

    @objc func replaceAll(_ sender: Any?) {
        guard let doc = mainController?.activeDocument, let q = makeQuery() else { return }
        remember(replaceField, key: "replace.history")
        let n = Self.replaceAll(in: doc, query: q, replacement: replaceField.stringValue, range: selectionRange(doc))
        setStatus(n > 0 ? "모두 바꾸기: \(n)건을 바꿨습니다." : "모두 바꾸기: 바꿀 내용이 없습니다.", error: n == 0)
    }

    @objc func replaceAllInAllDocuments(_ sender: Any?) {
        guard let owner = mainController, let q = makeQuery() else { return }
        remember(replaceField, key: "replace.history")
        var total = 0
        var docs = 0
        for doc in owner.documents {
            let n = Self.replaceAll(in: doc, query: q, replacement: replaceField.stringValue, range: nil)
            if n > 0 {
                total += n
                docs += 1
            }
        }
        setStatus(total > 0 ? "모두 바꾸기: 문서 \(docs)개에서 \(total)건을 바꿨습니다." : "모두 바꾸기: 바꿀 내용이 없습니다.",
                  error: total == 0)
    }

    @objc func markAll(_ sender: Any?) {
        guard let doc = mainController?.activeDocument, let q = makeQuery() else { return }
        let lm = doc.layoutManager
        if purgeMarks.state == .on {
            lm.removeTemporaryAttribute(EditorLayoutManager.markKey, forCharacterRange: doc.fullRange)
        }
        let matches = q.matches(in: doc.nsString, range: selectionRange(doc))
        for m in matches where m.range.length > 0 {
            lm.addTemporaryAttribute(EditorLayoutManager.markKey, value: true, forCharacterRange: m.range)
        }
        doc.textView.needsDisplay = true
        setStatus("표시: \(matches.count)건 일치", error: matches.isEmpty)
    }

    @objc func clearMarks(_ sender: Any?) {
        guard let doc = mainController?.activeDocument else { return }
        doc.layoutManager.removeTemporaryAttribute(EditorLayoutManager.markKey, forCharacterRange: doc.fullRange)
        doc.textView.needsDisplay = true
        setStatus("")
    }

    // MARK: - 공용 도구

    static func findAll(in doc: EditorDocument, query: SearchQuery) -> SearchResultGroup {
        let s = doc.nsString
        let matches = query.matches(in: s)
        var lines: [(line: Int, text: String, matchesInLine: [NSRange], first: NSRange)] = []
        var current: (line: Int, start: Int, text: String, ms: [NSRange], first: NSRange)?
        func flush() {
            if let c = current { lines.append((c.line, c.text, c.ms, c.first)) }
        }
        for m in matches {
            let line = doc.lineIndex.lineNumber(at: m.range.location)
            if current?.line != line {
                flush()
                let lr = doc.lineIndex.range(ofLine: line, length: s.length)
                var len = lr.length
                if len > 0, s.character(at: lr.location + len - 1) == 10 { len -= 1 }
                let text = s.substring(with: NSRange(location: lr.location, length: min(len, 500)))
                current = (line, lr.location, text, [], m.range)
            }
            current!.ms.append(NSRange(location: m.range.location - current!.start, length: m.range.length))
        }
        flush()
        return SearchResultGroup(documentID: doc.id, title: doc.fileURL?.path ?? doc.displayName, lines: lines)
    }

    /// 한 번에 바꾸고 되돌리기 한 번으로 원래대로 돌아가게 한다.
    static func replaceAll(in doc: EditorDocument, query: SearchQuery, replacement: String, range: NSRange?) -> Int {
        let s = doc.nsString
        let target = range ?? NSRange(location: 0, length: s.length)
        let result = query.replaceAll(in: s, range: target, replacement: replacement)
        guard result.count > 0 else { return 0 }
        let tv = doc.textView
        let oldSel = tv.selectedRange()
        let oldOrigin = tv.visibleRect.origin
        let newLength = (result.text as NSString).length
        let selection = range != nil
            ? NSRange(location: target.location, length: newLength)
            : NSRange(location: min(oldSel.location, s.length - target.length + newLength), length: 0)
        tv.commitComposition()
        tv.breakUndoCoalescing()
        guard tv.shouldChangeText(in: target, replacementString: result.text), let storage = tv.textStorage else { return 0 }
        storage.beginEditing()
        storage.replaceCharacters(in: target, with: NSAttributedString(string: result.text, attributes: tv.typingAttributes))
        storage.endEditing()
        tv.didChangeText()
        tv.undoManager?.setActionName("모두 바꾸기")
        tv.setSelectedRange(selection)
        tv.scroll(oldOrigin)
        return result.count
    }
}
