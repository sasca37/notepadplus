import AppKit
import EditorCore

extension Notification.Name {
    static let editorSettingsChanged = Notification.Name("NotepadPlusEditorSettingsChanged")
}

/// 사용자 설정 (UserDefaults에 저장).
final class Settings {
    static let shared = Settings()

    private let defaults = UserDefaults.standard

    private init() {
        defaults.register(defaults: [
            "fontName": "",
            "fontSize": 13.0,
            "wordWrap": false,
            "showWhitespace": false,
            "showImages": true,
            "showLineNumbers": true,
            "highlightCurrentLine": true,
            "smartHighlight": true,
            "tabWidth": 4,
            "insertSpaces": false,
            "darkMode": false,
            "showToolbar": true,
        ])
    }

    private func changed() {
        NotificationCenter.default.post(name: .editorSettingsChanged, object: nil)
    }

    var fontName: String {
        get { defaults.string(forKey: "fontName") ?? "" }
        set { defaults.set(newValue, forKey: "fontName"); changed() }
    }

    var fontSize: Double {
        get { defaults.double(forKey: "fontSize") }
        set { defaults.set(min(72, max(6, newValue)), forKey: "fontSize"); changed() }
    }

    var wordWrap: Bool {
        get { defaults.bool(forKey: "wordWrap") }
        set { defaults.set(newValue, forKey: "wordWrap"); changed() }
    }

    /// 이미지 링크(![](…)) 줄 아래에 이미지 보여 주기
    var showImages: Bool {
        get { defaults.bool(forKey: "showImages") }
        set { defaults.set(newValue, forKey: "showImages"); changed() }
    }

    var showWhitespace: Bool {
        get { defaults.bool(forKey: "showWhitespace") }
        set { defaults.set(newValue, forKey: "showWhitespace"); changed() }
    }

    var showLineNumbers: Bool {
        get { defaults.bool(forKey: "showLineNumbers") }
        set { defaults.set(newValue, forKey: "showLineNumbers"); changed() }
    }

    var highlightCurrentLine: Bool {
        get { defaults.bool(forKey: "highlightCurrentLine") }
        set { defaults.set(newValue, forKey: "highlightCurrentLine"); changed() }
    }

    var smartHighlight: Bool {
        get { defaults.bool(forKey: "smartHighlight") }
        set { defaults.set(newValue, forKey: "smartHighlight"); changed() }
    }

    var tabWidth: Int {
        get { max(1, defaults.integer(forKey: "tabWidth")) }
        set { defaults.set(newValue, forKey: "tabWidth"); changed() }
    }

    var insertSpaces: Bool {
        get { defaults.bool(forKey: "insertSpaces") }
        set { defaults.set(newValue, forKey: "insertSpaces"); changed() }
    }

    /// Notepad++와 같은 밝은 화면이 기본. 켜면 macOS 다크 모드 색으로 바뀐다.
    var darkMode: Bool {
        get { defaults.bool(forKey: "darkMode") }
        set { defaults.set(newValue, forKey: "darkMode"); applyAppearance(); changed() }
    }

    var showToolbar: Bool {
        get { defaults.bool(forKey: "showToolbar") }
        set { defaults.set(newValue, forKey: "showToolbar"); changed() }
    }

    func applyAppearance() {
        NSApp.appearance = NSAppearance(named: darkMode ? .darkAqua : .aqua)
    }

    /// 기본 글꼴은 Notepad++ 기본값인 Courier New.
    static let defaultFontName = "Courier New"

    var font: NSFont {
        let size = CGFloat(fontSize)
        if !fontName.isEmpty, let f = NSFont(name: fontName, size: size) { return f }
        if let f = NSFont(name: Self.defaultFontName, size: size) { return f }
        return NSFont.monospacedSystemFont(ofSize: size, weight: .regular)
    }

    // MARK: 최근 파일

    var recentFiles: [String] {
        get { defaults.stringArray(forKey: "recentFiles") ?? [] }
        set { defaults.set(newValue, forKey: "recentFiles") }
    }

    func addRecent(_ url: URL) {
        var list = recentFiles.filter { $0 != url.path }
        list.insert(url.path, at: 0)
        recentFiles = Array(list.prefix(20))
    }

    // MARK: 찾기 옵션

    var findOptions: SearchOptions {
        get {
            SearchOptions(
                matchCase: defaults.bool(forKey: "find.matchCase"),
                wholeWord: defaults.bool(forKey: "find.wholeWord"),
                mode: SearchMode(rawValue: defaults.string(forKey: "find.mode") ?? "") ?? .normal,
                dotMatchesNewline: defaults.bool(forKey: "find.dotNewline")
            )
        }
        set {
            defaults.set(newValue.matchCase, forKey: "find.matchCase")
            defaults.set(newValue.wholeWord, forKey: "find.wholeWord")
            defaults.set(newValue.mode.rawValue, forKey: "find.mode")
            defaults.set(newValue.dotMatchesNewline, forKey: "find.dotNewline")
        }
    }

    var findWrapAround: Bool {
        get { defaults.object(forKey: "find.wrap") as? Bool ?? true }
        set { defaults.set(newValue, forKey: "find.wrap") }
    }
}

/// 색. 밝은 화면은 Notepad++ 기본 테마(Default) 값을 따른다.
enum Theme {
    private static func dynamic(_ light: UInt32, _ dark: UInt32, alpha: CGFloat = 1, darkAlpha: CGFloat? = nil) -> NSColor {
        NSColor(name: nil) { appearance in
            let isDark = appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
            return hex(isDark ? dark : light, alpha: isDark ? (darkAlpha ?? alpha) : alpha)
        }
    }

    static func hex(_ v: UInt32, alpha: CGFloat = 1) -> NSColor {
        NSColor(srgbRed: CGFloat((v >> 16) & 0xFF) / 255, green: CGFloat((v >> 8) & 0xFF) / 255,
                blue: CGFloat(v & 0xFF) / 255, alpha: alpha)
    }

    // 편집 영역
    static let editorBackground = dynamic(0xFFFFFF, 0x1E1E1E)
    static let editorText = dynamic(0x000000, 0xDCDCDC)
    static let caret = dynamic(0x000000, 0xFFFFFF)
    static let selection = dynamic(0xC0C0C0, 0x264F78)
    static let currentLine = dynamic(0xE8E8FF, 0x2A2D3A)
    static let smartHighlight = dynamic(0x00FF00, 0x2F7D32, alpha: 0.42, darkAlpha: 0.6)
    static let markHighlight = dynamic(0xFF0000, 0xC03030, alpha: 0.3, darkAlpha: 0.5)
    static let invisible = dynamic(0xB0B0B0, 0x55575E)

    // 줄 번호 여백
    static let gutterBackground = dynamic(0xE4E4E4, 0x252526)
    static let gutterText = dynamic(0x808080, 0x858585)
    static let gutterCurrentText = dynamic(0x808080, 0xC6C6C6)

    // 창 바탕 (툴바, 탭 바, 상태 표시줄)
    static let chrome = dynamic(0xF0F0F0, 0x2B2B2B)
    static let chromeBorder = dynamic(0xC8C8C8, 0x3C3C3C)
    static let chromeText = dynamic(0x000000, 0xD0D0D0)

    // 탭
    static let tabInactive = dynamic(0xE3E3E3, 0x323232)
    static let tabHover = dynamic(0xEDEDED, 0x3A3A3A)
    static let tabActive = dynamic(0xFFFFFF, 0x1E1E1E)
    static let tabActiveTop = dynamic(0xFAAA3C, 0xFAAA3C)
    static let tabInactiveText = dynamic(0x6D6D6D, 0x9A9A9A)
    static let tabBorder = dynamic(0xB4B4B4, 0x444444)
    static let savedIcon = dynamic(0x2F6FD0, 0x5A9BF0)
    static let unsavedIcon = dynamic(0xE0302A, 0xF0605A)
    static let closeHover = dynamic(0xE04343, 0xE04343)

    // 툴바 버튼 (윈도우식 하늘색 강조)
    static let buttonHover = dynamic(0xE5F3FF, 0x3A3D41)
    static let buttonHoverBorder = dynamic(0xCCE8FF, 0x4A4D51)
    static let buttonPressed = dynamic(0xCCE8FF, 0x45494E)
    static let buttonPressedBorder = dynamic(0x99D1FF, 0x5A5E63)

    private static let tokenColors: [TokenKind: NSColor] = [
        .comment: dynamic(0x008000, 0x6A9955),
        .string: dynamic(0x808080, 0xCE9178),
        .number: dynamic(0xFF8000, 0xB5CEA8),
        .keyword: dynamic(0x0000FF, 0x569CD6),
        .type: dynamic(0x8000FF, 0x4EC9B0),
        .tag: dynamic(0x0000FF, 0x569CD6),
        .attribute: dynamic(0xFF0000, 0x9CDCFE),
        .value: dynamic(0x8000FF, 0xCE9178),
        .preprocessor: dynamic(0x804000, 0xC586C0),
        .heading: dynamic(0x0000FF, 0x4FC1FF),
        .error: dynamic(0xFF0000, 0xF14C4C),
        .warning: dynamic(0xC06000, 0xE5B000),
        .operator: dynamic(0x000080, 0xD4D4D4),
    ]

    /// Notepad++ 기본 테마에서 굵게 표시하는 종류
    static let boldKinds: Set<TokenKind> = [.keyword, .operator, .value, .heading]

    static func color(for kind: TokenKind) -> NSColor {
        tokenColors[kind] ?? editorText
    }
}
