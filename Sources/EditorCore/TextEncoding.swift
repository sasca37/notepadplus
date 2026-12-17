import Foundation

/// 줄바꿈 형식. 편집기 내부에서는 항상 "\n"(LF)만 사용하고, 저장할 때 원래 형식으로 되돌린다.
public enum LineEnding: String, Codable, CaseIterable, Sendable {
    case lf
    case crlf
    case cr

    public var sequence: String {
        switch self {
        case .lf: return "\n"
        case .crlf: return "\r\n"
        case .cr: return "\r"
        }
    }

    public var shortName: String {
        switch self {
        case .lf: return "LF"
        case .crlf: return "CRLF"
        case .cr: return "CR"
        }
    }

    public var displayName: String {
        switch self {
        case .lf: return "Unix (LF)"
        case .crlf: return "Windows (CR LF)"
        case .cr: return "Macintosh (CR)"
        }
    }

    /// 처음 나오는 줄바꿈의 형식. 줄바꿈이 없으면 nil.
    public static func detect(_ text: String) -> LineEnding? {
        var it = text.utf8.makeIterator()
        while let b = it.next() {
            if b == 10 { return .lf }
            if b == 13 { return it.next() == 10 ? .crlf : .cr }
        }
        return nil
    }

    /// 모든 줄바꿈을 "\n"으로 통일한다.
    public static func normalize(_ text: String) -> String {
        guard text.utf8.contains(13) else { return text }
        return text
            .replacingOccurrences(of: "\r\n", with: "\n")
            .replacingOccurrences(of: "\r", with: "\n")
    }

    /// "\n"으로 통일된 텍스트를 이 형식으로 변환한다.
    public func apply(to text: String) -> String {
        self == .lf ? text : text.replacingOccurrences(of: "\n", with: sequence)
    }
}

public enum FileEncoding: String, Codable, CaseIterable, Sendable {
    case utf8
    case utf8BOM
    case utf16LE
    case utf16BE
    case cp949
    case latin1

    /// 메뉴에 보이는 이름 (Notepad++ 표기)
    public var displayName: String {
        switch self {
        case .utf8: return "UTF-8"
        case .utf8BOM: return "UTF-8-BOM"
        case .utf16LE: return "UTF-16 LE BOM"
        case .utf16BE: return "UTF-16 BE BOM"
        case .cp949: return "ANSI (EUC-KR / CP949)"
        case .latin1: return "ISO-8859-1"
        }
    }

    /// 상태 표시줄에 보이는 이름 (한국어 윈도우의 Notepad++는 CP949를 ANSI로 표시한다)
    public var shortName: String {
        switch self {
        case .cp949: return "ANSI"
        default: return displayName
        }
    }

    /// 메뉴용 이름 + 조사: "UTF-8로", "UTF-8-BOM으로", "ANSI (EUC-KR)로"
    public var menuNameWithParticle: String {
        let name = self == .cp949 ? "ANSI (EUC-KR)" : displayName
        return name + (name.hasSuffix("BOM") ? "으로" : "로")
    }

    public var stringEncoding: String.Encoding {
        switch self {
        case .utf8, .utf8BOM: return .utf8
        case .utf16LE: return .utf16LittleEndian
        case .utf16BE: return .utf16BigEndian
        case .cp949: return .cp949
        case .latin1: return .isoLatin1
        }
    }

    public var bom: [UInt8] {
        switch self {
        case .utf8BOM: return [0xEF, 0xBB, 0xBF]
        case .utf16LE: return [0xFF, 0xFE]
        case .utf16BE: return [0xFE, 0xFF]
        default: return []
        }
    }
}

public extension String.Encoding {
    /// Windows 코드페이지 949 (EUC-KR의 확장). 한국 윈도우 환경에서 만든 파일 대부분이 이 형식이다.
    static let cp949 = String.Encoding(
        rawValue: CFStringConvertEncodingToNSStringEncoding(CFStringEncoding(CFStringEncodings.dosKorean.rawValue))
    )
}

public struct DecodedText: Equatable, Sendable {
    public var text: String
    public var encoding: FileEncoding
    public var lineEnding: LineEnding

    public init(text: String, encoding: FileEncoding, lineEnding: LineEnding) {
        self.text = text
        self.encoding = encoding
        self.lineEnding = lineEnding
    }
}

public enum TextCodecError: Error, LocalizedError, Equatable {
    case cannotDecode(FileEncoding)
    case cannotEncode(FileEncoding)

    public var errorDescription: String? {
        switch self {
        case .cannotDecode(let e):
            return "파일을 \(e.displayName) 형식으로 읽을 수 없습니다."
        case .cannotEncode(let e):
            return "\(e.displayName) 형식으로 저장할 수 없는 문자가 들어 있습니다."
        }
    }
}

public enum TextFileCodec {
    /// 파일 내용을 문자열로 바꾼다. `forced`가 없으면 BOM → UTF-8 → CP949 → Latin-1 순으로 판별한다.
    /// 결과 텍스트의 줄바꿈은 "\n"으로 통일된다.
    public static func decode(_ data: Data, as forced: FileEncoding? = nil) throws -> DecodedText {
        let raw: String
        let encoding: FileEncoding

        if let forced {
            var body = data
            if data.starts(with: forced.bom), !forced.bom.isEmpty {
                body = data.dropFirst(forced.bom.count)
            } else if forced == .utf8, data.starts(with: FileEncoding.utf8BOM.bom) {
                body = data.dropFirst(3)
            }
            guard let s = String(data: body, encoding: forced.stringEncoding) else {
                throw TextCodecError.cannotDecode(forced)
            }
            raw = s
            encoding = forced
        } else if data.starts(with: FileEncoding.utf8BOM.bom) {
            raw = String(data: data.dropFirst(3), encoding: .utf8) ?? String(decoding: data.dropFirst(3), as: UTF8.self)
            encoding = .utf8BOM
        } else if data.starts(with: FileEncoding.utf16LE.bom),
                  let s = String(data: data.dropFirst(2), encoding: .utf16LittleEndian) {
            raw = s
            encoding = .utf16LE
        } else if data.starts(with: FileEncoding.utf16BE.bom),
                  let s = String(data: data.dropFirst(2), encoding: .utf16BigEndian) {
            raw = s
            encoding = .utf16BE
        } else if let s = String(data: data, encoding: .utf8) {
            raw = s
            encoding = .utf8
        } else if let s = String(data: data, encoding: .cp949) {
            raw = s
            encoding = .cp949
        } else {
            raw = String(data: data, encoding: .isoLatin1) ?? ""
            encoding = .latin1
        }

        let eol = LineEnding.detect(raw) ?? .lf
        return DecodedText(text: LineEnding.normalize(raw), encoding: encoding, lineEnding: eol)
    }

    /// "\n"으로 통일된 텍스트를 지정한 인코딩·줄바꿈으로 바꾼다.
    public static func encode(_ text: String, encoding: FileEncoding, lineEnding: LineEnding) throws -> Data {
        let converted = lineEnding.apply(to: text)
        guard let body = converted.data(using: encoding.stringEncoding, allowLossyConversion: false) else {
            throw TextCodecError.cannotEncode(encoding)
        }
        return Data(encoding.bom) + body
    }

    /// 앞부분에 NUL 바이트가 있으면 바이너리 파일로 본다 (UTF-16은 제외).
    public static func looksBinary(_ data: Data) -> Bool {
        if data.starts(with: FileEncoding.utf16LE.bom) || data.starts(with: FileEncoding.utf16BE.bom) {
            return false
        }
        return data.prefix(8192).contains(0)
    }
}
