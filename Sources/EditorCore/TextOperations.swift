import Foundation

/// 텍스트 한 번 바꾸기: range를 replacement로 바꾸고 selection을 선택한다.
public struct TextEdit: Equatable, Sendable {
    public var range: NSRange
    public var replacement: String
    public var selection: NSRange

    public init(range: NSRange, replacement: String, selection: NSRange) {
        self.range = range
        self.replacement = replacement
        self.selection = selection
    }
}

/// 줄 단위 편집 기능들. 모두 순수 함수라서 테스트하기 쉽다.
public enum TextOperations {
    /// 선택 영역이 걸친 줄 전체 범위 (마지막 줄의 "\n" 포함).
    /// 선택이 다음 줄 맨 앞에서 끝나면 그 줄은 포함하지 않는다.
    public static func lineBlock(_ s: NSString, _ sel: NSRange) -> NSRange {
        let start = s.lineRange(for: NSRange(location: sel.location, length: 0)).location
        let lastChar = sel.length > 0 ? NSMaxRange(sel) - 1 : sel.location
        let end = NSMaxRange(s.lineRange(for: NSRange(location: min(lastChar, s.length), length: 0)))
        return NSRange(location: start, length: end - start)
    }

    /// 선택 영역 안에 줄바꿈이 있으면 여러 줄 선택으로 본다.
    public static func spansMultipleLines(_ s: NSString, _ sel: NSRange) -> Bool {
        sel.length > 0 && s.range(of: "\n", options: .literal, range: sel).location != NSNotFound
    }

    private static func shift(_ r: NSRange, by d: Int) -> NSRange {
        NSRange(location: max(0, r.location + d), length: r.length)
    }

    // MARK: - 줄 복제 / 삭제 / 이동

    public static func duplicateLines(_ s: NSString, _ sel: NSRange) -> TextEdit {
        let block = lineBlock(s, sel)
        let text = s.substring(with: block)
        if text.hasSuffix("\n") {
            return TextEdit(range: NSRange(location: NSMaxRange(block), length: 0), replacement: text,
                            selection: shift(sel, by: (text as NSString).length))
        }
        // 마지막 줄 (뒤에 줄바꿈 없음)
        return TextEdit(range: NSRange(location: NSMaxRange(block), length: 0), replacement: "\n" + text,
                        selection: shift(sel, by: (text as NSString).length + 1))
    }

    public static func deleteLines(_ s: NSString, _ sel: NSRange) -> TextEdit {
        var range = lineBlock(s, sel)
        let text = s.substring(with: range)
        if !text.hasSuffix("\n"), range.location > 0 {
            // 마지막 줄을 지우면 앞 줄의 줄바꿈도 지운다
            range = NSRange(location: range.location - 1, length: range.length + 1)
            let prevStart = s.lineRange(for: NSRange(location: range.location, length: 0)).location
            return TextEdit(range: range, replacement: "", selection: NSRange(location: prevStart, length: 0))
        }
        return TextEdit(range: range, replacement: "", selection: NSRange(location: range.location, length: 0))
    }

    public static func moveLines(_ s: NSString, _ sel: NSRange, up: Bool) -> TextEdit? {
        let block = lineBlock(s, sel)
        let blockText = s.substring(with: block)
        if up {
            guard block.location > 0 else { return nil }
            let prev = s.lineRange(for: NSRange(location: block.location - 1, length: 0))
            let prevText = s.substring(with: prev)
            let combined = NSRange(location: prev.location, length: NSMaxRange(block) - prev.location)
            let replacement = blockText.hasSuffix("\n")
                ? blockText + prevText
                : blockText + "\n" + String(prevText.dropLast())
            return TextEdit(range: combined, replacement: replacement, selection: shift(sel, by: -(prevText as NSString).length))
        } else {
            let nextStart = NSMaxRange(block)
            guard nextStart < s.length, blockText.hasSuffix("\n") else { return nil }
            let next = s.lineRange(for: NSRange(location: nextStart, length: 0))
            let nextText = s.substring(with: next)
            let combined = NSRange(location: block.location, length: NSMaxRange(next) - block.location)
            if nextText.hasSuffix("\n") {
                return TextEdit(range: combined, replacement: nextText + blockText,
                                selection: shift(sel, by: (nextText as NSString).length))
            }
            return TextEdit(range: combined, replacement: nextText + "\n" + String(blockText.dropLast()),
                            selection: shift(sel, by: (nextText as NSString).length + 1))
        }
    }

    // MARK: - 들여쓰기

    public static func indent(_ s: NSString, _ sel: NSRange, unit: String) -> TextEdit {
        let block = lineBlock(s, sel)
        let lines = splitKeepingTerminators(s.substring(with: block))
        let out = lines.map { $0.trimmingCharacters(in: .newlines).isEmpty ? $0 : unit + $0 }.joined()
        return TextEdit(range: block, replacement: out, selection: NSRange(location: block.location, length: (out as NSString).length))
    }

    public static func outdent(_ s: NSString, _ sel: NSRange, tabWidth: Int) -> TextEdit? {
        let block = lineBlock(s, sel)
        let lines = splitKeepingTerminators(s.substring(with: block))
        var changed = false
        let out = lines.map { line -> String in
            if line.hasPrefix("\t") { changed = true; return String(line.dropFirst()) }
            var n = 0
            for c in line { if c == " " && n < tabWidth { n += 1 } else { break } }
            if n > 0 { changed = true }
            return String(line.dropFirst(n))
        }.joined()
        guard changed else { return nil }
        if sel.length == 0 {
            // 커서만 있을 때는 커서 위치를 유지
            let removed = (s.substring(with: block) as NSString).length - (out as NSString).length
            let newLoc = max(block.location, sel.location - removed)
            return TextEdit(range: block, replacement: out, selection: NSRange(location: newLoc, length: 0))
        }
        return TextEdit(range: block, replacement: out, selection: NSRange(location: block.location, length: (out as NSString).length))
    }

    // MARK: - 주석

    /// 줄 주석 토글. suffix가 있으면 줄마다 블록 주석으로 감싼다 (HTML, CSS 등).
    public static func toggleComment(_ s: NSString, _ sel: NSRange, prefix: String, suffix: String? = nil) -> TextEdit {
        let block = lineBlock(s, sel)
        let lines = splitKeepingTerminators(s.substring(with: block))
        let bare = prefix.trimmingCharacters(in: .whitespaces)
        let bareSuffix = suffix?.trimmingCharacters(in: .whitespaces)

        func split(_ line: String) -> (indent: Substring, body: Substring, eol: Substring) {
            let eolStart = line.hasSuffix("\n") ? line.index(before: line.endIndex) : line.endIndex
            let content = line[..<eolStart]
            let bodyStart = content.firstIndex(where: { $0 != " " && $0 != "\t" }) ?? content.endIndex
            return (content[..<bodyStart], content[bodyStart...], line[eolStart...])
        }

        let nonEmpty = lines.filter { !split($0).body.isEmpty }
        let allCommented = !nonEmpty.isEmpty && nonEmpty.allSatisfy { split($0).body.hasPrefix(bare) }

        let out: [String]
        if allCommented {
            out = lines.map { line in
                let p = split(line)
                guard !p.body.isEmpty else { return line }
                var body = p.body.dropFirst(p.body.hasPrefix(prefix) ? prefix.count : bare.count)
                if let suffix, let bareSuffix {
                    if body.hasSuffix(suffix) { body = body.dropLast(suffix.count) }
                    else if body.hasSuffix(bareSuffix) { body = body.dropLast(bareSuffix.count) }
                }
                return String(p.indent) + String(body) + String(p.eol)
            }
        } else {
            let minIndent = nonEmpty.map { split($0).indent.count }.min() ?? 0
            out = lines.map { line in
                let p = split(line)
                guard !p.body.isEmpty else { return line }
                let content = String(p.indent) + String(p.body)
                let head = String(content.prefix(minIndent))
                let tail = String(content.dropFirst(minIndent))
                return head + prefix + tail + (suffix ?? "") + String(p.eol)
            }
        }
        let joined = out.joined()
        let newLength = (joined as NSString).length
        if sel.length == 0 {
            let delta = newLength - block.length
            let firstLineDelta = (out.first.map { ($0 as NSString).length } ?? 0) - (lines.first.map { ($0 as NSString).length } ?? 0)
            let loc = min(max(block.location, sel.location + firstLineDelta), block.location + block.length + delta)
            return TextEdit(range: block, replacement: joined, selection: NSRange(location: loc, length: 0))
        }
        return TextEdit(range: block, replacement: joined, selection: NSRange(location: block.location, length: newLength))
    }

    // MARK: - 여러 줄 변환 (정렬, 중복 제거 등)

    public enum LineTransform: Sendable {
        case sortAscending
        case sortDescending
        case removeDuplicates
        case removeEmptyLines
        case trimTrailingWhitespace
        case joinLines
    }

    /// 선택한 줄들(선택이 없으면 문서 전체)에 변환을 적용한다.
    public static func transformLines(_ s: NSString, _ sel: NSRange, _ transform: LineTransform) -> TextEdit? {
        let target = sel.length > 0 ? lineBlock(s, sel) : NSRange(location: 0, length: s.length)
        let text = s.substring(with: target)
        let hadTrailingNewline = text.hasSuffix("\n")
        var lines = (hadTrailingNewline ? String(text.dropLast()) : text)
            .components(separatedBy: "\n")

        switch transform {
        case .sortAscending:
            lines.sort { $0.localizedStandardCompare($1) == .orderedAscending }
        case .sortDescending:
            lines.sort { $0.localizedStandardCompare($1) == .orderedDescending }
        case .removeDuplicates:
            var seen = Set<String>()
            lines = lines.filter { seen.insert($0).inserted }
        case .removeEmptyLines:
            lines = lines.filter { !$0.trimmingCharacters(in: .whitespaces).isEmpty }
        case .trimTrailingWhitespace:
            lines = lines.map { line in
                var l = Substring(line)
                while let last = l.last, last == " " || last == "\t" { l = l.dropLast() }
                return String(l)
            }
        case .joinLines:
            lines = [lines.enumerated().map { i, l in i == 0 ? l : l.trimmingCharacters(in: .whitespaces) }
                .filter { !$0.isEmpty }
                .joined(separator: " ")]
        }

        var out = lines.joined(separator: "\n")
        if hadTrailingNewline { out += "\n" }
        guard out != text else { return nil }
        let len = (out as NSString).length
        let selection = sel.length > 0
            ? NSRange(location: target.location, length: len)
            : NSRange(location: min(sel.location, target.location + len), length: 0)
        return TextEdit(range: target, replacement: out, selection: selection)
    }

    // MARK: - 도움 함수

    /// "\n"을 각 줄 끝에 붙인 채로 나눈다.
    public static func splitKeepingTerminators(_ text: String) -> [String] {
        var result: [String] = []
        var current = ""
        for c in text {
            current.append(c)
            if c == "\n" {
                result.append(current)
                current = ""
            }
        }
        if !current.isEmpty || result.isEmpty { result.append(current) }
        return result
    }

    /// 커서가 있는 줄의 시작부터 커서까지의 화면상 열 (탭은 tabWidth 단위로 계산).
    public static func visualColumn(_ s: NSString, at location: Int, lineStart: Int, tabWidth: Int) -> Int {
        var col = 0
        var i = lineStart
        while i < location {
            if s.character(at: i) == 9 {
                col += tabWidth - (col % tabWidth)
            } else {
                col += 1
            }
            i += 1
        }
        return col
    }
}
