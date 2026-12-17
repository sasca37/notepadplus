import AppKit
import EditorCore

/// 줄 아래에 그릴 이미지를 한 번만 읽어 두는 캐시. 파일이 바뀌면(수정 시각) 다시 읽는다.
final class ImageCache {
    static let shared = ImageCache()

    private final class Entry {
        let image: NSImage
        let modified: Date?
        init(image: NSImage, modified: Date?) {
            self.image = image
            self.modified = modified
        }
    }

    private let cache = NSCache<NSString, Entry>()

    init() {
        cache.countLimit = 200
    }

    func image(at url: URL) -> NSImage? {
        let path = url.path
        let modified = (try? FileManager.default.attributesOfItem(atPath: path))?[.modificationDate] as? Date
        guard modified != nil else { return nil }   // 파일 없음
        if let entry = cache.object(forKey: path as NSString), entry.modified == modified {
            return entry.image
        }
        guard let image = NSImage(contentsOf: url), image.isValid, image.size.width > 0, image.size.height > 0 else { return nil }
        cache.setObject(Entry(image: image, modified: modified), forKey: path as NSString)
        return image
    }
}

extension EditorDocument {
    /// 붙여넣은 이미지를 둘 폴더: 저장된 문서는 문서 옆 `images/`, 아직 저장 안 한 문서는 세션 폴더의 `images/`
    var imageDirectory: URL? {
        if let fileURL { return fileURL.deletingLastPathComponent().appendingPathComponent("images", isDirectory: true) }
        return sessionImagesDirectory
    }

    /// 이미지를 파일로 저장하고 본문에 넣을 링크 경로를 돌려준다.
    func saveImage(_ image: EditorTextView.PastedImage) throws -> String {
        guard let dir = imageDirectory else {
            throw CocoaError(.fileWriteUnknown)
        }
        let fm = FileManager.default
        try fm.createDirectory(at: dir, withIntermediateDirectories: true)
        let dest: URL
        switch image {
        case let .data(data, ext):
            dest = ImageLinks.uniqueURL(in: dir, name: ImageLinks.pastedImageName(ext: ext))
            try data.write(to: dest, options: .atomic)
        case let .file(url):
            let source = url.standardizedFileURL
            if source.deletingLastPathComponent().path == dir.standardizedFileURL.path {
                dest = source
            } else {
                dest = ImageLinks.uniqueURL(in: dir, name: source.lastPathComponent)
                try fm.copyItem(at: source, to: dest)
            }
        }
        return fileURL != nil ? "images/" + dest.lastPathComponent : dest.path
    }
}
