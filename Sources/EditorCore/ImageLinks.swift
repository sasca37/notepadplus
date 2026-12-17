import Foundation

/// 본문 속 마크다운 이미지 링크 `![설명](경로)`.
/// 파일은 텍스트 그대로 두고, 편집기는 이 링크가 있는 줄 아래에 이미지를 그려서 보여 준다.
public struct ImageLink: Equatable {
    /// `![...](...)` 전체
    public let range: NSRange
    /// 괄호 안 경로 부분 (`<...>`로 감쌌으면 꺾쇠 포함)
    public let pathRange: NSRange
    /// 꺾쇠를 벗긴 경로
    public let path: String
}

public enum ImageLinks {
    private static let regex = try! NSRegularExpression(pattern: #"!\[[^\]\n]*\]\((<[^>\n]+>|[^)\s]+)\)"#)

    /// 이 정도 이상 긴 줄은 이미지 링크를 찾지 않는다 (아주 긴 한 줄짜리 파일 대비)
    public static let maxScanLength = 4096

    public static func links(in s: NSString, range: NSRange? = nil) -> [ImageLink] {
        let r = range ?? NSRange(location: 0, length: s.length)
        guard r.length > 0, s.range(of: "![", options: .literal, range: r).location != NSNotFound else { return [] }
        return regex.matches(in: s as String, range: r).map { m in
            let pr = m.range(at: 1)
            var path = s.substring(with: pr)
            if path.hasPrefix("<"), path.hasSuffix(">") { path = String(path.dropFirst().dropLast()) }
            return ImageLink(range: m.range, pathRange: pr, path: path)
        }
    }

    /// 마크다운 링크 문자열. 공백이 있는 경로는 CommonMark 규칙대로 꺾쇠로 감싼다.
    public static func markdown(path: String, alt: String = "") -> String {
        "![\(alt)](\(linkTarget(path)))"
    }

    static func linkTarget(_ path: String) -> String {
        path.contains(where: { $0 == " " || $0 == ")" || $0 == "(" }) ? "<\(path)>" : path
    }

    /// 링크 경로 → 파일 위치. 상대 경로는 문서가 있는 폴더 기준. 인터넷 주소는 지원하지 않는다.
    public static func resolve(_ path: String, base: URL?) -> URL? {
        if path.hasPrefix("http://") || path.hasPrefix("https://") || path.hasPrefix("data:") { return nil }
        if path.hasPrefix("file://") { return URL(string: path)?.standardizedFileURL }
        let decoded = path.removingPercentEncoding ?? path
        if decoded.hasPrefix("/") { return URL(fileURLWithPath: decoded).standardizedFileURL }
        if decoded.hasPrefix("~/") { return URL(fileURLWithPath: (decoded as NSString).expandingTildeInPath).standardizedFileURL }
        guard let base else { return nil }
        return base.appendingPathComponent(decoded).standardizedFileURL
    }

    /// `폴더/name.png`가 이미 있으면 `name-2.png`, `name-3.png` …
    public static func uniqueURL(in dir: URL, name: String, fileManager: FileManager = .default) -> URL {
        let ext = (name as NSString).pathExtension
        let stem = (name as NSString).deletingPathExtension
        var candidate = dir.appendingPathComponent(name)
        var n = 2
        while fileManager.fileExists(atPath: candidate.path) {
            candidate = dir.appendingPathComponent(ext.isEmpty ? "\(stem)-\(n)" : "\(stem)-\(n).\(ext)")
            n += 1
        }
        return candidate
    }

    /// 붙여넣은 이미지 파일 이름: image-20261218-103012.png
    public static func pastedImageName(date: Date = Date(), ext: String = "png") -> String {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.dateFormat = "yyyyMMdd-HHmmss"
        return "image-\(f.string(from: date)).\(ext)"
    }

    public struct Replacement: Equatable {
        public let range: NSRange
        public let text: String
    }

    /// 문서를 새 위치에 저장할 때 이미지가 따라가도록 한다.
    /// - 아직 저장 안 한 문서에 붙여넣은 이미지(세션 폴더에 있음)
    /// - 상대 경로 이미지인데 문서 폴더가 바뀐 경우
    /// 를 새 문서 폴더의 `images/`로 복사하고, 고쳐야 할 링크 경로 목록을 돌려준다 (뒤에서부터 적용하면 된다).
    public static func relocate(text: NSString, oldBase: URL?, newBase: URL, sessionImages: URL,
                                fileManager: FileManager = .default) -> [Replacement] {
        let newBase = newBase.standardizedFileURL
        let sessionPath = sessionImages.standardizedFileURL.path + "/"
        let imagesDir = newBase.appendingPathComponent("images", isDirectory: true)
        var replacements: [Replacement] = []
        var copied: [String: String] = [:]   // 원본 경로 → 새 상대 경로

        for link in links(in: text) {
            guard let source = resolve(link.path, base: oldBase), fileManager.fileExists(atPath: source.path) else { continue }
            let isRelative = !(link.path.hasPrefix("/") || link.path.hasPrefix("~/") || link.path.hasPrefix("file://"))
            let inSession = source.path.hasPrefix(sessionPath)
            let baseChanged = oldBase?.standardizedFileURL.path != newBase.path
            guard inSession || (isRelative && baseChanged) else { continue }

            // 이미 새 폴더 안에 있는 파일이면 경로만 상대 경로로
            let newPath: String
            if let done = copied[source.path] {
                newPath = done
            } else if source.path.hasPrefix(newBase.path + "/") {
                newPath = String(source.path.dropFirst(newBase.path.count + 1))
            } else {
                try? fileManager.createDirectory(at: imagesDir, withIntermediateDirectories: true)
                var dest = imagesDir.appendingPathComponent(source.lastPathComponent)
                if fileManager.fileExists(atPath: dest.path),
                   !fileManager.contentsEqual(atPath: dest.path, andPath: source.path) {
                    dest = uniqueURL(in: imagesDir, name: source.lastPathComponent, fileManager: fileManager)
                }
                if !fileManager.fileExists(atPath: dest.path) {
                    guard (try? fileManager.copyItem(at: source, to: dest)) != nil else { continue }
                }
                newPath = "images/" + dest.lastPathComponent
            }
            copied[source.path] = newPath
            let target = linkTarget(newPath)
            if text.substring(with: link.pathRange) != target {
                replacements.append(Replacement(range: link.pathRange, text: target))
            }
        }
        return replacements
    }
}
