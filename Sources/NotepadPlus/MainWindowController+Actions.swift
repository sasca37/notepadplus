import AppKit
import EditorCore

/// 메뉴 명령들. 메뉴 항목의 target이 nil이면 응답 체인을 따라 여기까지 온다.
extension MainWindowController {
    // MARK: - 파일

    @objc func newDocument(_ sender: Any?) {
        let doc = makeDocument(text: "")
        doc.untitledName = nextUntitledName()
        documents.append(doc)
        activate(documents.count - 1)
        scheduleSessionSave()
    }

    @objc func openDocument(_ sender: Any?) {
        let panel = NSOpenPanel()
        panel.allowsMultipleSelection = true
        panel.canChooseDirectories = false
        panel.canChooseFiles = true
        if let dir = activeDocument?.fileURL?.deletingLastPathComponent() { panel.directoryURL = dir }
        guard panel.runModal() == .OK else { return }
        open(urls: panel.urls)
    }

    @objc func openRecent(_ sender: NSMenuItem) {
        guard let path = sender.representedObject as? String else { return }
        if FileManager.default.fileExists(atPath: path) {
            open(urls: [URL(fileURLWithPath: path)])
        } else {
            showError("파일을 찾을 수 없습니다.", detail: path)
            Settings.shared.recentFiles.removeAll { $0 == path }
        }
    }

    @objc func clearRecent(_ sender: Any?) {
        Settings.shared.recentFiles = []
        NSDocumentController.shared.clearRecentDocuments(nil)
    }

    @objc func saveDocument(_ sender: Any?) {
        guard let doc = activeDocument else { return }
        save(doc)
    }

    @objc func saveDocumentAs(_ sender: Any?) {
        guard let doc = activeDocument else { return }
        save(doc, saveAs: true)
    }

    @objc func saveAllDocuments(_ sender: Any?) {
        for doc in documents where doc.isDirty {
            if let i = documents.firstIndex(where: { $0 === doc }) { activate(i) }
            guard save(doc) else { return }
        }
    }

    @objc func reloadFromDisk(_ sender: Any?) {
        guard let doc = activeDocument, doc.fileURL != nil else { return }
        if doc.isDirty, !confirm("디스크에서 다시 불러올까요?", detail: "저장하지 않은 변경 내용이 사라집니다.", ok: "다시 불러오기") {
            return
        }
        reload(doc)
    }

    @objc func closeTab(_ sender: Any?) {
        closeDocument(at: activeIndex)
    }

    @objc func closeOtherTabs(_ sender: Any?) {
        closeAll(except: activeDocument)
    }

    @objc func closeAllTabs(_ sender: Any?) {
        closeAll(except: nil)
    }

    @objc func revealInFinder(_ sender: Any?) {
        guard let url = activeDocument?.fileURL else { return }
        NSWorkspace.shared.activateFileViewerSelecting([url])
    }

    @objc func copyFilePath(_ sender: Any?) {
        guard let url = activeDocument?.fileURL else { return }
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(url.path, forType: .string)
    }

    @objc func printDocument(_ sender: Any?) {
        guard let doc = activeDocument else { return }
        let info = NSPrintInfo.shared
        let width = info.paperSize.width - info.leftMargin - info.rightMargin
        let tv = NSTextView(frame: NSRect(x: 0, y: 0, width: width, height: 100))
        tv.string = doc.textStorage.string
        tv.font = Settings.shared.font
        tv.isVerticallyResizable = true
        tv.sizeToFit()
        let op = NSPrintOperation(view: tv, printInfo: info)
        op.jobTitle = doc.displayName
        op.run()
    }

    // MARK: - 편집

    private func performEdit(_ name: String, _ op: (NSString, NSRange) -> TextEdit?) {
        guard let tv = activeDocument?.textView else { return }
        tv.commitComposition()
        guard let edit = op(tv.nsString, tv.selectedRange()) else {
            NSSound.beep()
            return
        }
        tv.apply(edit, actionName: name)
    }

    @objc func duplicateLine(_ sender: Any?) {
        performEdit("줄 복제") { TextOperations.duplicateLines($0, $1) }
    }

    @objc func deleteLine(_ sender: Any?) {
        performEdit("줄 삭제") { TextOperations.deleteLines($0, $1) }
    }

    @objc func moveLineUp(_ sender: Any?) {
        performEdit("줄 위로 이동") { TextOperations.moveLines($0, $1, up: true) }
    }

    @objc func moveLineDown(_ sender: Any?) {
        performEdit("줄 아래로 이동") { TextOperations.moveLines($0, $1, up: false) }
    }

    @objc func toggleComment(_ sender: Any?) {
        guard let lang = activeDocument?.language else { return }
        if let prefix = lang.lineComment {
            performEdit("주석") { TextOperations.toggleComment($0, $1, prefix: prefix) }
        } else if let block = lang.blockComment {
            performEdit("주석") { TextOperations.toggleComment($0, $1, prefix: block.start, suffix: block.end) }
        } else {
            NSSound.beep()
        }
    }

    @objc func indentLines(_ sender: Any?) {
        let unit = Settings.shared.insertSpaces ? String(repeating: " ", count: Settings.shared.tabWidth) : "\t"
        performEdit("들여쓰기") { TextOperations.indent($0, $1, unit: unit) }
    }

    @objc func outdentLines(_ sender: Any?) {
        performEdit("내어쓰기") { TextOperations.outdent($0, $1, tabWidth: Settings.shared.tabWidth) }
    }

    @objc func transformLines(_ sender: NSMenuItem) {
        let transforms: [TextOperations.LineTransform] = [
            .sortAscending, .sortDescending, .removeDuplicates, .removeEmptyLines, .trimTrailingWhitespace, .joinLines,
        ]
        guard transforms.indices.contains(sender.tag) else { return }
        performEdit(sender.title) { TextOperations.transformLines($0, $1, transforms[sender.tag]) }
    }

    @objc func makeUppercase(_ sender: Any?) {
        changeCase(upper: true)
    }

    @objc func makeLowercase(_ sender: Any?) {
        changeCase(upper: false)
    }

    private func changeCase(upper: Bool) {
        performEdit(upper ? "대문자로" : "소문자로") { s, sel in
            guard sel.length > 0 else { return nil }
            let text = s.substring(with: sel)
            let out = upper ? text.uppercased() : text.lowercased()
            return TextEdit(range: sel, replacement: out, selection: NSRange(location: sel.location, length: (out as NSString).length))
        }
    }

    @objc func insertDateTime(_ sender: Any?) {
        let f = DateFormatter()
        f.dateFormat = "yyyy-MM-dd HH:mm:ss"
        let text = f.string(from: Date())
        performEdit("날짜/시간 넣기") { _, sel in
            TextEdit(range: sel, replacement: text, selection: NSRange(location: sel.location + (text as NSString).length, length: 0))
        }
    }

    // MARK: - 찾기

    @objc func showFind(_ sender: Any?) {
        findPanel.show(.find)
    }

    @objc func showReplace(_ sender: Any?) {
        findPanel.show(.replace)
    }

    @objc func showMark(_ sender: Any?) {
        findPanel.show(.mark)
    }

    @objc func findNextMatch(_ sender: Any?) {
        if findPanel.findString.isEmpty { return findPanel.show(.find) }
        findPanel.find(forward: true)
    }

    @objc func findPreviousMatch(_ sender: Any?) {
        if findPanel.findString.isEmpty { return findPanel.show(.find) }
        findPanel.find(forward: false)
    }

    @objc func useSelectionForFind(_ sender: Any?) {
        guard let doc = activeDocument else { return }
        let sel = doc.textView.selectedRange()
        guard sel.length > 0 else { return }
        _ = findPanel.window
        findPanel.findString = doc.nsString.substring(with: sel)
    }

    @objc func goToLine(_ sender: Any?) {
        guard let doc = activeDocument else { return }
        let current = doc.lineIndex.lineNumber(at: doc.textView.selectedRange().location) + 1
        let alert = NSAlert()
        alert.messageText = "줄로 이동"
        alert.informativeText = "1 ~ \(doc.lineIndex.lineCount) 사이의 줄 번호 (현재 \(current))"
        let field = NSTextField(frame: NSRect(x: 0, y: 0, width: 200, height: 24))
        field.stringValue = "\(current)"
        alert.accessoryView = field
        alert.addButton(withTitle: "이동")
        alert.addButton(withTitle: "취소")
        alert.window.initialFirstResponder = field
        guard alert.runModal() == .alertFirstButtonReturn,
              let n = Int(field.stringValue.trimmingCharacters(in: .whitespaces)) else { return }
        let line = min(max(1, n), doc.lineIndex.lineCount) - 1
        doc.select(NSRange(location: doc.lineIndex.starts[line], length: 0))
        window?.makeFirstResponder(doc.textView)
    }

    // MARK: - 보기

    @objc func toggleWordWrap(_ sender: Any?) {
        Settings.shared.wordWrap.toggle()
    }

    @objc func toggleWhitespace(_ sender: Any?) {
        Settings.shared.showWhitespace.toggle()
    }

    @objc func toggleImages(_ sender: Any?) {
        Settings.shared.showImages.toggle()
    }

    @objc func toggleLineNumbers(_ sender: Any?) {
        Settings.shared.showLineNumbers.toggle()
    }

    @objc func toggleCurrentLineHighlight(_ sender: Any?) {
        Settings.shared.highlightCurrentLine.toggle()
    }

    @objc func toggleSmartHighlight(_ sender: Any?) {
        Settings.shared.smartHighlight.toggle()
    }

    @objc func toggleDarkMode(_ sender: Any?) {
        Settings.shared.darkMode.toggle()
    }

    @objc func toggleToolbar(_ sender: Any?) {
        Settings.shared.showToolbar.toggle()
    }

    @objc func zoomIn(_ sender: Any?) {
        Settings.shared.fontSize += 1
    }

    @objc func zoomOut(_ sender: Any?) {
        Settings.shared.fontSize -= 1
    }

    @objc func zoomReset(_ sender: Any?) {
        Settings.shared.fontSize = 13
    }

    @objc func setTabWidth(_ sender: NSMenuItem) {
        Settings.shared.tabWidth = sender.tag
    }

    @objc func toggleInsertSpaces(_ sender: Any?) {
        Settings.shared.insertSpaces.toggle()
    }

    @objc func chooseFont(_ sender: Any?) {
        let fm = NSFontManager.shared
        fm.target = self
        fm.action = #selector(fontPanelChanged(_:))
        fm.setSelectedFont(Settings.shared.font, isMultiple: false)
        fm.orderFrontFontPanel(self)
    }

    @objc func fontPanelChanged(_ sender: NSFontManager) {
        let font = sender.convert(Settings.shared.font)
        Settings.shared.fontName = font.fontName
        Settings.shared.fontSize = Double(font.pointSize)
    }

    @objc func resetFont(_ sender: Any?) {
        Settings.shared.fontName = ""
        Settings.shared.fontSize = 13
    }

    @objc func selectNextTab(_ sender: Any?) {
        guard !documents.isEmpty else { return }
        activate((activeIndex + 1) % documents.count)
    }

    @objc func selectPreviousTab(_ sender: Any?) {
        guard !documents.isEmpty else { return }
        activate((activeIndex - 1 + documents.count) % documents.count)
    }

    @objc func selectTabByNumber(_ sender: NSMenuItem) {
        // ⌘9 는 마지막 탭
        let i = sender.tag == 9 ? documents.count - 1 : sender.tag - 1
        if documents.indices.contains(i) { activate(i) }
    }

    // MARK: - 언어 / 인코딩 / 줄바꿈

    @objc func selectLanguage(_ sender: NSMenuItem) {
        guard let doc = activeDocument, let id = sender.representedObject as? String, let lang = Languages.byID(id) else { return }
        doc.language = lang
        doc.languageIsManual = true
        updateStatus()
        scheduleSessionSave()
    }

    @objc func convertEncoding(_ sender: NSMenuItem) {
        guard let doc = activeDocument, let raw = sender.representedObject as? String,
              let enc = FileEncoding(rawValue: raw), enc != doc.encoding else { return }
        doc.encoding = enc
        markDirty(doc)
    }

    /// Notepad++의 "인코딩" 메뉴 위쪽 항목: 파일 바이트를 이 인코딩으로 다시 해석한다 (글자가 깨질 때).
    /// 저장한 적 없는 새 문서는 저장할 인코딩만 바꾼다.
    @objc func encodeIn(_ sender: NSMenuItem) {
        guard let doc = activeDocument, let raw = sender.representedObject as? String,
              let enc = FileEncoding(rawValue: raw), enc != doc.encoding else { return }
        if doc.fileURL == nil || doc.fileMissing {
            doc.encoding = enc
            updateStatus()
            scheduleSessionSave()
            return
        }
        reopenWithEncoding(sender)
    }

    @objc func toggleAlwaysOnTop(_ sender: Any?) {
        guard let window else { return }
        window.level = window.level == .floating ? .normal : .floating
    }

    @objc func copyFileName(_ sender: Any?) {
        guard let doc = activeDocument else { return }
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(doc.displayName, forType: .string)
    }

    @objc func copyDirectoryPath(_ sender: Any?) {
        guard let url = activeDocument?.fileURL else { return }
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(url.deletingLastPathComponent().path, forType: .string)
    }

    @objc func reopenWithEncoding(_ sender: NSMenuItem) {
        guard let doc = activeDocument, doc.fileURL != nil, let raw = sender.representedObject as? String,
              let enc = FileEncoding(rawValue: raw) else { return }
        if doc.isDirty, !confirm("\(enc.menuNameWithParticle) 다시 읽을까요?", detail: "저장하지 않은 변경 내용이 사라집니다.", ok: "다시 읽기") {
            return
        }
        reload(doc, encoding: enc)
    }

    @objc func convertLineEnding(_ sender: NSMenuItem) {
        guard let doc = activeDocument, let raw = sender.representedObject as? String,
              let eol = LineEnding(rawValue: raw), eol != doc.lineEnding else { return }
        doc.lineEnding = eol
        markDirty(doc)
    }

    private func markDirty(_ doc: EditorDocument) {
        doc.isDirty = true
        doc.needsBackup = true
        refreshTabs()
        updateWindowTitle()
        updateStatus()
        scheduleSessionSave()
    }

    func makeLanguageMenu() -> NSMenu {
        let menu = NSMenu(title: "언어")
        for lang in Languages.all {
            let item = NSMenuItem(title: lang.name, action: #selector(selectLanguage(_:)), keyEquivalent: "")
            item.representedObject = lang.id
            item.target = self
            item.state = lang == activeDocument?.language ? .on : .off
            menu.addItem(item)
        }
        return menu
    }

    /// Notepad++ 인코딩 메뉴: 위쪽은 "…로 인코딩"(바이트를 다시 해석), 아래쪽은 "…로 변환"(저장 형식 변경).
    func makeEncodingMenu() -> NSMenu {
        let menu = NSMenu(title: "인코딩")
        for enc in FileEncoding.allCases {
            let item = NSMenuItem(title: "\(enc.menuNameWithParticle) 인코딩", action: #selector(encodeIn(_:)), keyEquivalent: "")
            item.representedObject = enc.rawValue
            item.target = self
            item.state = enc == activeDocument?.encoding ? .on : .off
            item.toolTip = "파일을 이 인코딩으로 다시 읽습니다 (글자가 깨져 보일 때)."
            menu.addItem(item)
        }
        menu.addItem(.separator())
        for enc in FileEncoding.allCases {
            let item = NSMenuItem(title: "\(enc.menuNameWithParticle) 변환", action: #selector(convertEncoding(_:)), keyEquivalent: "")
            item.representedObject = enc.rawValue
            item.target = self
            item.toolTip = "내용은 그대로 두고 저장할 때 이 인코딩을 씁니다."
            menu.addItem(item)
        }
        return menu
    }

    func makeLineEndingMenu() -> NSMenu {
        let menu = NSMenu(title: "줄바꿈")
        for eol in [LineEnding.crlf, .lf, .cr] {
            let item = NSMenuItem(title: eol.displayName, action: #selector(convertLineEnding(_:)), keyEquivalent: "")
            item.representedObject = eol.rawValue
            item.target = self
            item.state = eol == activeDocument?.lineEnding ? .on : .off
            menu.addItem(item)
        }
        return menu
    }

    // MARK: - 메뉴 상태

    func validateMenuItem(_ item: NSMenuItem) -> Bool {
        let s = Settings.shared
        let doc = activeDocument
        switch item.action {
        case #selector(toggleWordWrap(_:)): item.state = s.wordWrap ? .on : .off
        case #selector(toggleWhitespace(_:)): item.state = s.showWhitespace ? .on : .off
        case #selector(toggleImages(_:)): item.state = s.showImages ? .on : .off
        case #selector(toggleLineNumbers(_:)): item.state = s.showLineNumbers ? .on : .off
        case #selector(toggleCurrentLineHighlight(_:)): item.state = s.highlightCurrentLine ? .on : .off
        case #selector(toggleSmartHighlight(_:)): item.state = s.smartHighlight ? .on : .off
        case #selector(toggleInsertSpaces(_:)): item.state = s.insertSpaces ? .on : .off
        case #selector(toggleDarkMode(_:)): item.state = s.darkMode ? .on : .off
        case #selector(toggleToolbar(_:)): item.state = s.showToolbar ? .on : .off
        case #selector(toggleSearchResults(_:)): item.state = resultsPanel.isHidden ? .off : .on
        case #selector(setTabWidth(_:)): item.state = item.tag == s.tabWidth ? .on : .off
        case #selector(selectLanguage(_:)):
            item.state = (item.representedObject as? String) == doc?.language.id ? .on : .off
        case #selector(encodeIn(_:)):
            item.state = (item.representedObject as? String) == doc?.encoding.rawValue ? .on : .off
        case #selector(convertEncoding(_:)):
            return (item.representedObject as? String) != doc?.encoding.rawValue
        case #selector(toggleAlwaysOnTop(_:)):
            item.state = window?.level == .floating ? .on : .off
        case #selector(copyDirectoryPath(_:)):
            return doc?.fileURL != nil
        case #selector(convertLineEnding(_:)):
            item.state = (item.representedObject as? String) == doc?.lineEnding.rawValue ? .on : .off
        case #selector(reopenWithEncoding(_:)), #selector(reloadFromDisk(_:)),
             #selector(revealInFinder(_:)), #selector(copyFilePath(_:)):
            return doc?.fileURL != nil
        case #selector(makeUppercase(_:)), #selector(makeLowercase(_:)):
            return (doc?.textView.selectedRange().length ?? 0) > 0
        case #selector(saveAllDocuments(_:)):
            return documents.contains { $0.isDirty }
        case #selector(selectTabByNumber(_:)):
            return item.tag == 9 || item.tag <= documents.count
        default:
            break
        }
        return true
    }
}
