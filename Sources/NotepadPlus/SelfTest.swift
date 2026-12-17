import AppKit
import EditorCore

/// `NotepadPlus --selftest` : 화면 없이 실제 편집 뷰로 한글 조합, 세션 복원, 인코딩 저장 등을 점검한다.
enum SelfTest {
    private static var failures = 0

    private static func check(_ ok: Bool, _ name: String, _ detail: @autoclosure () -> String = "") {
        print((ok ? "PASS  " : "FAIL  ") + name + (ok ? "" : "  → " + detail()))
        if !ok { failures += 1 }
    }

    private static func pump(_ seconds: TimeInterval = 0.3) {
        RunLoop.main.run(until: Date().addingTimeInterval(seconds))
    }

    private static let none = NSRange(location: NSNotFound, length: 0)

    private static func compose(_ tv: NSTextView, _ steps: [String]) {
        for s in steps {
            tv.setMarkedText(s, selectedRange: NSRange(location: (s as NSString).length, length: 0), replacementRange: none)
        }
    }

    static func run() -> Int32 {
        let app = NSApplication.shared
        app.setActivationPolicy(.prohibited)
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("notepadplus-selftest-\(UUID().uuidString)")
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        let store = SessionStore(directory: dir.appendingPathComponent("session"))

        let c = MainWindowController(store: store)
        c.restoreSession()
        c.window?.setFrame(NSRect(x: -5000, y: -5000, width: 900, height: 600), display: false)
        guard let doc = c.activeDocument else {
            print("FAIL  문서 없음")
            return 1
        }
        let tv = doc.textView
        check(doc.untitledName == "new 1", "첫 실행 시 new 1 탭", doc.untitledName ?? "nil")

        // 1. 한글 조합: ㅎ → 하 → 한 (확정) → ㄱ → 그 → 글 (확정) → 스페이스
        compose(tv, ["ㅎ", "하", "한"])
        doc.highlighter.schedule(delay: 0)
        c.updateSmartHighlight()
        pump()
        check(tv.hasMarkedText() && tv.markedRange() == NSRange(location: 0, length: 1),
              "조합 중에 강조 작업이 돌아도 조합 상태 유지", "\(tv.markedRange())")
        tv.insertText("한", replacementRange: none)
        compose(tv, ["ㄱ", "그", "글"])
        tv.insertText("글", replacementRange: none)
        tv.insertText(" ", replacementRange: none)
        check(doc.textStorage.string == "한글 ", "한글 조합 후 스페이스", doc.textStorage.string.debugDescription)

        // 조합 중 백스페이스: 입력기가 조합 문자열을 줄이다가 빈 문자열로 만든다
        compose(tv, ["ㅂ", "바", "ㅂ", ""])
        tv.unmarkText()
        check(doc.textStorage.string == "한글 ", "조합 중 백스페이스로 지우기", doc.textStorage.string.debugDescription)

        // 확정된 글자 지우기
        tv.deleteBackward(nil)
        tv.deleteBackward(nil)
        check(doc.textStorage.string == "한", "확정된 한글 지우기", doc.textStorage.string.debugDescription)
        check(doc.isDirty, "편집하면 '수정됨' 표시")

        // 2. 엔터 → 자동 들여쓰기
        doc.setText("    들여쓴 줄")
        tv.setSelectedRange(NSRange(location: doc.length, length: 0))
        tv.insertNewline(nil)
        check(doc.textStorage.string == "    들여쓴 줄\n    ", "엔터 시 들여쓰기 유지", doc.textStorage.string.debugDescription)
        check(doc.lineIndex.lineCount == 2, "줄 수 갱신")

        // 3. 줄 복제와 되돌리기
        doc.setText("첫째\n둘째")
        pump(0.05)
        tv.setSelectedRange(NSRange(location: 1, length: 0))
        c.duplicateLine(nil)
        pump(0.05)
        check(doc.textStorage.string == "첫째\n첫째\n둘째", "줄 복제", doc.textStorage.string.debugDescription)
        doc.undoManager.undo()
        check(doc.textStorage.string == "첫째\n둘째", "줄 복제 되돌리기", doc.textStorage.string.debugDescription)

        // 4. 모두 바꾸기는 되돌리기 한 번
        doc.setText("a1 a2 a3")
        pump(0.05)
        let q = try! SearchQuery(find: #"a(\d)"#, options: SearchOptions(mode: .regex))
        let n = FindPanelController.replaceAll(in: doc, query: q, replacement: #"b\1"#, range: nil)
        pump(0.05)
        check(n == 3 && doc.textStorage.string == "b1 b2 b3", "정규식 모두 바꾸기", doc.textStorage.string)
        doc.undoManager.undo()
        check(doc.textStorage.string == "a1 a2 a3", "모두 바꾸기 되돌리기", doc.textStorage.string)

        // 4-1. 모두 찾기 → 검색 결과 창 → 결과 줄로 이동
        doc.setText("첫 줄\n둘째 줄 찾을말\n셋째 줄 찾을말 찾을말\n")
        let findQuery = try! SearchQuery(find: "찾을말", options: SearchOptions())
        let group = FindPanelController.findAll(in: doc, query: findQuery)
        check(group.lines.count == 2 && group.hitCount == 3, "모두 찾기: 2줄 3건", "\(group.lines.count) \(group.hitCount)")
        c.showSearchResults(query: "찾을말", groups: [group], searchedCount: 1)
        check(!c.resultsPanel.isHidden, "검색 결과 창 표시")
        let resultText = c.resultsPanel.resultText as NSString
        let lineRange = resultText.range(of: "줄 3: ")
        check(lineRange.location != NSNotFound, "결과에 '줄 3' 표시", c.resultsPanel.resultText)
        doc.select(NSRange(location: 0, length: 0))
        c.resultsPanel.open(at: lineRange.location + 2)
        check(doc.textView.selectedRange() == NSRange(location: 18, length: 3), "결과 줄 더블클릭 → 해당 위치 선택",
              "\(doc.textView.selectedRange())")
        c.hideSearchResults()

        // 5. 문법 강조 (임시 속성) 적용
        doc.language = Languages.byID("java")!
        doc.setText("int x = 1; // 주석")
        pump(0.6)
        let commentColor = doc.layoutManager.temporaryAttribute(.foregroundColor, atCharacterIndex: 13, effectiveRange: nil)
        check(commentColor != nil, "문법 강조 색 적용")
        check(doc.textStorage.attribute(.foregroundColor, at: 13, effectiveRange: nil) as? NSColor == Theme.editorText,
              "문법 강조가 텍스트 저장소를 바꾸지 않음")

        // 6. 세션 저장 → 새 창에서 복원 (저장 안 한 내용 포함)
        doc.language = Languages.plain
        doc.setText("저장 안 한 첫 번째 탭\n둘째 줄")
        doc.isDirty = true
        doc.needsBackup = true
        tv.setSelectedRange(NSRange(location: 5, length: 2))
        c.newDocument(nil)
        let second = c.activeDocument!
        second.textView.insertText("두 번째 탭 😀", replacementRange: none)

        let filePath = dir.appendingPathComponent("윈도우파일.txt")
        let cp949Bytes = "윈도우에서 만든 파일\r\n둘째 줄\r\n".data(using: .cp949)!
        try! cp949Bytes.write(to: filePath)
        c.open(urls: [filePath])
        let fileDoc = c.activeDocument!
        check(fileDoc.encoding == .cp949 && fileDoc.lineEnding == .crlf, "EUC-KR/CRLF 파일 자동 인식",
              "\(fileDoc.encoding) \(fileDoc.lineEnding)")
        check(fileDoc.textStorage.string == "윈도우에서 만든 파일\n둘째 줄\n", "EUC-KR 파일 내용")

        c.activate(0)
        c.saveSession(synchronously: true)

        let restored = MainWindowController(store: store)
        restored.restoreSession()
        let texts = restored.documents.map { $0.textStorage.string }
        check(restored.documents.count == 3, "탭 3개 복원", "\(restored.documents.count)")
        check(texts.first == "저장 안 한 첫 번째 탭\n둘째 줄", "저장 안 한 내용 복원", texts.first ?? "")
        check(texts.dropFirst().first == "두 번째 탭 😀", "두 번째 새 탭 복원", texts.dropFirst().first ?? "")
        check(restored.documents.first?.isDirty == true, "수정됨 상태 복원")
        check(restored.documents.map(\.untitledName) == ["new 1", "new 2", nil], "탭 이름 복원",
              "\(restored.documents.map(\.untitledName))")
        check(restored.documents.last?.fileURL?.path == filePath.path && restored.documents.last?.encoding == .cp949,
              "파일 탭 복원 (경로, 인코딩)")
        check(restored.activeDocument?.id == doc.id, "활성 탭 복원")
        check(restored.documents.first?.textView.selectedRange() == NSRange(location: 5, length: 2), "커서 위치 복원",
              "\(String(describing: restored.documents.first?.textView.selectedRange()))")

        // 7. EUC-KR 파일 편집 후 저장 → 인코딩/줄바꿈 유지
        let rf = restored.documents.last!
        rf.textView.setSelectedRange(NSRange(location: rf.length, length: 0))
        rf.textView.insertText("추가한 줄", replacementRange: none)
        check(restored.save(rf), "EUC-KR 파일 저장")
        let savedBytes = try! Data(contentsOf: filePath)
        check(String(data: savedBytes, encoding: .cp949) == "윈도우에서 만든 파일\r\n둘째 줄\r\n추가한 줄", "EUC-KR + CRLF 유지해서 저장",
              String(data: savedBytes, encoding: .cp949)?.debugDescription ?? "decode 실패")
        check(!rf.isDirty, "저장 후 수정됨 표시 해제")

        // 8. 저장한 탭의 백업은 정리되고, 닫은 탭은 세션에서 빠진다
        // (저장 안 한 탭은 확인창이 뜨므로 여기서는 수정됨 표시를 지우고 닫는다)
        while restored.documents.count > 1 {
            restored.documents.first!.isDirty = false
            restored.closeDocument(at: 0)
        }
        restored.saveSession(synchronously: true)
        let backups = (try? FileManager.default.contentsOfDirectory(atPath: store.backupDirectory.path)) ?? []
        check(backups.isEmpty, "필요 없는 백업 파일 정리", "\(backups)")
        check(store.load()?.tabs.count == 1, "닫은 탭은 세션에서 제거")

        // 9. 바깥에서 파일이 바뀌면 (수정 안 한 문서는) 자동으로 다시 읽기
        try! "다른 프로그램이 바꿈\r\n".data(using: .cp949)!.write(to: filePath)
        try? FileManager.default.setAttributes([.modificationDate: Date().addingTimeInterval(5)], ofItemAtPath: filePath.path)
        restored.checkExternalChange(rf)
        check(rf.textStorage.string == "다른 프로그램이 바꿈\n", "바깥 변경 자동 반영", rf.textStorage.string.debugDescription)

        // 10. 이미지 붙여넣기 → 이미지 파일 저장 + 링크 줄 + 줄 아래 이미지 공간 → 저장하면 문서 옆으로 복사
        restored.newDocument(nil)
        let idoc = restored.activeDocument!
        idoc.setText("위\n아래")
        idoc.select(NSRange(location: 1, length: 0))
        let picture = NSImage(size: NSSize(width: 200, height: 120), flipped: false) { r in
            NSColor.systemBlue.setFill()
            r.fill()
            return true
        }
        let pb = NSPasteboard(name: NSPasteboard.Name("notepadplus-selftest-\(UUID().uuidString)"))
        pb.clearContents()
        pb.writeObjects([picture])
        check(idoc.textView.readSelection(from: pb, type: .tiff), "이미지 붙여넣기")
        pb.releaseGlobally()
        let itext = idoc.textStorage.string
        let ilinks = ImageLinks.links(in: idoc.nsString)
        check(ilinks.count == 1 && itext.hasPrefix("위\n![](") && itext.hasSuffix(")\n아래"), "이미지 링크를 따로 한 줄로 넣음", itext)
        let ipath = ilinks.first?.path ?? ""
        check(FileManager.default.fileExists(atPath: ipath) && ipath.hasPrefix(store.directory.path),
              "저장 안 한 문서의 이미지는 세션 폴더에", ipath)
        let ilm = idoc.layoutManager
        ilm.ensureLayout(for: idoc.textContainer)
        let ifrag = ilm.lineFragmentRect(forGlyphAt: ilm.glyphIndexForCharacter(at: ilinks.first?.range.location ?? 0),
                                         effectiveRange: nil)
        let linkStart = ilinks.first?.range.location ?? 0
        let linkEnd = NSMaxRange(ilinks.first?.range ?? NSRange(location: 0, length: 0))
        let collapsed = ilm.lineFragmentRect(forGlyphAt: ilm.glyphIndexForCharacter(at: linkEnd), effectiveRange: nil)
        check(collapsed.height >= 120 && collapsed.height < ilm.fixedLineHeight + 120, "커서 없는 링크 줄은 접고 이미지만", "\(collapsed.height)")
        check(ilm.propertyForGlyph(at: ilm.glyphIndexForCharacter(at: linkStart + 4)) == .null, "커서 없으면 경로 글자 숨김")
        idoc.select(NSRange(location: linkStart + 3, length: 0))
        ilm.ensureLayout(for: idoc.textContainer)
        let revealed = ilm.lineFragmentRect(forGlyphAt: ilm.glyphIndexForCharacter(at: linkStart), effectiveRange: nil)
        check(ilm.propertyForGlyph(at: ilm.glyphIndexForCharacter(at: linkStart + 4)) != .null
              && revealed.height >= ilm.fixedLineHeight + 120, "커서가 그 줄에 오면 경로 표시", "\(revealed.height)")
        let caretRect = idoc.textView.firstRect(forCharacterRange: NSRange(location: linkStart + 3, length: 0), actualRange: nil)
        check(caretRect.height <= ilm.fixedLineHeight + 0.5, "이미지 줄의 입력기 위치는 글자 높이", "\(caretRect)")
        idoc.select(NSRange(location: idoc.length, length: 0))
        ilm.ensureLayout(for: idoc.textContainer)
        check(ilm.propertyForGlyph(at: ilm.glyphIndexForCharacter(at: linkStart + 4)) == .null, "커서가 떠나면 다시 숨김")
        let nextFrag = ilm.lineFragmentRect(forGlyphAt: ilm.glyphIndexForCharacter(at: idoc.length - 1), effectiveRange: nil)
        check(nextFrag.height == ilm.fixedLineHeight, "다른 줄 높이는 그대로", "\(nextFrag.height)")
        let hit = ilm.inlineImage(at: NSPoint(x: ifrag.minX + 40, y: ifrag.minY + ilm.fixedLineHeight + 30))
        check(hit?.image != nil, "이미지 위치 찾기 (더블클릭으로 열기)")
        // 빈 마지막 줄에 붙여넣어도 경로가 남지 않아야 한다 (이전에 겹쳐 보이던 문제)
        restored.newDocument(nil)
        let endDoc = restored.activeDocument!
        endDoc.setText("메모\n")
        endDoc.select(NSRange(location: endDoc.length, length: 0))
        let pb2 = NSPasteboard(name: NSPasteboard.Name("notepadplus-selftest-\(UUID().uuidString)"))
        pb2.clearContents()
        pb2.writeObjects([picture])
        _ = endDoc.textView.readSelection(from: pb2, type: .tiff)
        pb2.releaseGlobally()
        pump(0.05)
        let elm = endDoc.layoutManager
        elm.ensureLayout(for: endDoc.textContainer)
        let eLink = ImageLinks.links(in: endDoc.nsString).first?.range ?? NSRange(location: 0, length: 0)
        let hiddenGlyphs = (eLink.location..<NSMaxRange(eLink)).allSatisfy {
            elm.propertyForGlyph(at: elm.glyphIndexForCharacter(at: $0)) == .null
        }
        check(eLink.length > 0 && hiddenGlyphs, "빈 마지막 줄에 붙여넣어도 경로 숨김", endDoc.textStorage.string)

        // 여러 위치에 붙여넣어도 경로가 남지 않는다: 문서 처음, 줄 가운데, 줄바꿈 없는 끝
        for (text, caret, name) in [("첫줄\n둘째", 0, "문서 처음"), ("가나다\n", 1, "줄 가운데"), ("가나다", 3, "줄바꿈 없는 끝")] {
            endDoc.setText(text)
            endDoc.select(NSRange(location: caret, length: 0))
            let pb3 = NSPasteboard(name: NSPasteboard.Name("notepadplus-selftest-\(UUID().uuidString)"))
            pb3.clearContents()
            pb3.writeObjects([picture])
            _ = endDoc.textView.readSelection(from: pb3, type: .tiff)
            pb3.releaseGlobally()
            pump(0.05)
            elm.ensureLayout(for: endDoc.textContainer)
            let r = ImageLinks.links(in: endDoc.nsString).first?.range ?? NSRange(location: 0, length: 0)
            let allHidden = (r.location..<NSMaxRange(r)).allSatisfy {
                elm.propertyForGlyph(at: elm.glyphIndexForCharacter(at: $0)) == .null
            }
            check(r.length > 0 && allHidden, "\(name)에 붙여넣어도 경로 숨김", endDoc.textStorage.string.debugDescription)
        }

        // 줄바꿈 없는 마지막 줄의 링크는 숨기지 않는다 (이미지를 붙일 줄바꿈 글자가 없어서)
        let tailDoc = restored.makeDocument(text: "글\n\(ImageLinks.markdown(path: ipath))")
        tailDoc.select(NSRange(location: 0, length: 0))
        let tailPara = tailDoc.nsString.paragraphRange(for: NSRange(location: tailDoc.length - 1, length: 0))
        check(tailDoc.layoutManager.hiddenLinkRanges(inParagraph: tailPara).isEmpty, "마지막 줄(줄바꿈 없음) 링크는 그대로 표시")

        idoc.undoManager.undo()
        check(idoc.textStorage.string == "위\n아래", "이미지 붙여넣기 되돌리기", idoc.textStorage.string)
        idoc.undoManager.redo()
        let saveDir = dir.appendingPathComponent("저장 폴더")
        try? FileManager.default.createDirectory(at: saveDir, withIntermediateDirectories: true)
        check(restored.save(idoc, to: saveDir.appendingPathComponent("메모.txt")), "이미지 있는 문서 저장")
        let savedLink = ImageLinks.links(in: idoc.nsString).first?.path ?? ""
        check(savedLink.hasPrefix("images/image-") && FileManager.default.fileExists(atPath: saveDir.appendingPathComponent(savedLink).path),
              "저장하면 이미지를 문서 옆 images/ 로 복사하고 상대 경로로", savedLink)
        let savedText = (try? String(contentsOf: saveDir.appendingPathComponent("메모.txt"), encoding: .utf8)) ?? ""
        check(savedText == "위\n![](\(savedLink))\n아래", "파일에는 텍스트(링크)만 저장", savedText)
        ilm.ensureLayout(for: idoc.textContainer)
        let afterSave = ilm.lineFragmentRect(forGlyphAt: ilm.glyphIndexForCharacter(at: 3), effectiveRange: nil)
        check(afterSave.height >= 120, "저장 후에도 이미지 표시", "\(afterSave.height)")

        // 이미지 줄 바로 다음 줄에서 한글 조합 (조합 중에도 이미지 공간 유지)
        let afterImage = (idoc.nsString.range(of: "\n아래")).location + 1
        idoc.select(NSRange(location: afterImage, length: 0))
        compose(idoc.textView, ["ㅎ", "하", "한"])
        ilm.ensureLayout(for: idoc.textContainer)
        let duringCompose = ilm.lineFragmentRect(forGlyphAt: ilm.glyphIndexForCharacter(at: 3), effectiveRange: nil)
        idoc.textView.insertText("한", replacementRange: none)
        check(idoc.textStorage.string.hasSuffix(")\n한아래") && duringCompose.height >= 120,
              "이미지 아래 줄에서 한글 조합", idoc.textStorage.string)

        print(failures == 0 ? "\n모든 점검 통과" : "\n실패 \(failures)개")
        return failures == 0 ? 0 : 1
    }

    /// 개발용 화면 확인: 파일을 화면 밖 창에 열고 창 내용을 PNG로 저장한다.
    static func render(file: URL, to output: URL, caret: Int? = nil) -> Int32 {
        let app = NSApplication.shared
        app.setActivationPolicy(.prohibited)
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("notepadplus-render-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: dir) }
        let c = MainWindowController(store: SessionStore(directory: dir))
        c.restoreSession()
        c.window?.setFrame(NSRect(x: -5000, y: -5000, width: 1000, height: 760), display: false)
        c.open(urls: [file])
        if let doc = c.activeDocument {
            doc.select(NSRange(location: min(caret ?? doc.length, doc.length), length: 0))
        }
        pump(0.8)
        guard let view = c.window?.contentView, let rep = view.bitmapImageRepForCachingDisplay(in: view.bounds) else { return 1 }
        view.cacheDisplay(in: view.bounds, to: rep)
        guard let png = rep.representation(using: .png, properties: [:]), (try? png.write(to: output)) != nil else { return 1 }
        print(output.path)
        return 0
    }
}
