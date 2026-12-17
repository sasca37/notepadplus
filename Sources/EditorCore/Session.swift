import Foundation

/// 열려 있던 탭 하나의 정보. 저장하지 않은 내용은 backupFile에 따로 저장된다.
public struct SessionTab: Codable, Equatable, Sendable {
    public var id: UUID
    public var filePath: String?
    public var untitledName: String?
    public var isDirty: Bool
    public var backupFile: String?
    public var encoding: FileEncoding
    public var lineEnding: LineEnding
    /// 사용자가 직접 고른 언어 (자동 감지면 nil)
    public var languageID: String?
    public var selectionLocation: Int
    public var selectionLength: Int
    public var firstVisibleCharIndex: Int?
    public var fileModificationDate: Date?

    public init(
        id: UUID,
        filePath: String?,
        untitledName: String?,
        isDirty: Bool,
        backupFile: String?,
        encoding: FileEncoding,
        lineEnding: LineEnding,
        languageID: String? = nil,
        selectionLocation: Int = 0,
        selectionLength: Int = 0,
        firstVisibleCharIndex: Int? = nil,
        fileModificationDate: Date? = nil
    ) {
        self.id = id
        self.filePath = filePath
        self.untitledName = untitledName
        self.isDirty = isDirty
        self.backupFile = backupFile
        self.encoding = encoding
        self.lineEnding = lineEnding
        self.languageID = languageID
        self.selectionLocation = selectionLocation
        self.selectionLength = selectionLength
        self.firstVisibleCharIndex = firstVisibleCharIndex
        self.fileModificationDate = fileModificationDate
    }
}

public struct SessionState: Codable, Equatable, Sendable {
    public var version: Int
    public var tabs: [SessionTab]
    public var activeTabID: UUID?

    public init(tabs: [SessionTab], activeTabID: UUID?) {
        self.version = 1
        self.tabs = tabs
        self.activeTabID = activeTabID
    }
}

/// 세션(열린 탭 목록)과 저장 안 된 내용의 백업을 디스크에 보관한다.
///
///     <directory>/session.json
///     <directory>/backup/<탭 UUID>.txt   (UTF-8)
public final class SessionStore: @unchecked Sendable {
    public let directory: URL

    public init(directory: URL) {
        self.directory = directory
    }

    public static var defaultDirectory: URL {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        return base.appendingPathComponent("NotepadPlus", isDirectory: true)
    }

    public var sessionURL: URL { directory.appendingPathComponent("session.json") }
    public var backupDirectory: URL { directory.appendingPathComponent("backup", isDirectory: true) }

    public static func backupFileName(for id: UUID) -> String {
        "\(id.uuidString).txt"
    }

    public func load() -> SessionState? {
        guard let data = try? Data(contentsOf: sessionURL) else { return nil }
        return try? JSONDecoder().decode(SessionState.self, from: data)
    }

    public func readBackup(named name: String) -> String? {
        guard let data = try? Data(contentsOf: backupDirectory.appendingPathComponent(name)) else { return nil }
        return String(decoding: data, as: UTF8.self)
    }

    public func writeBackup(_ text: String, named name: String) throws {
        try ensureDirectories()
        try Data(text.utf8).write(to: backupDirectory.appendingPathComponent(name), options: .atomic)
    }

    /// 세션을 저장하고, 세션이 더 이상 참조하지 않는 백업 파일을 지운다.
    /// 백업 파일은 이 함수보다 먼저 써 두어야 한다.
    public func save(_ state: SessionState) throws {
        try ensureDirectories()
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        try encoder.encode(state).write(to: sessionURL, options: .atomic)
        removeOrphanBackups(keeping: Set(state.tabs.compactMap(\.backupFile)))
    }

    public func removeOrphanBackups(keeping: Set<String>) {
        let fm = FileManager.default
        guard let files = try? fm.contentsOfDirectory(atPath: backupDirectory.path) else { return }
        for name in files where !keeping.contains(name) {
            try? fm.removeItem(at: backupDirectory.appendingPathComponent(name))
        }
    }

    private func ensureDirectories() throws {
        try FileManager.default.createDirectory(at: backupDirectory, withIntermediateDirectories: true)
    }
}
