import Foundation

public enum SearchMode: String, Codable, CaseIterable, Sendable {
    /// 입력한 그대로 찾기
    case normal
    /// \n \t \r \0 \\ \xHH \uHHHH 를 해석해서 찾기
    case extended
    /// 정규식
    case regex
}

public struct SearchOptions: Equatable, Sendable {
    public var matchCase = false
    public var wholeWord = false
    public var mode: SearchMode = .normal
    public var dotMatchesNewline = false

    public init(matchCase: Bool = false, wholeWord: Bool = false, mode: SearchMode = .normal, dotMatchesNewline: Bool = false) {
        self.matchCase = matchCase
        self.wholeWord = wholeWord
        self.mode = mode
        self.dotMatchesNewline = dotMatchesNewline
    }
}

public enum SearchError: Error, LocalizedError, Equatable {
    case emptyPattern
    case invalidRegex(String)

    public var errorDescription: String? {
        switch self {
        case .emptyPattern: return "찾을 내용을 입력하세요."
        case .invalidRegex(let msg): return "정규식 오류: \(msg)"
        }
    }
}

/// 검색어와 옵션을 NSRegularExpression 하나로 만든 것. 모든 검색 모드가 같은 엔진을 쓴다.
public struct SearchQuery {
    public let regex: NSRegularExpression
    public let options: SearchOptions

    static let boundsOptions: NSRegularExpression.MatchingOptions = [.withTransparentBounds, .withoutAnchoringBounds]

    public init(find: String, options: SearchOptions) throws {
        guard !find.isEmpty else { throw SearchError.emptyPattern }
        self.options = options

        var pattern: String
        switch options.mode {
        case .normal:
            pattern = NSRegularExpression.escapedPattern(for: LineEnding.normalize(find))
        case .extended:
            pattern = NSRegularExpression.escapedPattern(for: LineEnding.normalize(Self.unescapeExtended(find)))
        case .regex:
            // 편집기 내부 줄바꿈은 LF뿐이므로 윈도우식 \r\n 패턴도 찾히도록 바꿔 준다.
            pattern = find.replacingOccurrences(of: #"\r\n"#, with: #"\n"#)
        }
        if options.wholeWord {
            pattern = #"(?<![\p{L}\p{N}_])(?:"# + pattern + #")(?![\p{L}\p{N}_])"#
        }

        var regexOptions: NSRegularExpression.Options = [.anchorsMatchLines]
        if !options.matchCase { regexOptions.insert(.caseInsensitive) }
        if options.dotMatchesNewline && options.mode == .regex { regexOptions.insert(.dotMatchesLineSeparators) }

        do {
            regex = try NSRegularExpression(pattern: pattern, options: regexOptions)
        } catch {
            throw SearchError.invalidRegex((error as NSError).localizedDescription)
        }
    }

    /// 사용자가 입력한 "바꿀 내용"을 NSRegularExpression 템플릿으로 바꾼다.
    public func template(for replacement: String) -> String {
        switch options.mode {
        case .normal:
            return NSRegularExpression.escapedTemplate(for: LineEnding.normalize(replacement))
        case .extended:
            return NSRegularExpression.escapedTemplate(for: LineEnding.normalize(Self.unescapeExtended(replacement)))
        case .regex:
            return Self.regexTemplate(from: replacement)
        }
    }

    /// location 이후 첫 번째 일치. `excluding`과 같은 범위(빈 일치 반복 방지)는 건너뛴다.
    public func nextMatch(in string: NSString, from location: Int, excluding: NSRange? = nil) -> NSRange? {
        var start = min(max(0, location), string.length)
        while start <= string.length {
            let range = NSRange(location: start, length: string.length - start)
            guard let m = regex.firstMatch(in: string as String, options: Self.boundsOptions, range: range) else {
                return nil
            }
            if let excluding, m.range == excluding {
                start = m.range.length == 0 ? m.range.location + 1 : NSMaxRange(m.range)
                continue
            }
            return m.range
        }
        return nil
    }

    /// location 앞쪽에서 마지막 일치.
    public func previousMatch(in string: NSString, before location: Int, excluding: NSRange? = nil) -> NSRange? {
        let end = min(max(0, location), string.length)
        let matches = regex.matches(in: string as String, options: Self.boundsOptions, range: NSRange(location: 0, length: end))
        return matches.last(where: { $0.range != excluding })?.range
    }

    public func matches(in string: NSString, range: NSRange? = nil) -> [NSTextCheckingResult] {
        let r = range ?? NSRange(location: 0, length: string.length)
        return regex.matches(in: string as String, options: Self.boundsOptions, range: r)
    }

    /// range가 정확히 하나의 일치이면 그 결과를 돌려준다 ("바꾸기" 버튼용).
    public func exactMatch(in string: NSString, range: NSRange) -> NSTextCheckingResult? {
        guard let m = regex.firstMatch(in: string as String, options: Self.boundsOptions.union(.anchored), range: range),
              m.range == range else { return nil }
        return m
    }

    public func replacementString(for match: NSTextCheckingResult, in string: NSString, replacement: String) -> String {
        let s = regex.replacementString(for: match, in: string as String, offset: 0, template: template(for: replacement))
        return LineEnding.normalize(s)
    }

    /// range 안의 모든 일치를 바꾼 결과 문자열과 바꾼 개수.
    public func replaceAll(in string: NSString, range: NSRange? = nil, replacement: String) -> (text: String, count: Int) {
        let target = range ?? NSRange(location: 0, length: string.length)
        let found = matches(in: string, range: target)
        guard !found.isEmpty else { return (string.substring(with: target), 0) }
        let tmpl = template(for: replacement)
        let out = NSMutableString()
        var last = target.location
        for m in found {
            out.append(string.substring(with: NSRange(location: last, length: m.range.location - last)))
            out.append(regex.replacementString(for: m, in: string as String, offset: 0, template: tmpl))
            last = NSMaxRange(m.range)
        }
        out.append(string.substring(with: NSRange(location: last, length: NSMaxRange(target) - last)))
        return (LineEnding.normalize(out as String), found.count)
    }

    // MARK: - 이스케이프 처리

    /// 확장 모드: \n \r \t \0 \\ \xHH \uHHHH 를 실제 문자로 바꾼다.
    public static func unescapeExtended(_ s: String) -> String {
        let chars = Array(s)
        var out = ""
        var i = 0
        while i < chars.count {
            let c = chars[i]
            guard c == "\\", i + 1 < chars.count else {
                out.append(c)
                i += 1
                continue
            }
            let n = chars[i + 1]
            switch n {
            case "n": out.append("\n"); i += 2
            case "r": out.append("\r"); i += 2
            case "t": out.append("\t"); i += 2
            case "0": out.append("\u{0}"); i += 2
            case "\\": out.append("\\"); i += 2
            case "x", "u":
                let digits = n == "x" ? 2 : 4
                let hex = String(chars[min(i + 2, chars.count)..<min(i + 2 + digits, chars.count)])
                if hex.count == digits, let v = UInt32(hex, radix: 16), let scalar = Unicode.Scalar(v) {
                    out.unicodeScalars.append(scalar)
                    i += 2 + digits
                } else {
                    out.append(c)
                    i += 1
                }
            default:
                out.append(c)
                i += 1
            }
        }
        return out
    }

    /// 정규식 모드의 바꿀 내용: \1 → $1, \n → 줄바꿈, \t → 탭. $1 도 그대로 쓸 수 있다.
    public static func regexTemplate(from replacement: String) -> String {
        let chars = Array(replacement)
        var out = ""
        var i = 0
        while i < chars.count {
            let c = chars[i]
            guard c == "\\", i + 1 < chars.count else {
                out.append(c)
                i += 1
                continue
            }
            let n = chars[i + 1]
            switch n {
            case "n": out.append("\n")
            case "r": out.append("\r")
            case "t": out.append("\t")
            case "0"..."9": out.append("$"); out.append(n)
            default: out.append("\\"); out.append(n)
            }
            i += 2
        }
        return out
    }
}
