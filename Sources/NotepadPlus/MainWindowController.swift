import AppKit
import EditorCore

/// 메인 창: 탭 바 + 편집 영역 + 상태 표시줄. 문서 목록과 세션(열린 탭 기억)을 관리한다.
final class MainWindowController: NSWindowController, NSWindowDelegate, NSTextViewDelegate, TabBarViewDelegate, NSMenuItemValidation {
    var documents: [EditorDocument] = []
    private(set) var activeIndex = 0
    var activeDocument: EditorDocument? {
        documents.indices.contains(activeIndex) ? documents[activeIndex] : nil
    }

    let store: SessionStore
    private let sessionQueue = DispatchQueue(label: "notepadplus.session")
    private var sessionSaveWork: DispatchWorkItem?
    private var smartHighlightWork: DispatchWorkItem?
    private var timers: [Timer] = []
    private var isRestoring = false
    private var isCheckingExternal = false

    let toolbar = ToolbarView(frame: .zero)
    private var toolbarHeight: NSLayoutConstraint?
    private let tabScroll = NSScrollView()
    let tabBar = TabBarView(frame: NSRect(x: 0, y: 0, width: 400, height: TabBarView.height))
    private let splitView = NSSplitView()
    private let editorContainer = NSView()
    let resultsPanel = SearchResultsPanel(frame: NSRect(x: 0, y: 0, width: 800, height: SearchResultsPanel.defaultHeight))
    let statusBar = StatusBarView(frame: .zero)
    private var saveButton, saveAllButton, undoButton, redoButton, cutButton, copyButton, wrapButton, showAllButton: ToolbarButton?
    lazy var findPanel = FindPanelController(owner: self)

    init(store: SessionStore) {
        self.store = store
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 1100, height: 760),
                              styleMask: [.titled, .closable, .miniaturizable, .resizable],
                              backing: .buffered, defer: false)
        window.title = "NotepadPlus"
        window.minSize = NSSize(width: 480, height: 300)
        window.isRestorable = false
        window.tabbingMode = .disallowed
        window.collectionBehavior.insert(.fullScreenPrimary)
        super.init(window: window)
        window.delegate = self
        buildLayout()

        let hasSavedFrame = UserDefaults.standard.string(forKey: "NSWindow Frame MainWindow") != nil
        window.setFrameAutosaveName("MainWindow")
        if !hasSavedFrame { window.center() }

        NotificationCenter.default.addObserver(self, selector: #selector(settingsChanged(_:)),
                                               name: .editorSettingsChanged, object: nil)
        // 30초마다 세션 저장 (비정상 종료 대비), 2초마다 현재 파일이 밖에서 바뀌었는지 확인 (로그 보기용)
        timers.append(Timer.scheduledTimer(withTimeInterval: 30, repeats: true) { [weak self] _ in
            self?.saveSession()
        })
        timers.append(Timer.scheduledTimer(withTimeInterval: 2, repeats: true) { [weak self] _ in
            guard let self, NSApp.isActive, let doc = self.activeDocument else { return }
            self.checkExternalChange(doc)
        })
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) is not supported")
    }

    deinit {
        timers.forEach { $0.invalidate() }
        NotificationCenter.default.removeObserver(self)
    }

    private func buildLayout() {
        guard let content = window?.contentView else { return }
        buildToolbar()

        tabScroll.documentView = tabBar
        tabScroll.hasHorizontalScroller = false
        tabScroll.hasVerticalScroller = false
        tabScroll.drawsBackground = true
        tabScroll.backgroundColor = Theme.chrome
        tabScroll.horizontalScrollElasticity = .none
        tabScroll.verticalScrollElasticity = .none
        tabScroll.postsFrameChangedNotifications = true
        NotificationCenter.default.addObserver(self, selector: #selector(tabAreaResized(_:)),
                                               name: NSView.frameDidChangeNotification, object: tabScroll)
        tabBar.delegate = self

        statusBar.languageMenu = { [weak self] in self?.makeLanguageMenu() ?? NSMenu() }
        statusBar.eolMenu = { [weak self] in self?.makeLineEndingMenu() ?? NSMenu() }
        statusBar.encodingMenu = { [weak self] in self?.makeEncodingMenu() ?? NSMenu() }

        // 편집 영역 아래에 검색 결과 창이 붙는다 (처음엔 숨김)
        splitView.isVertical = false
        splitView.dividerStyle = .thin
        splitView.addArrangedSubview(editorContainer)
        splitView.addArrangedSubview(resultsPanel)
        splitView.setHoldingPriority(.defaultLow, forSubviewAt: 0)
        splitView.setHoldingPriority(.defaultHigh, forSubviewAt: 1)
        resultsPanel.isHidden = true
        resultsPanel.onClose = { [weak self] in self?.hideSearchResults() }
        resultsPanel.onOpen = { [weak self] hit in self?.openSearchHit(hit) }

        for v in [toolbar, tabScroll, splitView, statusBar] {
            v.translatesAutoresizingMaskIntoConstraints = false
            content.addSubview(v)
        }
        let th = toolbar.heightAnchor.constraint(equalToConstant: Settings.shared.showToolbar ? ToolbarView.height : 0)
        toolbarHeight = th
        toolbar.isHidden = !Settings.shared.showToolbar
        NSLayoutConstraint.activate([
            toolbar.topAnchor.constraint(equalTo: content.topAnchor),
            toolbar.leadingAnchor.constraint(equalTo: content.leadingAnchor),
            toolbar.trailingAnchor.constraint(equalTo: content.trailingAnchor),
            th,
            tabScroll.topAnchor.constraint(equalTo: toolbar.bottomAnchor),
            tabScroll.leadingAnchor.constraint(equalTo: content.leadingAnchor),
            tabScroll.trailingAnchor.constraint(equalTo: content.trailingAnchor),
            tabScroll.heightAnchor.constraint(equalToConstant: TabBarView.height),
            splitView.topAnchor.constraint(equalTo: tabScroll.bottomAnchor),
            splitView.leadingAnchor.constraint(equalTo: content.leadingAnchor),
            splitView.trailingAnchor.constraint(equalTo: content.trailingAnchor),
            splitView.bottomAnchor.constraint(equalTo: statusBar.topAnchor),
            statusBar.leadingAnchor.constraint(equalTo: content.leadingAnchor),
            statusBar.trailingAnchor.constraint(equalTo: content.trailingAnchor),
            statusBar.bottomAnchor.constraint(equalTo: content.bottomAnchor),
            statusBar.heightAnchor.constraint(equalToConstant: StatusBarView.height),
        ])
    }

    /// Notepad++ 기본 툴바와 같은 순서의 아이콘들
    private func buildToolbar() {
        let t = toolbar
        t.add(Icons.newFile, "새 파일 (⌘N)") { [weak self] in self?.newDocument(nil) }
        t.add(Icons.open, "열기 (⌘O)") { [weak self] in self?.openDocument(nil) }
        saveButton = t.add(Icons.save, "저장 (⌘S)") { [weak self] in self?.saveDocument(nil) }
        saveAllButton = t.add(Icons.saveAll, "모두 저장 (⌥⌘S)") { [weak self] in self?.saveAllDocuments(nil) }
        t.add(Icons.close, "닫기 (⌘W)") { [weak self] in self?.closeTab(nil) }
        t.add(Icons.closeAll, "모두 닫기 (⌥⌘W)") { [weak self] in self?.closeAllTabs(nil) }
        t.add(Icons.print, "인쇄 (⌘P)") { [weak self] in self?.printDocument(nil) }
        t.addSeparator()
        cutButton = t.add(Icons.cut, "잘라내기 (⌘X)") { [weak self] in self?.activeDocument?.textView.cut(nil) }
        copyButton = t.add(Icons.copy, "복사 (⌘C)") { [weak self] in self?.activeDocument?.textView.copy(nil) }
        t.add(Icons.paste, "붙여넣기 (⌘V)") { [weak self] in self?.activeDocument?.textView.paste(nil) }
        t.addSeparator()
        undoButton = t.add(Icons.undo, "실행 취소 (⌘Z)") { [weak self] in
            guard let doc = self?.activeDocument, doc.undoManager.canUndo else { return }
            doc.textView.commitComposition()
            doc.undoManager.undo()
        }
        redoButton = t.add(Icons.redo, "다시 실행 (⇧⌘Z)") { [weak self] in
            guard let doc = self?.activeDocument, doc.undoManager.canRedo else { return }
            doc.undoManager.redo()
        }
        t.addSeparator()
        t.add(Icons.find, "찾기 (⌘F)") { [weak self] in self?.showFind(nil) }
        t.add(Icons.replace, "바꾸기 (⌥⌘F)") { [weak self] in self?.showReplace(nil) }
        t.addSeparator()
        t.add(Icons.zoomIn, "확대 (⌘=)") { [weak self] in self?.zoomIn(nil) }
        t.add(Icons.zoomOut, "축소 (⌘-)") { [weak self] in self?.zoomOut(nil) }
        t.addSeparator()
        wrapButton = t.add(Icons.wordWrap, "자동 줄 바꿈") { [weak self] in self?.toggleWordWrap(nil) }
        showAllButton = t.add(Icons.showAll, "모든 문자 보기") { [weak self] in self?.toggleWhitespace(nil) }
    }

    func updateToolbar() {
        let doc = activeDocument
        let hasSelection = (doc?.textView.selectedRange().length ?? 0) > 0
        saveButton?.isEnabled = doc?.isDirty ?? false
        saveAllButton?.isEnabled = documents.contains { $0.isDirty }
        undoButton?.isEnabled = doc?.undoManager.canUndo ?? false
        redoButton?.isEnabled = doc?.undoManager.canRedo ?? false
        cutButton?.isEnabled = hasSelection
        copyButton?.isEnabled = hasSelection
        wrapButton?.isOn = Settings.shared.wordWrap
        showAllButton?.isOn = Settings.shared.showWhitespace
    }

    // MARK: - 검색 결과 창

    func showSearchResults(query: String, groups: [SearchResultGroup], searchedCount: Int) {
        resultsPanel.show(query: query, groups: groups, searchedCount: searchedCount, font: Settings.shared.font)
        if resultsPanel.isHidden {
            resultsPanel.isHidden = false
            splitView.adjustSubviews()
            splitView.setPosition(max(120, splitView.bounds.height - SearchResultsPanel.defaultHeight), ofDividerAt: 0)
        }
    }

    func hideSearchResults() {
        resultsPanel.isHidden = true
        splitView.adjustSubviews()
        if let doc = activeDocument { window?.makeFirstResponder(doc.textView) }
    }

    @objc func toggleSearchResults(_ sender: Any?) {
        if resultsPanel.isHidden {
            resultsPanel.isHidden = false
            splitView.adjustSubviews()
            splitView.setPosition(max(120, splitView.bounds.height - SearchResultsPanel.defaultHeight), ofDividerAt: 0)
        } else {
            hideSearchResults()
        }
    }

    private func openSearchHit(_ hit: SearchHit) {
        guard let i = documents.firstIndex(where: { $0.id == hit.documentID }) else {
            NSSound.beep()
            return
        }
        activate(i)
        let doc = documents[i]
        let loc = min(hit.range.location, doc.length)
        let r = NSRange(location: loc, length: min(hit.range.length, doc.length - loc))
        doc.select(r)
        doc.textView.showFindIndicator(for: r)
        window?.makeFirstResponder(doc.textView)
    }

    @objc private func tabAreaResized(_ note: Notification) {
        tabBar.relayout()
    }

    @objc private func settingsChanged(_ note: Notification) {
        for doc in documents { doc.apply(Settings.shared) }
        let show = Settings.shared.showToolbar
        toolbar.isHidden = !show
        toolbarHeight?.constant = show ? ToolbarView.height : 0
        tabBar.needsDisplay = true
        statusBar.needsDisplay = true
        updateToolbar()
        updateSmartHighlight()
    }

    // MARK: - 문서 만들기 / 활성화

    func makeDocument(id: UUID = UUID(), text: String) -> EditorDocument {
        let doc = EditorDocument(id: id, text: text)
        doc.sessionImagesDirectory = store.directory.appendingPathComponent("images", isDirectory: true)
        doc.textView.delegate = self
        doc.textView.onOpenFiles = { [weak self] urls in self?.open(urls: urls) }
        doc.onScroll = { [weak self, weak doc] in
            guard let self, let doc, doc === self.activeDocument else { return }
            self.scheduleSmartHighlight()
        }
        doc.apply(Settings.shared)
        return doc
    }

    func nextUntitledName() -> String {
        let used = Set(documents.compactMap(\.untitledName))
        var n = 1
        while used.contains("new \(n)") { n += 1 }
        return "new \(n)"
    }

    func activate(_ index: Int) {
        guard documents.indices.contains(index) else { return }
        activeIndex = index
        let doc = documents[index]
        for v in editorContainer.subviews where v !== doc.scrollView { v.removeFromSuperview() }
        if doc.scrollView.superview !== editorContainer {
            doc.scrollView.frame = editorContainer.bounds
            doc.scrollView.autoresizingMask = [.width, .height]
            editorContainer.addSubview(doc.scrollView)
        }
        window?.makeFirstResponder(doc.textView)
        if let top = doc.pendingScrollCharIndex {
            doc.pendingScrollCharIndex = nil
            editorContainer.layoutSubtreeIfNeeded()
            doc.scroll(toTopCharacter: top)
        }
        refreshTabs()
        updateWindowTitle()
        updateStatus()
        scheduleSmartHighlight()
    }

    func refreshTabs() {
        tabBar.items = documents.map { TabBarItem(title: $0.displayName, toolTip: $0.toolTip, isDirty: $0.isDirty) }
        tabBar.selectedIndex = activeIndex
        tabBar.needsDisplay = true
        updateToolbar()
    }

    /// Notepad++처럼 "*파일 경로 - 앱 이름" (수정됐으면 앞에 *)
    func updateWindowTitle() {
        guard let window, let doc = activeDocument else { return }
        window.title = (doc.isDirty ? "*" : "") + (doc.fileURL?.path ?? doc.displayName) + " - NotepadPlus"
        window.isDocumentEdited = doc.isDirty
    }

    func updateStatus() {
        guard let doc = activeDocument else { return }
        let sel = doc.textView.selectedRange()
        let line = doc.lineIndex.lineNumber(at: sel.location)
        let lineStart = doc.lineIndex.starts[line]
        let col = TextOperations.visualColumn(doc.nsString, at: min(sel.location, doc.length), lineStart: lineStart,
                                              tabWidth: Settings.shared.tabWidth) + 1
        var pos = "줄 : \((line + 1).formatted())    열 : \(col.formatted())    "
        if sel.length > 0 {
            let lastLine = doc.lineIndex.lineNumber(at: NSMaxRange(sel) - 1)
            pos += "선택 : \(sel.length.formatted()) | \(lastLine - line + 1)"
        } else {
            pos += "위치 : \((sel.location + 1).formatted())"
        }
        statusBar.typeLabel.stringValue = doc.language.fileTypeName + (doc.fileMissing ? "   ⚠︎ 디스크에서 파일이 사라짐" : "")
        statusBar.lengthLabel.stringValue = "길이 : \(doc.length.formatted())    줄 : \(doc.lineIndex.lineCount.formatted())"
        statusBar.positionLabel.stringValue = pos
        statusBar.eolButton.title = doc.lineEnding.displayName
        statusBar.encodingButton.title = doc.encoding.shortName
        updateToolbar()
    }

    // MARK: - NSTextViewDelegate

    func undoManager(for view: NSTextView) -> UndoManager? {
        (view as? EditorTextView)?.editorDocument?.undoManager
    }

    func textDidChange(_ notification: Notification) {
        guard let tv = notification.object as? EditorTextView, let doc = tv.editorDocument else { return }
        doc.needsBackup = true
        if !doc.isDirty {
            doc.isDirty = true
            refreshTabs()
            updateWindowTitle()
        }
        doc.ruler.updateThickness()
        doc.ruler.needsDisplay = true
        doc.highlighter.schedule()
        if doc === activeDocument { updateStatus() }
        scheduleSessionSave()
    }

    func textViewDidChangeSelection(_ notification: Notification) {
        guard let tv = notification.object as? EditorTextView, let doc = tv.editorDocument, doc === activeDocument else { return }
        updateStatus()
        doc.ruler.needsDisplay = true
        scheduleSmartHighlight()
    }

    // MARK: - 단어 강조 (더블클릭한 단어와 같은 단어를 모두 표시)

    private func scheduleSmartHighlight() {
        smartHighlightWork?.cancel()
        let work = DispatchWorkItem { [weak self] in self?.updateSmartHighlight() }
        smartHighlightWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.12, execute: work)
    }

    func updateSmartHighlight() {
        guard let doc = activeDocument else { return }
        let lm = doc.layoutManager
        if let old = doc.smartHighlightRange {
            let r = NSIntersectionRange(old, doc.fullRange)
            lm.removeTemporaryAttribute(EditorLayoutManager.smartKey, forCharacterRange: r)
            lm.invalidateDisplay(forCharacterRange: r)
            doc.smartHighlightRange = nil
        }
        let tv = doc.textView
        guard Settings.shared.smartHighlight, !tv.hasMarkedText() else { return }
        let sel = tv.selectedRange()
        guard sel.length > 0, sel.length <= 100 else { return }
        let s = doc.nsString
        let word = s.substring(with: sel)
        let wordChars = CharacterSet.alphanumerics.union(CharacterSet(charactersIn: "_"))
        guard word.unicodeScalars.allSatisfy({ wordChars.contains($0) }) else { return }

        let visible = doc.visibleCharacterRange
        let start = max(0, visible.location - 5000)
        let end = min(s.length, NSMaxRange(visible) + 5000)
        let range = NSRange(location: start, length: end - start)
        let pattern = #"(?<![\p{L}\p{N}_])"# + NSRegularExpression.escapedPattern(for: word) + #"(?![\p{L}\p{N}_])"#
        guard let regex = try? NSRegularExpression(pattern: pattern) else { return }
        let matches = regex.matches(in: s as String, options: [.withTransparentBounds], range: range)
        guard matches.count > 1 || matches.first?.range != sel else { return }
        for m in matches {
            lm.addTemporaryAttribute(EditorLayoutManager.smartKey, value: true, forCharacterRange: m.range)
        }
        lm.invalidateDisplay(forCharacterRange: range)
        doc.smartHighlightRange = range
    }

    // MARK: - 열기

    func open(urls: [URL]) {
        var lastIndex: Int?
        for raw in urls {
            let url = raw.standardizedFileURL
            var isDir: ObjCBool = false
            guard FileManager.default.fileExists(atPath: url.path, isDirectory: &isDir), !isDir.boolValue else { continue }
            if let i = documents.firstIndex(where: { $0.fileURL?.standardizedFileURL.path == url.path }) {
                lastIndex = i
                continue
            }
            do {
                guard let doc = try loadDocument(from: url, confirmLarge: true) else { continue }
                // 손대지 않은 빈 "new 1" 탭은 새로 연 파일로 대체 (Notepad++와 같은 동작)
                if let active = activeDocument, active.fileURL == nil, !active.isDirty, active.length == 0 {
                    documents[activeIndex] = doc
                    lastIndex = activeIndex
                } else {
                    documents.append(doc)
                    lastIndex = documents.count - 1
                }
                Settings.shared.addRecent(url)
                NSDocumentController.shared.noteNewRecentDocumentURL(url)
            } catch {
                showError("“\(url.lastPathComponent)” 파일을 열 수 없습니다.", detail: error.localizedDescription)
            }
        }
        if let lastIndex {
            activate(lastIndex)
            scheduleSessionSave()
        }
    }

    /// 파일을 읽어서 문서를 만든다. 큰 파일이나 바이너리 파일은 먼저 물어본다 (사용자가 취소하면 nil).
    func loadDocument(from url: URL, id: UUID = UUID(), encoding: FileEncoding? = nil, confirmLarge: Bool = false) throws -> EditorDocument? {
        let data = try Data(contentsOf: url, options: .mappedIfSafe)
        if confirmLarge {
            if data.count > 50_000_000,
               !confirm("“\(url.lastPathComponent)” 파일이 큽니다 (\(ByteCountFormatter.string(fromByteCount: Int64(data.count), countStyle: .file))).",
                        detail: "열면 느려질 수 있습니다. 계속할까요?", ok: "열기") {
                return nil
            }
            if TextFileCodec.looksBinary(data),
               !confirm("“\(url.lastPathComponent)” 파일은 텍스트가 아닌 것 같습니다.", detail: "그래도 열까요?", ok: "열기") {
                return nil
            }
        }
        let decoded = try TextFileCodec.decode(data, as: encoding)
        let doc = makeDocument(id: id, text: decoded.text)
        doc.fileURL = url
        doc.encoding = decoded.encoding
        doc.lineEnding = decoded.lineEnding
        doc.language = Languages.detect(fileName: url.lastPathComponent)
        doc.fileModificationDate = Self.modificationDate(url)
        return doc
    }

    static func modificationDate(_ url: URL) -> Date? {
        (try? FileManager.default.attributesOfItem(atPath: url.path))?[.modificationDate] as? Date
    }

    // MARK: - 저장

    @discardableResult
    func save(_ doc: EditorDocument, saveAs: Bool = false, to explicitURL: URL? = nil) -> Bool {
        var url = explicitURL ?? doc.fileURL
        if explicitURL == nil, url == nil || saveAs {
            let panel = NSSavePanel()
            panel.canCreateDirectories = true
            panel.isExtensionHidden = false
            panel.allowsOtherFileTypes = true
            panel.nameFieldStringValue = doc.fileURL?.lastPathComponent ?? "\(doc.untitledName ?? "new").txt"
            if let dir = doc.fileURL?.deletingLastPathComponent() ?? activeDocument?.fileURL?.deletingLastPathComponent() {
                panel.directoryURL = dir
            }
            guard panel.runModal() == .OK, let chosen = panel.url else { return false }
            url = chosen
        }
        guard let target = url else { return false }

        doc.textView.commitComposition()
        // 이미지가 새 문서 위치에서도 보이도록 문서 옆 images/ 로 복사하고 링크를 상대 경로로 고친다
        let replacements = ImageLinks.relocate(text: doc.nsString, oldBase: doc.fileURL?.deletingLastPathComponent(),
                                               newBase: target.deletingLastPathComponent(),
                                               sessionImages: store.directory.appendingPathComponent("images", isDirectory: true))
        doc.textView.apply(replacements: replacements, actionName: "이미지 위치 정리")
        let data: Data
        do {
            data = try TextFileCodec.encode(doc.textStorage.string, encoding: doc.encoding, lineEnding: doc.lineEnding)
        } catch {
            let alert = NSAlert()
            alert.messageText = "\(doc.encoding.menuNameWithParticle) 저장할 수 없는 문자가 있습니다."
            alert.informativeText = "이모지 등 일부 문자는 \(doc.encoding.displayName)에 없습니다. UTF-8로 바꿔서 저장할까요?"
            alert.addButton(withTitle: "UTF-8로 저장")
            alert.addButton(withTitle: "취소")
            guard alert.runModal() == .alertFirstButtonReturn else { return false }
            doc.encoding = .utf8
            return save(doc, saveAs: false)
        }

        do {
            try Self.write(data, to: target)
        } catch {
            showError("“\(target.lastPathComponent)” 파일을 저장할 수 없습니다.", detail: error.localizedDescription)
            return false
        }

        let renamed = doc.fileURL != target
        doc.fileURL = target
        if renamed { doc.layoutManager.invalidateInlineImages() }
        doc.untitledName = nil
        doc.isDirty = false
        doc.needsBackup = false
        doc.fileMissing = false
        doc.fileModificationDate = Self.modificationDate(target)
        if renamed && !doc.languageIsManual {
            doc.language = Languages.detect(fileName: target.lastPathComponent)
        }
        Settings.shared.addRecent(target)
        NSDocumentController.shared.noteNewRecentDocumentURL(target)
        refreshTabs()
        updateWindowTitle()
        updateStatus()
        scheduleSessionSave(delay: 0.2)
        return true
    }

    /// 기존 파일은 임시 파일에 쓴 뒤 교체해서, 저장 도중 문제가 생겨도 원본이 깨지지 않게 한다 (권한 등 메타데이터 유지).
    static func write(_ data: Data, to url: URL) throws {
        let fm = FileManager.default
        let target = url.resolvingSymlinksInPath()
        guard fm.fileExists(atPath: target.path) else {
            try data.write(to: target, options: .atomic)
            return
        }
        do {
            let tmpDir = try fm.url(for: .itemReplacementDirectory, in: .userDomainMask, appropriateFor: target, create: true)
            defer { try? fm.removeItem(at: tmpDir) }
            let tmp = tmpDir.appendingPathComponent(target.lastPathComponent)
            try data.write(to: tmp)
            _ = try fm.replaceItemAt(target, withItemAt: tmp)
        } catch {
            // 네트워크 드라이브 등에서 교체가 안 되면 직접 쓴다
            try data.write(to: target)
        }
    }

    // MARK: - 닫기

    /// 저장 안 한 문서면 물어본다. 닫았으면 true.
    @discardableResult
    func closeDocument(at index: Int) -> Bool {
        guard documents.indices.contains(index) else { return false }
        let doc = documents[index]
        if doc.isDirty {
            activate(index)
            let alert = NSAlert()
            alert.messageText = "“\(doc.displayName)”의 변경 내용을 저장할까요?"
            alert.informativeText = "저장하지 않으면 변경 내용이 사라집니다."
            alert.addButton(withTitle: "저장")
            alert.addButton(withTitle: "취소")
            alert.addButton(withTitle: "저장 안 함")
            switch alert.runModal() {
            case .alertFirstButtonReturn:
                guard save(doc) else { return false }
            case .alertThirdButtonReturn:
                break
            default:
                return false
            }
        }
        removeDocument(at: index)
        return true
    }

    private func removeDocument(at index: Int) {
        let doc = documents.remove(at: index)
        doc.scrollView.removeFromSuperview()
        if documents.isEmpty {
            let fresh = makeDocument(text: "")
            fresh.untitledName = nextUntitledName()
            documents.append(fresh)
            activeIndex = 0
        } else if index < activeIndex || activeIndex >= documents.count {
            activeIndex = max(0, activeIndex - 1)
        }
        activate(min(activeIndex, documents.count - 1))
        scheduleSessionSave(delay: 0.2)
    }

    // MARK: - 다시 읽기 / 바깥 변경 감지

    func reload(_ doc: EditorDocument, encoding: FileEncoding? = nil) {
        guard let url = doc.fileURL else { return }
        do {
            let data = try Data(contentsOf: url)
            let decoded = try TextFileCodec.decode(data, as: encoding)
            let sel = doc.textView.selectedRange()
            let atEnd = sel.length == 0 && sel.location >= doc.length && doc.length > 0
            let origin = doc.textView.visibleRect.origin
            doc.setText(decoded.text)
            doc.encoding = decoded.encoding
            doc.lineEnding = decoded.lineEnding
            doc.isDirty = false
            doc.needsBackup = false
            doc.fileMissing = false
            doc.fileModificationDate = Self.modificationDate(url)
            if atEnd {
                // 로그 파일처럼 끝에 붙는 파일은 끝을 계속 따라간다
                doc.select(NSRange(location: doc.length, length: 0))
            } else {
                doc.textView.setSelectedRange(NSRange(location: min(sel.location, doc.length), length: 0))
                doc.textView.scroll(origin)
            }
            if doc === activeDocument {
                updateStatus()
                updateWindowTitle()
            }
            refreshTabs()
            scheduleSessionSave()
        } catch {
            showError("“\(url.lastPathComponent)” 파일을 다시 읽을 수 없습니다.", detail: error.localizedDescription)
        }
    }

    func checkExternalChanges() {
        for doc in documents { checkExternalChange(doc) }
    }

    func checkExternalChange(_ doc: EditorDocument) {
        guard let url = doc.fileURL, !isCheckingExternal else { return }
        guard let mod = Self.modificationDate(url) else {
            if !doc.fileMissing {
                doc.fileMissing = true
                doc.isDirty = true
                doc.needsBackup = true
                refreshTabs()
                if doc === activeDocument { updateStatus(); updateWindowTitle() }
                scheduleSessionSave()
            }
            return
        }
        if doc.fileMissing {
            doc.fileMissing = false
            if doc === activeDocument { updateStatus() }
        }
        guard let known = doc.fileModificationDate else {
            doc.fileModificationDate = mod
            return
        }
        guard abs(mod.timeIntervalSince(known)) > 0.0005 else { return }
        doc.fileModificationDate = mod
        if !doc.isDirty {
            reload(doc)
            return
        }
        isCheckingExternal = true
        defer { isCheckingExternal = false }
        if let i = documents.firstIndex(where: { $0 === doc }) { activate(i) }
        if confirm("“\(doc.displayName)” 파일이 다른 프로그램에서 변경되었습니다.",
                   detail: "디스크에서 다시 불러올까요? 이 창에서 편집한 내용은 사라집니다.", ok: "다시 불러오기", cancel: "현재 내용 유지") {
            reload(doc)
        }
    }

    // MARK: - 세션 저장 / 복원

    func scheduleSessionSave(delay: TimeInterval = 1.5) {
        guard !isRestoring else { return }
        sessionSaveWork?.cancel()
        let work = DispatchWorkItem { [weak self] in self?.saveSession() }
        sessionSaveWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + delay, execute: work)
    }

    /// 열린 탭 목록과, 저장 안 한 내용(백업)을 디스크에 기록한다.
    func saveSession(synchronously: Bool = false) {
        guard !isRestoring else { return }
        sessionSaveWork?.cancel()
        sessionSaveWork = nil

        var tabs: [SessionTab] = []
        var backups: [(name: String, text: String, doc: EditorDocument)] = []
        for doc in documents {
            let keepContent = doc.isDirty || (doc.fileURL == nil && doc.length > 0)
            let backupName = keepContent ? SessionStore.backupFileName(for: doc.id) : nil
            if let backupName, doc.needsBackup || !doc.backupWritten {
                backups.append((backupName, doc.textStorage.string, doc))
                doc.needsBackup = false
                doc.backupWritten = true
            }
            if !keepContent { doc.backupWritten = false }
            let sel = doc.textView.selectedRange()
            tabs.append(SessionTab(
                id: doc.id,
                filePath: doc.fileURL?.path,
                untitledName: doc.untitledName,
                isDirty: doc.isDirty,
                backupFile: backupName,
                encoding: doc.encoding,
                lineEnding: doc.lineEnding,
                languageID: doc.languageIsManual ? doc.language.id : nil,
                selectionLocation: sel.location,
                selectionLength: sel.length,
                firstVisibleCharIndex: doc.scrollView.superview == nil ? doc.pendingScrollCharIndex : doc.firstVisibleCharIndex,
                fileModificationDate: doc.fileModificationDate
            ))
        }
        let state = SessionState(tabs: tabs, activeTabID: activeDocument?.id)
        let store = self.store
        let work = {
            for item in backups {
                do {
                    try store.writeBackup(item.text, named: item.name)
                } catch {
                    NSLog("NotepadPlus: 백업 저장 실패 \(item.name): \(error)")
                    DispatchQueue.main.async {
                        item.doc.needsBackup = true
                        item.doc.backupWritten = false
                    }
                }
            }
            do {
                try store.save(state)
            } catch {
                NSLog("NotepadPlus: 세션 저장 실패: \(error)")
            }
        }
        if synchronously {
            sessionQueue.sync(execute: work)
        } else {
            sessionQueue.async(execute: work)
        }
    }

    func restoreSession() {
        isRestoring = true
        if let state = store.load() {
            for tab in state.tabs {
                if let doc = restoreTab(tab) { documents.append(doc) }
            }
            activeIndex = documents.firstIndex { $0.id == state.activeTabID } ?? 0
        }
        if documents.isEmpty {
            let doc = makeDocument(text: "")
            doc.untitledName = nextUntitledName()
            documents.append(doc)
            activeIndex = 0
        }
        isRestoring = false
        tabBar.relayout()
        activate(activeIndex)
    }

    private func restoreTab(_ tab: SessionTab) -> EditorDocument? {
        var doc: EditorDocument?
        if let path = tab.filePath {
            let url = URL(fileURLWithPath: path)
            if tab.isDirty, let name = tab.backupFile, let text = store.readBackup(named: name) {
                let d = makeDocument(id: tab.id, text: text)
                d.fileURL = url
                d.encoding = tab.encoding
                d.lineEnding = tab.lineEnding
                d.language = Languages.detect(fileName: url.lastPathComponent)
                d.isDirty = true
                d.backupWritten = true
                d.fileModificationDate = tab.fileModificationDate
                doc = d
            } else if FileManager.default.fileExists(atPath: path) {
                // 자동 판별 결과가 애매한 경우(EUC-KR/Latin-1)에는 지난번에 쓰던 인코딩을 우선한다
                var d = try? loadDocument(from: url, id: tab.id)
                if let auto = d?.encoding, [.cp949, .latin1].contains(auto), auto != tab.encoding,
                   let forced = try? loadDocument(from: url, id: tab.id, encoding: tab.encoding) {
                    d = forced
                }
                doc = d
            } else {
                return nil
            }
        } else {
            let text = tab.backupFile.flatMap { store.readBackup(named: $0) } ?? ""
            let d = makeDocument(id: tab.id, text: text)
            d.untitledName = tab.untitledName ?? nextUntitledName()
            d.encoding = tab.encoding
            d.lineEnding = tab.lineEnding
            d.isDirty = tab.isDirty
            d.backupWritten = tab.backupFile != nil
            doc = d
        }
        guard let doc else { return nil }
        if let id = tab.languageID, let lang = Languages.byID(id) {
            doc.language = lang
            doc.languageIsManual = true
        }
        let loc = min(tab.selectionLocation, doc.length)
        doc.textView.setSelectedRange(NSRange(location: loc, length: min(tab.selectionLength, doc.length - loc)))
        doc.pendingScrollCharIndex = tab.firstVisibleCharIndex
        return doc
    }

    // MARK: - TabBarViewDelegate

    func tabBar(_ bar: TabBarView, didSelectTabAt index: Int) {
        activate(index)
    }

    func tabBar(_ bar: TabBarView, didRequestCloseAt index: Int) {
        closeDocument(at: index)
    }

    func tabBar(_ bar: TabBarView, didMoveTabFrom from: Int, to: Int) {
        guard documents.indices.contains(from), documents.indices.contains(to) else { return }
        let active = activeDocument
        let doc = documents.remove(at: from)
        documents.insert(doc, at: to)
        activeIndex = documents.firstIndex { $0 === active } ?? to
        refreshTabs()
        scheduleSessionSave()
    }

    func tabBarDidRequestNewTab(_ bar: TabBarView) {
        newDocument(nil)
    }

    func tabBar(_ bar: TabBarView, didReceiveFiles urls: [URL]) {
        open(urls: urls)
    }

    func tabBar(_ bar: TabBarView, contextMenuForTabAt index: Int) -> NSMenu? {
        let doc = documents[index]
        let menu = NSMenu()
        func add(_ title: String, _ action: Selector, enabled: Bool = true) {
            let item = NSMenuItem(title: title, action: enabled ? action : nil, keyEquivalent: "")
            item.target = self
            item.tag = index
            menu.addItem(item)
        }
        add("닫기", #selector(contextClose(_:)))
        add("다른 탭 모두 닫기", #selector(contextCloseOthers(_:)), enabled: documents.count > 1)
        add("오른쪽 탭 모두 닫기", #selector(contextCloseRight(_:)), enabled: index < documents.count - 1)
        menu.addItem(.separator())
        add("저장", #selector(contextSave(_:)))
        add("다른 이름으로 저장…", #selector(contextSaveAs(_:)))
        menu.addItem(.separator())
        add("전체 경로 복사", #selector(contextCopyPath(_:)), enabled: doc.fileURL != nil)
        add("파일 이름 복사", #selector(contextCopyName(_:)))
        add("Finder에서 보기", #selector(contextReveal(_:)), enabled: doc.fileURL != nil)
        return menu
    }

    @objc private func contextClose(_ sender: NSMenuItem) { closeDocument(at: sender.tag) }

    @objc private func contextCloseOthers(_ sender: NSMenuItem) {
        guard documents.indices.contains(sender.tag) else { return }
        closeAll(except: documents[sender.tag])
    }

    @objc private func contextCloseRight(_ sender: NSMenuItem) {
        guard documents.indices.contains(sender.tag) else { return }
        let keep = documents[sender.tag]
        while let last = documents.last, last !== keep {
            guard closeDocument(at: documents.count - 1) else { return }
        }
    }

    @objc private func contextSave(_ sender: NSMenuItem) {
        guard documents.indices.contains(sender.tag) else { return }
        save(documents[sender.tag])
    }

    @objc private func contextSaveAs(_ sender: NSMenuItem) {
        guard documents.indices.contains(sender.tag) else { return }
        save(documents[sender.tag], saveAs: true)
    }

    @objc private func contextCopyPath(_ sender: NSMenuItem) {
        guard documents.indices.contains(sender.tag), let url = documents[sender.tag].fileURL else { return }
        copyToPasteboard(url.path)
    }

    @objc private func contextCopyName(_ sender: NSMenuItem) {
        guard documents.indices.contains(sender.tag) else { return }
        copyToPasteboard(documents[sender.tag].displayName)
    }

    @objc private func contextReveal(_ sender: NSMenuItem) {
        guard documents.indices.contains(sender.tag), let url = documents[sender.tag].fileURL else { return }
        NSWorkspace.shared.activateFileViewerSelecting([url])
    }

    func closeAll(except keep: EditorDocument?) {
        var i = documents.count - 1
        while i >= 0 {
            if documents.indices.contains(i), documents[i] !== keep {
                guard closeDocument(at: i) else { return }
            }
            i -= 1
        }
    }

    private func copyToPasteboard(_ text: String) {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(text, forType: .string)
    }

    // MARK: - NSWindowDelegate

    func windowDidResignKey(_ notification: Notification) {
        saveSession()
    }

    /// 빨간 닫기 버튼 = 앱 종료 (열린 탭은 다음 실행 때 그대로 복원된다)
    func windowWillClose(_ notification: Notification) {
        NSApp.terminate(nil)
    }

    // MARK: - 알림창 도우미

    func showError(_ message: String, detail: String) {
        let alert = NSAlert()
        alert.alertStyle = .warning
        alert.messageText = message
        alert.informativeText = detail
        alert.runModal()
    }

    func confirm(_ message: String, detail: String, ok: String, cancel: String = "취소") -> Bool {
        let alert = NSAlert()
        alert.messageText = message
        alert.informativeText = detail
        alert.addButton(withTitle: ok)
        alert.addButton(withTitle: cancel)
        return alert.runModal() == .alertFirstButtonReturn
    }
}
