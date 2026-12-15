import Foundation
import UniformTypeIdentifiers

/// 行のアイコンの種類（純粋関数。docs/mocks/file-icons.htmlの「B」）。
/// 拡張子の表で決め、表にない拡張子は`UTType`の種類で決める。フォルダとアプリは、システムのアイコンを使う
enum FileKind: String, CaseIterable {
    case folder, app, pdf, image, video, audio, sheet, doc, slide, archive, disk, code, config, text, other

    /// 塗りのSF Symbols。フォルダとアプリはシステムのアイコンを使うのでnil
    var symbol: String? {
        switch self {
        case .folder, .app: return nil
        case .pdf: return "doc.richtext.fill"
        case .image: return "photo.fill"
        case .video: return "film.fill"
        case .audio: return "waveform"
        case .sheet: return "tablecells.fill"
        case .doc: return "doc.text.fill"
        case .slide: return "rectangle.on.rectangle.angled.fill"
        case .archive: return "doc.zipper"
        case .disk: return "externaldrive.fill"
        case .code: return "chevron.left.forwardslash.chevron.right"
        case .config: return "gearshape.fill"
        case .text: return "doc.plaintext.fill"
        case .other: return "doc.fill"
        }
    }

    static func of(_ entry: FileEntry) -> FileKind {
        switch entry.kind {
        case .folder, .place: return .folder
        case .file: return of(ext: entry.ext)
        }
    }

    static func of(ext: String) -> FileKind {
        let ext = ext.lowercased()
        if ext.isEmpty { return .other }
        if let hit = table[ext] { return hit }
        return byType(ext)
    }

    private static let table: [String: FileKind] = {
        let groups: [FileKind: [String]] = [
            .app: ["app"],
            .pdf: ["pdf"],
            .image: ["png", "jpg", "jpeg", "heic", "heif", "gif", "webp", "tiff", "tif", "bmp", "svg", "ico", "icns", "avif"],
            .video: ["mov", "mp4", "m4v", "webm", "avi", "mkv"],
            .audio: ["wav", "mp3", "m4a", "aiff", "aif", "flac", "aac", "ogg", "caf"],
            .sheet: ["xlsx", "xls", "csv", "tsv", "numbers"],
            .doc: ["docx", "doc", "pages", "rtf", "odt"],
            .slide: ["key", "pptx", "ppt"],
            .archive: ["zip", "tar", "gz", "tgz", "bz2", "xz", "7z", "rar"],
            .disk: ["dmg", "iso", "pkg"],
            .code: ["json", "swift", "js", "mjs", "ts", "tsx", "jsx", "py", "sh", "zsh", "html", "css", "rb", "go", "rs",
                    "c", "h", "m", "cpp", "java", "kt", "php", "sql", "xml"],
            .config: ["conf", "plist", "ini", "toml", "yml", "yaml", "env", "cfg", "xcconfig"],
            .text: ["txt", "md", "markdown", "log"],
        ]
        var out: [String: FileKind] = [:]
        for (kind, exts) in groups { for e in exts { out[e] = kind } }
        return out
    }()

    /// 表にない拡張子。音声は動画より先に見る（どちらも`audiovisualContent`に含まれる）。
    /// コードはテキストより先に見る（ソースコードは`plainText`に含まれる）
    private static func byType(_ ext: String) -> FileKind {
        guard let t = UTType(filenameExtension: ext) else { return .other }
        let order: [(UTType, FileKind)] = [
            (.pdf, .pdf), (.image, .image), (.audio, .audio), (.audiovisualContent, .video),
            (.spreadsheet, .sheet), (.presentation, .slide), (.archive, .archive), (.diskImage, .disk),
            (.application, .app), (.sourceCode, .code), (.script, .code), (.propertyList, .config), (.text, .text),
        ]
        return order.first { t.conforms(to: $0.0) }?.1 ?? .other
    }
}
