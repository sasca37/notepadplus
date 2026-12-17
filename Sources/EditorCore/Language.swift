import Foundation

public enum TokenKind: Int, CaseIterable, Sendable {
    case comment
    case string
    case number
    case keyword
    case type
    case tag
    case attribute
    case preprocessor
    case heading
    case error
    case warning
    /// 괄호, 점, 연산자 (Notepad++ 기본 테마에서 남색 굵게)
    case `operator`
    /// XML/HTML 속성 값
    case value
}

public struct Token: Equatable, Sendable {
    public var range: NSRange
    public var kind: TokenKind

    public init(range: NSRange, kind: TokenKind) {
        self.range = range
        self.kind = kind
    }
}

struct Rule {
    let kind: TokenKind
    let pattern: String

    init(_ kind: TokenKind, _ pattern: String) {
        self.kind = kind
        self.pattern = pattern
    }
}

/// 여러 규칙을 이름 없는 그룹의 alternation 하나로 합친 토크나이저.
/// 왼쪽부터 훑으면서 같은 위치에서는 먼저 적힌 규칙이 이긴다 → 문자열 안의 // 는 주석이 아니다.
/// 규칙 패턴 안에서는 캡처 그룹 대신 (?:...) 만 써야 한다.
public final class Tokenizer: @unchecked Sendable {
    public let regex: NSRegularExpression
    let kinds: [TokenKind]

    init(rules: [Rule]) {
        let pattern = rules.map { "(\($0.pattern))" }.joined(separator: "|")
        do {
            regex = try NSRegularExpression(pattern: pattern, options: [.anchorsMatchLines])
        } catch {
            fatalError("잘못된 문법 규칙: \(error)\n\(pattern)")
        }
        kinds = rules.map(\.kind)
    }

    public var ruleCount: Int { kinds.count }

    public func tokens(in string: NSString, range: NSRange? = nil) -> [Token] {
        var out: [Token] = []
        let r = range ?? NSRange(location: 0, length: string.length)
        regex.enumerateMatches(in: string as String, options: [.withTransparentBounds], range: r) { m, _, _ in
            guard let m else { return }
            for (i, kind) in kinds.enumerated() {
                let gr = m.range(at: i + 1)
                if gr.location != NSNotFound {
                    if gr.length > 0 { out.append(Token(range: gr, kind: kind)) }
                    break
                }
            }
        }
        return out
    }
}

public final class Language: Hashable, @unchecked Sendable {
    public let id: String
    public let name: String
    public let extensions: Set<String>
    public let fileNames: Set<String>
    public let lineComment: String?
    public let blockComment: (start: String, end: String)?
    public let tokenizer: Tokenizer?

    init(id: String, name: String, extensions: [String] = [], fileNames: [String] = [],
         lineComment: String? = nil, blockComment: (String, String)? = nil, operators: Bool = false,
         rules: [Rule] = []) {
        self.id = id
        self.name = name
        self.extensions = Set(extensions)
        self.fileNames = Set(fileNames)
        self.lineComment = lineComment
        self.blockComment = blockComment.map { (start: $0.0, end: $0.1) }
        let all = operators ? rules + [Rule(.operator, #"[-+*/%=<>!&|^~?:;,.(){}\[\]]+"#)] : rules
        self.tokenizer = all.isEmpty ? nil : Tokenizer(rules: all)
    }

    /// 상태 표시줄에 보이는 파일 종류 (Notepad++의 "Normal text file", "Java source file" 자리)
    public var fileTypeName: String {
        id == "text" ? "일반 텍스트 파일" : "\(name) 파일"
    }

    public static func == (lhs: Language, rhs: Language) -> Bool { lhs.id == rhs.id }
    public func hash(into hasher: inout Hasher) { hasher.combine(id) }
}

// MARK: - 공통 패턴

private enum P {
    static let dq = #""(?:[^"\\\n]|\\.)*"?"#
    static let sq = #"'(?:[^'\\\n]|\\.)*'?"#
    static let cLine = #"//.*"#
    static let cBlock = #"/\*[\s\S]*?(?:\*/|\z)"#
    static let hashLine = #"#.*"#
    static let tripleDQ = "\"\"\"[\\s\\S]*?(?:\"\"\"|\\z)"
    static let number = #"\b(?:0[xX][0-9a-fA-F_]+|0[bB][01_]+|\d[\d_]*(?:\.\d[\d_]*)?(?:[eE][+-]?\d+)?)[a-zA-Z]*\b"#
    static let cPreprocessor = #"^[ \t]*#[ \t]*[a-zA-Z]+"#
    static let annotation = #"@[A-Za-z_][\w.]*"#

    static func words(_ list: String) -> String {
        let ws = list.split(whereSeparator: { $0 == " " || $0 == "\n" }).map { NSRegularExpression.escapedPattern(for: String($0)) }
        return #"\b(?:"# + ws.joined(separator: "|") + #")\b"#
    }

    static func wordsCI(_ list: String) -> String {
        "(?i:" + words(list) + ")"
    }
}

// MARK: - 언어 목록

public enum Languages {
    public static let plain = Language(id: "text", name: "일반 텍스트", extensions: ["txt", "text"])

    public static let all: [Language] = [
        plain,
        Language(
            id: "c", name: "C / C++",
            extensions: ["c", "h", "cpp", "cc", "cxx", "hpp", "hh", "hxx", "ino", "m", "mm"],
            lineComment: "// ", blockComment: ("/*", "*/"),
            operators: true,
            rules: [
                Rule(.comment, P.cLine + "|" + P.cBlock),
                Rule(.string, P.dq + "|" + P.sq),
                Rule(.preprocessor, P.cPreprocessor),
                Rule(.number, P.number),
                Rule(.keyword, P.words("""
                    auto break case const continue default do else enum extern for goto if inline register restrict
                    return sizeof static struct switch typedef union volatile while true false nullptr NULL class
                    namespace template typename public private protected virtual override final new delete this throw
                    try catch using operator friend explicit constexpr noexcept static_cast dynamic_cast
                    reinterpret_cast const_cast mutable decltype
                    """)),
                Rule(.type, P.words("""
                    void bool char short int long float double signed unsigned size_t int8_t int16_t int32_t int64_t
                    uint8_t uint16_t uint32_t uint64_t string wchar_t
                    """)),
            ]
        ),
        Language(
            id: "csharp", name: "C#", extensions: ["cs", "csx"],
            lineComment: "// ", blockComment: ("/*", "*/"),
            operators: true,
            rules: [
                Rule(.comment, P.cLine + "|" + P.cBlock),
                Rule(.string, #"@"(?:[^"]|"")*"|\$?"# + P.dq + "|" + P.sq),
                Rule(.preprocessor, P.cPreprocessor),
                Rule(.number, P.number),
                Rule(.keyword, P.words("""
                    abstract as base break case catch checked class const continue default delegate do else enum event
                    explicit extern false finally fixed for foreach goto if implicit in interface internal is lock
                    namespace new null operator out override params private protected public readonly ref return
                    sealed sizeof stackalloc static struct switch this throw true try typeof unchecked unsafe using
                    virtual volatile while var async await get set value yield record init when where
                    """)),
                Rule(.type, P.words("bool byte char decimal double float int long object sbyte short string uint ulong ushort void dynamic")),
            ]
        ),
        Language(
            id: "css", name: "CSS / SCSS", extensions: ["css", "scss", "less", "sass"],
            lineComment: nil, blockComment: ("/* ", " */"),
            operators: true,
            rules: [
                Rule(.comment, P.cBlock + #"|(?<![:\w])//.*"#),
                Rule(.string, P.dq + "|" + P.sq),
                Rule(.number, #"#[0-9a-fA-F]{3,8}\b|-?\b\d+(?:\.\d+)?(?:px|em|rem|%|vh|vw|vmin|vmax|s|ms|deg|fr|pt|ch)?\b"#),
                Rule(.attribute, #"[\w-]+(?=\s*:[^;{}\n]*(?:;|$))"#),
                Rule(.keyword, #"@[\w-]+|!important"#),
                Rule(.type, #"\.[A-Za-z_][\w-]*|::?[\w-]+"#),
            ]
        ),
        Language(
            id: "diff", name: "Diff / Patch", extensions: ["diff", "patch"],
            rules: [
                Rule(.heading, #"^(?:diff |index |\+\+\+ |--- ).*"#),
                Rule(.preprocessor, #"^@@.*"#),
                Rule(.string, #"^\+.*"#),
                Rule(.error, #"^-.*"#),
            ]
        ),
        Language(
            id: "dockerfile", name: "Dockerfile", extensions: ["dockerfile"], fileNames: ["Dockerfile", "Containerfile"],
            lineComment: "# ",
            rules: [
                Rule(.comment, #"^[ \t]*#.*"#),
                Rule(.string, P.dq + "|" + P.sq),
                Rule(.keyword, #"(?i:^[ \t]*(?:FROM|RUN|CMD|LABEL|EXPOSE|ENV|ADD|COPY|ENTRYPOINT|VOLUME|USER|WORKDIR|ARG|ONBUILD|STOPSIGNAL|HEALTHCHECK|SHELL|MAINTAINER)\b|\bAS\b)"#),
                Rule(.attribute, #"\$\{?\w+\}?"#),
                Rule(.number, P.number),
            ]
        ),
        Language(
            id: "go", name: "Go", extensions: ["go"],
            lineComment: "// ", blockComment: ("/*", "*/"),
            operators: true,
            rules: [
                Rule(.comment, P.cLine + "|" + P.cBlock),
                Rule(.string, P.dq + "|" + P.sq + #"|`[^`]*`?"#),
                Rule(.number, P.number),
                Rule(.keyword, P.words("""
                    break case chan const continue default defer else fallthrough for func go goto if import interface
                    map package range return select struct switch type var true false nil iota
                    """)),
                Rule(.type, P.words("""
                    bool byte complex64 complex128 error float32 float64 int int8 int16 int32 int64 rune string uint
                    uint8 uint16 uint32 uint64 uintptr any
                    """)),
            ]
        ),
        Language(
            id: "html", name: "HTML / XML",
            extensions: ["html", "htm", "xhtml", "xml", "xsd", "xsl", "xslt", "svg", "plist", "vue", "jsp", "csproj",
                         "vbproj", "config", "storyboard", "xib", "wsdl", "pom", "fxml", "xaml", "tld", "mybatis"],
            lineComment: nil, blockComment: ("<!-- ", " -->"),
            rules: [
                Rule(.comment, #"<!--[\s\S]*?(?:-->|\z)"#),
                Rule(.string, #"<!\[CDATA\[[\s\S]*?(?:\]\]>|\z)"#),
                Rule(.value, #"(?<==)"[^"]*"|(?<==)'[^']*'"#),
                Rule(.preprocessor, #"<![A-Za-z][^>]*>|<\?[\s\S]*?(?:\?>|\z)"#),
                Rule(.tag, #"</?[A-Za-z_][\w:.-]*|/?>"#),
                Rule(.attribute, #"\b[A-Za-z_][\w:.-]*(?==)"#),
                Rule(.number, #"&#?\w+;"#),
            ]
        ),
        Language(
            id: "ini", name: "INI / Properties / TOML / .env",
            extensions: ["ini", "cfg", "conf", "properties", "toml", "env", "editorconfig", "gitconfig", "npmrc", "desktop", "service", "gitattributes"],
            fileNames: [".env", ".gitconfig", ".editorconfig", ".npmrc", ".gitattributes"],
            lineComment: "# ",
            rules: [
                Rule(.comment, #"^[ \t]*[#;!].*"#),
                Rule(.heading, #"^[ \t]*\[[^\]\n]*\]"#),
                Rule(.attribute, #"^[ \t]*[\w.\-@/\[\]"]+(?=[ \t]*[=:])"#),
                Rule(.string, P.dq + "|" + P.sq),
                Rule(.keyword, P.words("true false yes no on off null")),
                Rule(.number, P.number),
            ]
        ),
        Language(
            id: "java", name: "Java", extensions: ["java", "groovy", "gradle"],
            lineComment: "// ", blockComment: ("/*", "*/"),
            operators: true,
            rules: [
                Rule(.comment, P.cLine + "|" + P.cBlock),
                Rule(.string, P.tripleDQ + "|" + P.dq + "|" + P.sq),
                Rule(.preprocessor, P.annotation),
                Rule(.number, P.number),
                Rule(.keyword, P.words("""
                    abstract assert break case catch class const continue default do else enum extends final finally
                    for goto if implements import instanceof interface native new package private protected public
                    return static strictfp super switch synchronized this throw throws transient try volatile while
                    true false null var record yield sealed permits def
                    """)),
                Rule(.type, P.words("boolean byte char double float int long short void String Object Integer Long List Map Set")),
            ]
        ),
        Language(
            id: "javascript", name: "JavaScript / TypeScript",
            extensions: ["js", "mjs", "cjs", "jsx", "ts", "tsx", "mts", "cts"],
            lineComment: "// ", blockComment: ("/*", "*/"),
            operators: true,
            rules: [
                Rule(.comment, P.cLine + "|" + P.cBlock),
                Rule(.string, P.dq + "|" + P.sq + #"|`(?:[^`\\]|\\[\s\S])*`?"#),
                Rule(.number, P.number),
                Rule(.keyword, P.words("""
                    break case catch class const continue debugger default delete do else export extends finally for
                    function if import in instanceof let new return super switch this throw try typeof var void while
                    with yield async await of static get set true false null undefined NaN Infinity interface type enum
                    implements private protected public readonly abstract declare namespace module as from keyof infer
                    is satisfies
                    """)),
                Rule(.type, P.words("string number boolean any unknown never object symbol bigint Array Promise Record")),
            ]
        ),
        Language(
            id: "json", name: "JSON", extensions: ["json", "jsonc", "json5", "geojson", "webmanifest", "har", "ipynb"],
            lineComment: "// ", blockComment: ("/*", "*/"),
            operators: true,
            rules: [
                Rule(.comment, P.cLine + "|" + P.cBlock),
                Rule(.type, #""(?:[^"\\\n]|\\.)*"(?=\s*:)"#),
                Rule(.string, P.dq),
                Rule(.number, #"-?\b\d+(?:\.\d+)?(?:[eE][+-]?\d+)?\b"#),
                Rule(.keyword, P.words("true false null")),
            ]
        ),
        Language(
            id: "kotlin", name: "Kotlin", extensions: ["kt", "kts"],
            lineComment: "// ", blockComment: ("/*", "*/"),
            operators: true,
            rules: [
                Rule(.comment, P.cLine + "|" + P.cBlock),
                Rule(.string, P.tripleDQ + "|" + P.dq + "|" + P.sq),
                Rule(.preprocessor, P.annotation),
                Rule(.number, P.number),
                Rule(.keyword, P.words("""
                    as break class continue do else false for fun if in interface is null object package return super
                    this throw true try typealias typeof val var when while by catch constructor finally get import init
                    set where abstract annotation companion const crossinline data enum external final infix inline
                    inner internal lateinit noinline open operator out override private protected public reified sealed
                    suspend tailrec vararg
                    """)),
                Rule(.type, P.words("Any Unit Nothing Int Long Short Byte Double Float Boolean Char String List Map Set Array")),
            ]
        ),
        Language(
            id: "log", name: "Log", extensions: ["log", "out", "err"],
            rules: [
                Rule(.number, #"\d{4}-\d{2}-\d{2}[T ]\d{2}:\d{2}:\d{2}(?:[.,]\d+)?(?:Z|[+-]\d{2}:?\d{2})?|\b\d{2}:\d{2}:\d{2}(?:[.,]\d+)?\b"#),
                Rule(.error, #"\b(?:ERROR|ERR|FATAL|SEVERE|CRITICAL|CRIT|PANIC|FAIL|FAILED)\b|\b[\w.$]*(?:Exception|Error)\b"#),
                Rule(.warning, #"\b(?:WARN|WARNING)\b"#),
                Rule(.keyword, #"\b(?:INFO|NOTICE)\b"#),
                Rule(.comment, #"\b(?:DEBUG|TRACE|VERBOSE|FINE|FINER|FINEST)\b|^[ \t]+at[ \t].*|^[ \t]*\.\.\. \d+ more"#),
                Rule(.string, #""[^"\n]*""#),
                Rule(.type, #"\b\d{1,3}(?:\.\d{1,3}){3}(?::\d+)?\b"#),
            ]
        ),
        Language(
            id: "makefile", name: "Makefile", extensions: ["mk", "mak"], fileNames: ["Makefile", "makefile", "GNUmakefile"],
            lineComment: "# ",
            rules: [
                Rule(.comment, P.hashLine),
                Rule(.string, P.dq + "|" + P.sq),
                Rule(.keyword, #"^[ \t]*(?:ifeq|ifneq|ifdef|ifndef|else|endif|include|-include|define|endef|export|override)\b"#),
                Rule(.type, #"\$\(?[\w@<^%*?]+\)?"#),
                Rule(.attribute, #"^[\w.\-/%$() ]+(?=:(?!=))"#),
            ]
        ),
        Language(
            id: "markdown", name: "Markdown", extensions: ["md", "markdown", "mdown", "mkd"],
            lineComment: nil, blockComment: ("<!-- ", " -->"),
            rules: [
                Rule(.string, #"^```[\s\S]*?(?:^```|\z)|`[^`\n]+`"#),
                Rule(.heading, #"^#{1,6}[ \t].*"#),
                Rule(.comment, #"^>.*|<!--[\s\S]*?(?:-->|\z)"#),
                Rule(.keyword, #"\*\*[^*\n]+\*\*|__[^_\n]+__"#),
                Rule(.attribute, #"!?\[[^\]\n]*\]\([^)\n]*\)"#),
                Rule(.tag, #"^[ \t]*(?:[-*+]|\d+\.)(?=[ \t])"#),
            ]
        ),
        Language(
            id: "python", name: "Python", extensions: ["py", "pyw", "pyi"],
            lineComment: "# ",
            operators: true,
            rules: [
                Rule(.comment, P.hashLine),
                Rule(.string, P.tripleDQ + "|" + #"'''[\s\S]*?(?:'''|\z)|"# + P.dq + "|" + P.sq),
                Rule(.preprocessor, #"^[ \t]*@[\w.]+"#),
                Rule(.number, P.number),
                Rule(.keyword, P.words("""
                    False None True and as assert async await break class continue def del elif else except finally
                    for from global if import in is lambda nonlocal not or pass raise return try while with yield match
                    case self cls
                    """)),
                Rule(.type, P.words("int float str bool list dict set tuple bytes object type print len range Exception")),
            ]
        ),
        Language(
            id: "rust", name: "Rust", extensions: ["rs"],
            lineComment: "// ", blockComment: ("/*", "*/"),
            operators: true,
            rules: [
                Rule(.comment, P.cLine + "|" + P.cBlock),
                Rule(.string, P.dq + #"|'(?:\\.|[^'\\\n])'"#),
                Rule(.preprocessor, #"#!?\[[^\]\n]*\]|\b\w+!"#),
                Rule(.number, P.number),
                Rule(.keyword, P.words("""
                    as async await break const continue crate dyn else enum extern false fn for if impl in let loop match
                    mod move mut pub ref return self Self static struct super trait true type unsafe use where while
                    """)),
                Rule(.type, P.words("""
                    i8 i16 i32 i64 i128 isize u8 u16 u32 u64 u128 usize f32 f64 bool char str String Vec Option Result
                    Some None Ok Err Box
                    """)),
            ]
        ),
        Language(
            id: "shell", name: "Shell", extensions: ["sh", "bash", "zsh", "ksh", "command"],
            fileNames: [".bashrc", ".zshrc", ".bash_profile", ".profile", ".zprofile", ".zshenv"],
            lineComment: "# ",
            operators: true,
            rules: [
                Rule(.comment, #"(?:^|(?<=[\s;]))#.*"#),
                Rule(.string, P.dq + #"|'[^'\n]*'?"#),
                Rule(.attribute, #"\$\{[^}\n]*\}|\$[\w@#?$!*-]"#),
                Rule(.number, P.number),
                Rule(.keyword, P.words("""
                    if then else elif fi case esac for select while until do done in function time return exit break
                    continue local export readonly declare typeset unset shift source alias echo printf read cd eval exec
                    set trap test
                    """)),
            ]
        ),
        Language(
            id: "batch", name: "Batch (.bat)", extensions: ["bat", "cmd"],
            lineComment: "REM ",
            rules: [
                Rule(.comment, #"(?i:^[ \t]*@?rem\b.*)|^[ \t]*::.*"#),
                Rule(.heading, #"^:\w+"#),
                Rule(.string, #""[^"\n]*"?"#),
                Rule(.attribute, #"%%?~?\w+%?|![\w]+!"#),
                Rule(.keyword, P.wordsCI("""
                    echo set if else goto call exit for in do not exist errorlevel defined setlocal endlocal pause cd
                    shift start title cls copy del move mkdir rmdir
                    """)),
                Rule(.number, P.number),
            ]
        ),
        Language(
            id: "sql", name: "SQL", extensions: ["sql", "ddl", "dml", "psql", "hql", "pks", "pkb", "prc"],
            lineComment: "-- ", blockComment: ("/*", "*/"),
            operators: true,
            rules: [
                Rule(.comment, #"--.*|"# + P.cBlock),
                Rule(.string, #"'(?:[^'\n]|'')*'?"#),
                Rule(.attribute, #""[^"\n]*"|`[^`\n]*`"#),
                Rule(.number, P.number),
                Rule(.keyword, P.wordsCI("""
                    select from where and or not insert into values update set delete create alter drop table view index
                    primary key foreign references constraint unique null is in exists between like limit offset order
                    by group having join inner left right full outer cross on as distinct union all case when then else
                    end begin commit rollback transaction grant revoke truncate database schema if default
                    auto_increment with returning procedure function trigger declare return returns over partition
                    asc desc top fetch next rows only merge using matched replace sequence cascade check exec execute
                    loop while for open close cursor into is_null nvl decode coalesce cast count sum avg min max
                    row_number rank dense_rank lag lead to_char to_date sysdate now
                    """)),
                Rule(.type, P.wordsCI("""
                    int integer bigint smallint tinyint varchar varchar2 nvarchar char nchar text clob blob date
                    datetime timestamp decimal numeric number float double boolean bool serial uuid json jsonb
                    """)),
            ]
        ),
        Language(
            id: "swift", name: "Swift", extensions: ["swift"],
            lineComment: "// ", blockComment: ("/*", "*/"),
            operators: true,
            rules: [
                Rule(.comment, P.cLine + "|" + P.cBlock),
                Rule(.string, P.tripleDQ + "|" + P.dq),
                Rule(.preprocessor, #"@\w+|#\w+"#),
                Rule(.number, P.number),
                Rule(.keyword, P.words("""
                    associatedtype class deinit enum extension fileprivate func import init inout internal let open
                    operator private protocol public rethrows static struct subscript typealias var break case continue
                    default defer do else fallthrough for guard if in repeat return switch where while as catch false is
                    nil super self Self throw throws true try async await actor some any weak unowned lazy final
                    override mutating nonmutating convenience required get set willSet didSet
                    """)),
                Rule(.type, P.words("Int Double Float Bool String Character Array Dictionary Set Optional Any Void UInt Data URL")),
            ]
        ),
        Language(
            id: "yaml", name: "YAML", extensions: ["yml", "yaml"],
            lineComment: "# ",
            rules: [
                Rule(.comment, #"(?:^|(?<=\s))#.*"#),
                Rule(.preprocessor, #"^(?:---|\.\.\.)[ \t]*$"#),
                Rule(.attribute, #"^[ \t]*(?:-[ \t]+)?[\w.\-/$@"']+(?=[ \t]*:(?:[ \t]|$))"#),
                Rule(.string, P.dq + "|" + P.sq),
                Rule(.type, #"[&*][\w-]+|![\w!]+"#),
                Rule(.keyword, P.words("true false null yes no on off True False TRUE FALSE Null NULL")),
                Rule(.number, P.number),
            ]
        ),
    ]

    private static let byExtension: [String: Language] = {
        var map: [String: Language] = [:]
        for lang in all { for ext in lang.extensions where map[ext] == nil { map[ext] = lang } }
        return map
    }()

    private static let byFileName: [String: Language] = {
        var map: [String: Language] = [:]
        for lang in all { for name in lang.fileNames { map[name] = lang } }
        return map
    }()

    public static func byID(_ id: String) -> Language? {
        all.first { $0.id == id }
    }

    public static func detect(fileName: String) -> Language {
        if let lang = byFileName[fileName] { return lang }
        let ext = (fileName as NSString).pathExtension.lowercased()
        if let lang = byExtension[ext] { return lang }
        if fileName.hasPrefix(".env") { return byID("ini") ?? plain }
        if fileName.lowercased().hasPrefix("dockerfile") { return byID("dockerfile") ?? plain }
        return plain
    }
}
