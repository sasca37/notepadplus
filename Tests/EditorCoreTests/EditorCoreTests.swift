import Foundation
import Testing
@testable import EditorCore

// MARK: - 인코딩 / 줄바꿈

@Suite struct EncodingTests {
    @Test func detectsUTF8() throws {
        let d = try TextFileCodec.decode(Data("안녕 hello\n".utf8))
        #expect(d.encoding == .utf8)
        #expect(d.text == "안녕 hello\n")
        #expect(d.lineEnding == .lf)
    }

    @Test func detectsUTF8BOM() throws {
        let d = try TextFileCodec.decode(Data([0xEF, 0xBB, 0xBF]) + Data("한글".utf8))
        #expect(d.encoding == .utf8BOM)
        #expect(d.text == "한글")
    }

    @Test func detectsCP949AndRoundTrips() throws {
        let original = "윈도우에서 만든 파일\r\n두 번째 줄\r\n"
        let bytes = try #require(original.data(using: .cp949))
        let d = try TextFileCodec.decode(bytes)
        #expect(d.encoding == .cp949)
        #expect(d.lineEnding == .crlf)
        #expect(d.text == "윈도우에서 만든 파일\n두 번째 줄\n")
        let saved = try TextFileCodec.encode(d.text, encoding: d.encoding, lineEnding: d.lineEnding)
        #expect(saved == bytes)
    }

    @Test func detectsUTF16LE() throws {
        let bytes = Data([0xFF, 0xFE]) + "가a\r\nb".data(using: .utf16LittleEndian)!
        let d = try TextFileCodec.decode(bytes)
        #expect(d.encoding == .utf16LE)
        #expect(d.text == "가a\nb")
        #expect(try TextFileCodec.encode(d.text, encoding: .utf16LE, lineEnding: .crlf) == bytes)
    }

    @Test func emojiCannotBeSavedAsCP949() {
        #expect(throws: TextCodecError.cannotEncode(.cp949)) {
            try TextFileCodec.encode("😀", encoding: .cp949, lineEnding: .lf)
        }
    }

    @Test func forcedEncodingReinterprets() throws {
        let bytes = "한글".data(using: .cp949)!
        #expect(throws: TextCodecError.cannotDecode(.utf8)) { try TextFileCodec.decode(bytes, as: .utf8) }
        #expect(try TextFileCodec.decode(bytes, as: .cp949).text == "한글")
    }

    @Test func binaryFallsBackWithoutCrashing() throws {
        let bytes = Data((0..<512).map { UInt8($0 % 256) })
        _ = try TextFileCodec.decode(bytes)
        #expect(TextFileCodec.looksBinary(bytes))
        #expect(!TextFileCodec.looksBinary(Data("plain".utf8)))
    }

    @Test func lineEndings() {
        #expect(LineEnding.detect("a\r\nb") == .crlf)
        #expect(LineEnding.detect("a\rb") == .cr)
        #expect(LineEnding.detect("a\nb\r\n") == .lf)
        #expect(LineEnding.detect("abc") == nil)
        #expect(LineEnding.normalize("a\r\nb\rc\n") == "a\nb\nc\n")
        #expect(LineEnding.crlf.apply(to: "a\nb\n") == "a\r\nb\r\n")
    }
}

// MARK: - 줄 인덱스

@Suite struct LineIndexTests {
    @Test func buildsStarts() {
        let idx = LineIndex("ab\ncd\n\nef" as NSString)
        #expect(idx.starts == [0, 3, 6, 7])
        #expect(idx.lineNumber(at: 0) == 0)
        #expect(idx.lineNumber(at: 2) == 0)
        #expect(idx.lineNumber(at: 3) == 1)
        #expect(idx.lineNumber(at: 9) == 3)
        #expect(idx.range(ofLine: 1, length: 9) == NSRange(location: 3, length: 3))
        #expect(idx.range(ofLine: 3, length: 9) == NSRange(location: 7, length: 2))
    }

    @Test func incrementalUpdatesMatchRebuild() {
        var rng = SystemRandomNumberGenerator()
        let pieces = ["a", "\n", "가나", "\n\n", "xyz\nq", "", "한\n"]
        let s = NSMutableString(string: "hello\nworld\n")
        let idx = LineIndex(s)
        for _ in 0..<2000 {
            let loc = Int.random(in: 0...s.length, using: &rng)
            let len = Int.random(in: 0...min(6, s.length - loc), using: &rng)
            let rep = pieces.randomElement(using: &rng)!
            let oldLen = s.length
            s.replaceCharacters(in: NSRange(location: loc, length: len), with: rep)
            let delta = s.length - oldLen
            idx.update(s, editedRange: NSRange(location: loc, length: (rep as NSString).length), changeInLength: delta)
            #expect(idx.starts == LineIndex(s).starts)
            if idx.starts != LineIndex(s).starts { break }
        }
    }
}

// MARK: - 세션

@Suite struct SessionTests {
    func tempStore() -> SessionStore {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("np-test-\(UUID().uuidString)")
        return SessionStore(directory: dir)
    }

    @Test func saveLoadAndOrphanCleanup() throws {
        let store = tempStore()
        defer { try? FileManager.default.removeItem(at: store.directory) }
        let a = UUID(), b = UUID()
        try store.writeBackup("저장 안 한 내용", named: SessionStore.backupFileName(for: a))
        try store.writeBackup("지워질 백업", named: SessionStore.backupFileName(for: b))
        let state = SessionState(tabs: [
            SessionTab(id: a, filePath: nil, untitledName: "new 1", isDirty: true,
                       backupFile: SessionStore.backupFileName(for: a), encoding: .utf8, lineEnding: .lf,
                       selectionLocation: 3),
            SessionTab(id: UUID(), filePath: "/tmp/x.txt", untitledName: nil, isDirty: false,
                       backupFile: nil, encoding: .cp949, lineEnding: .crlf),
        ], activeTabID: a)
        try store.save(state)

        #expect(store.load() == state)
        #expect(store.readBackup(named: SessionStore.backupFileName(for: a)) == "저장 안 한 내용")
        #expect(store.readBackup(named: SessionStore.backupFileName(for: b)) == nil)
    }

    @Test func missingSessionIsNil() {
        #expect(tempStore().load() == nil)
    }
}

// MARK: - 검색

@Suite struct SearchTests {
    @Test func normalSearchIsLiteralAndCaseInsensitive() throws {
        let q = try SearchQuery(find: "a.b", options: SearchOptions())
        let s = "xA.Bx axb a.b" as NSString
        #expect(q.matches(in: s).map(\.range) == [NSRange(location: 1, length: 3), NSRange(location: 10, length: 3)])
    }

    @Test func wholeWordWorksWithKorean() throws {
        let q = try SearchQuery(find: "한글", options: SearchOptions(wholeWord: true))
        let s = "한글 한글날 (한글)" as NSString
        #expect(q.matches(in: s).count == 2)
    }

    @Test func extendedModeFindsNewlines() throws {
        let q = try SearchQuery(find: #"a\r\nb\t"#, options: SearchOptions(mode: .extended))
        #expect(q.matches(in: "xa\nb\ty" as NSString).count == 1)
    }

    @Test func regexReplaceWithBackslashGroups() throws {
        let q = try SearchQuery(find: #"(\w+)=(\d+)"#, options: SearchOptions(mode: .regex))
        let r = q.replaceAll(in: "a=1, b=22" as NSString, replacement: #"\2:$1\n"#)
        #expect(r.text == "1:a\n, 22:b\n")
        #expect(r.count == 2)
    }

    @Test func regexAnchorsMatchLines() throws {
        let q = try SearchQuery(find: "^x", options: SearchOptions(mode: .regex))
        #expect(q.matches(in: "x\nx\nax" as NSString).count == 2)
    }

    @Test func normalReplacementIsLiteral() throws {
        let q = try SearchQuery(find: "a", options: SearchOptions())
        #expect(q.replaceAll(in: "aXa" as NSString, replacement: "$1\\").text == "$1\\X$1\\")
    }

    @Test func nextAndPreviousWithWrapExclusion() throws {
        let q = try SearchQuery(find: "ab", options: SearchOptions())
        let s = "ab ab ab" as NSString
        #expect(q.nextMatch(in: s, from: 2) == NSRange(location: 3, length: 2))
        #expect(q.nextMatch(in: s, from: 7) == nil)
        #expect(q.previousMatch(in: s, before: 3) == NSRange(location: 0, length: 2))
        // 빈 일치가 같은 자리에서 반복되지 않아야 한다
        let empty = try SearchQuery(find: "^", options: SearchOptions(mode: .regex))
        #expect(empty.nextMatch(in: "a\nb" as NSString, from: 0, excluding: NSRange(location: 0, length: 0)) == NSRange(location: 2, length: 0))
    }

    @Test func replaceInRangeOnly() throws {
        let q = try SearchQuery(find: "a", options: SearchOptions())
        let s = "aaaa" as NSString
        let r = q.replaceAll(in: s, range: NSRange(location: 1, length: 2), replacement: "b")
        #expect(r.text == "bb")
        #expect(r.count == 2)
    }

    @Test func invalidRegexReportsError() {
        #expect(throws: (any Error).self) { try SearchQuery(find: "(", options: SearchOptions(mode: .regex)) }
        #expect(throws: SearchError.emptyPattern) { try SearchQuery(find: "", options: SearchOptions()) }
    }

    @Test func unescapeExtended() {
        #expect(SearchQuery.unescapeExtended(#"a\tb\x41\u AC00\\"#) == "a\tbA\\u AC00\\")
        #expect(SearchQuery.unescapeExtended(#"가"#) == "가")
    }
}

// MARK: - 줄 편집

@Suite struct TextOperationTests {
    func apply(_ s: String, _ e: TextEdit?) -> String {
        guard let e else { return s }
        return (s as NSString).replacingCharacters(in: e.range, with: e.replacement)
    }

    @Test func duplicate() {
        let s = "one\ntwo\nthree"
        #expect(apply(s, TextOperations.duplicateLines(s as NSString, NSRange(location: 5, length: 0))) == "one\ntwo\ntwo\nthree")
        let e = TextOperations.duplicateLines(s as NSString, NSRange(location: 9, length: 0))
        #expect(apply(s, e) == "one\ntwo\nthree\nthree")
        #expect(e.selection.location == 15)
    }

    @Test func delete() {
        let s = "one\ntwo\nthree"
        #expect(apply(s, TextOperations.deleteLines(s as NSString, NSRange(location: 5, length: 0))) == "one\nthree")
        #expect(apply(s, TextOperations.deleteLines(s as NSString, NSRange(location: 10, length: 0))) == "one\ntwo")
        #expect(apply("x", TextOperations.deleteLines("x" as NSString, NSRange(location: 0, length: 0))) == "")
    }

    @Test func move() {
        let s = "one\ntwo\nthree"
        #expect(apply(s, TextOperations.moveLines(s as NSString, NSRange(location: 5, length: 0), up: true)) == "two\none\nthree")
        #expect(apply(s, TextOperations.moveLines(s as NSString, NSRange(location: 5, length: 0), up: false)) == "one\nthree\ntwo")
        #expect(apply(s, TextOperations.moveLines(s as NSString, NSRange(location: 9, length: 0), up: true)) == "one\nthree\ntwo")
        #expect(TextOperations.moveLines(s as NSString, NSRange(location: 0, length: 0), up: true) == nil)
        #expect(TextOperations.moveLines(s as NSString, NSRange(location: 9, length: 0), up: false) == nil)
    }

    @Test func blockExcludesLineWhereSelectionEndsAtStart() {
        let s = "a\nb\nc" as NSString
        #expect(TextOperations.lineBlock(s, NSRange(location: 0, length: 2)) == NSRange(location: 0, length: 2))
    }

    @Test func indentOutdent() {
        let s = "a\n\n  b\n"
        let e = TextOperations.indent(s as NSString, NSRange(location: 0, length: 6), unit: "\t")
        #expect(apply(s, e) == "\ta\n\n\t  b\n")
        let back = apply(s, e)
        #expect(apply(back, TextOperations.outdent(back as NSString, NSRange(location: 0, length: 8), tabWidth: 4)) == "a\n\n  b\n")
    }

    @Test func toggleComment() {
        let s = "  foo\n    bar\n"
        let on = apply(s, TextOperations.toggleComment(s as NSString, NSRange(location: 0, length: 12), prefix: "// "))
        #expect(on == "  // foo\n  //   bar\n")
        let off = apply(on, TextOperations.toggleComment(on as NSString, NSRange(location: 0, length: 18), prefix: "// "))
        #expect(off == s)
        let html = apply("x", TextOperations.toggleComment("x" as NSString, NSRange(location: 0, length: 0), prefix: "<!-- ", suffix: " -->"))
        #expect(html == "<!-- x -->")
        #expect(apply(html, TextOperations.toggleComment(html as NSString, NSRange(location: 0, length: 0), prefix: "<!-- ", suffix: " -->")) == "x")
    }

    @Test func lineTransforms() {
        let s = "b\na\n\nb  \n"
        #expect(apply(s, TextOperations.transformLines(s as NSString, NSRange(location: 0, length: 0), .sortAscending)) == "\na\nb\nb  \n")
        #expect(apply(s, TextOperations.transformLines(s as NSString, NSRange(location: 0, length: 0), .removeEmptyLines)) == "b\na\nb  \n")
        #expect(apply(s, TextOperations.transformLines(s as NSString, NSRange(location: 0, length: 0), .trimTrailingWhitespace)) == "b\na\n\nb\n")
        let d = "x\ny\nx\n"
        #expect(apply(d, TextOperations.transformLines(d as NSString, NSRange(location: 0, length: 0), .removeDuplicates)) == "x\ny\n")
    }

    @Test func visualColumnCountsTabs() {
        #expect(TextOperations.visualColumn("\tab" as NSString, at: 2, lineStart: 0, tabWidth: 4) == 5)
    }
}

// MARK: - 문법 강조

@Suite struct LanguageTests {
    @Test func everyRuleIsOneCaptureGroup() {
        for lang in Languages.all {
            if let t = lang.tokenizer {
                #expect(t.regex.numberOfCaptureGroups == t.ruleCount, "\(lang.id)")
            }
        }
    }

    @Test func detectByName() {
        #expect(Languages.detect(fileName: "a.JAVA").id == "java")
        #expect(Languages.detect(fileName: "Dockerfile").id == "dockerfile")
        #expect(Languages.detect(fileName: "server.log").id == "log")
        #expect(Languages.detect(fileName: "README").id == "text")
        #expect(Languages.detect(fileName: ".env.local").id == "ini")
    }

    @Test func commentInsideStringIsString() throws {
        let java = try #require(Languages.byID("java")?.tokenizer)
        let src = #"String s = "// not comment"; // real"# as NSString
        let toks = java.tokens(in: src)
        let kinds = toks.map { ($0.kind, src.substring(with: $0.range)) }
        #expect(kinds.contains { $0.0 == .string && $0.1 == #""// not comment""# })
        #expect(kinds.contains { $0.0 == .comment && $0.1 == "// real" })
        #expect(kinds.contains { $0.0 == .keyword || $0.0 == .type })
    }

    @Test func sqlKeywordsAreCaseInsensitive() throws {
        let sql = try #require(Languages.byID("sql")?.tokenizer)
        let toks = sql.tokens(in: "SELECT * from t -- 주석" as NSString)
        #expect(toks.filter { $0.kind == .keyword }.count == 2)
        #expect(toks.contains { $0.kind == .comment })
    }

    @Test func tokenizesLargeInputQuickly() throws {
        let js = try #require(Languages.byID("javascript")?.tokenizer)
        let line = "const x = foo(\"bar\", 42); // 주석 comment\n"
        let big = String(repeating: line, count: 20_000) as NSString
        let start = Date()
        let toks = js.tokens(in: big)
        #expect(toks.count >= 80_000)
        #expect(Date().timeIntervalSince(start) < 3)
    }
}

// MARK: - 이미지 링크

@Suite struct ImageLinkTests {
    @Test func parsesLinks() {
        let s = "앞 ![](images/a.png) 뒤\n![캡처](<My Folder/b c.png>)\n그냥 [링크](x.png)" as NSString
        let links = ImageLinks.links(in: s)
        #expect(links.map(\.path) == ["images/a.png", "My Folder/b c.png"])
        #expect(s.substring(with: links[1].pathRange) == "<My Folder/b c.png>")
    }

    @Test func markdownWrapsPathsWithSpaces() {
        #expect(ImageLinks.markdown(path: "images/a.png") == "![](images/a.png)")
        #expect(ImageLinks.markdown(path: "/Users/x/Application Support/a.png") == "![](</Users/x/Application Support/a.png>)")
    }

    @Test func resolvesPaths() {
        let base = URL(fileURLWithPath: "/tmp/docs")
        #expect(ImageLinks.resolve("images/a.png", base: base)?.path == "/tmp/docs/images/a.png")
        #expect(ImageLinks.resolve("/abs/a.png", base: base)?.path == "/abs/a.png")
        #expect(ImageLinks.resolve("images/a%20b.png", base: base)?.path == "/tmp/docs/images/a b.png")
        #expect(ImageLinks.resolve("https://x.com/a.png", base: base) == nil)
        #expect(ImageLinks.resolve("a.png", base: nil) == nil)
    }

    @Test func uniqueNames() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("imglinks-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        try Data([1]).write(to: dir.appendingPathComponent("a.png"))
        #expect(ImageLinks.uniqueURL(in: dir, name: "a.png").lastPathComponent == "a-2.png")
        #expect(ImageLinks.uniqueURL(in: dir, name: "b.png").lastPathComponent == "b.png")
    }

    /// 저장 안 한 문서의 이미지(세션 폴더)와, 다른 폴더로 "다른 이름으로 저장"할 때의 상대 경로 이미지가 따라간다
    @Test func relocateCopiesImagesNextToDocument() throws {
        let fm = FileManager.default
        let root = fm.temporaryDirectory.appendingPathComponent("relocate-\(UUID().uuidString)")
        let session = root.appendingPathComponent("session/images")
        let oldDir = root.appendingPathComponent("old")
        let newDir = root.appendingPathComponent("new folder")
        for d in [session, oldDir.appendingPathComponent("images"), newDir] {
            try fm.createDirectory(at: d, withIntermediateDirectories: true)
        }
        defer { try? fm.removeItem(at: root) }
        try Data([1, 2]).write(to: session.appendingPathComponent("s.png"))
        try Data([3, 4]).write(to: oldDir.appendingPathComponent("images/r.png"))

        let text = """
        \(ImageLinks.markdown(path: session.appendingPathComponent("s.png").path))
        ![](images/r.png)
        ![](images/missing.png)
        ![](https://example.com/x.png)
        """ as NSString
        let reps = ImageLinks.relocate(text: text, oldBase: oldDir, newBase: newDir, sessionImages: session)
        #expect(reps.count == 1)   // 상대 경로는 글자가 그대로(images/r.png)라 파일만 복사
        #expect(reps.first?.text == "images/s.png")
        #expect(fm.fileExists(atPath: newDir.appendingPathComponent("images/s.png").path))
        #expect(fm.fileExists(atPath: newDir.appendingPathComponent("images/r.png").path))

        // 같은 폴더에 다시 저장하면 할 일이 없다
        let again = ImageLinks.relocate(text: "![](images/r.png)" as NSString, oldBase: newDir, newBase: newDir, sessionImages: session)
        #expect(again.isEmpty)
    }
}
