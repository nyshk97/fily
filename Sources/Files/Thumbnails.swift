import AppKit
import QuickLookThumbnailing
import UniformTypeIdentifiers

/// 行に出す種類のアイコン。拡張子ごとに1回だけ作る
enum IconStore {
    private static var cache: [String: NSImage] = [:]

    static func icon(for entry: FileEntry) -> NSImage {
        let key = entry.kind == .file ? "ext:" + entry.ext : "folder"
        if let hit = cache[key] { return hit }
        let type: UTType = entry.kind == .file ? (UTType(filenameExtension: entry.ext) ?? .data) : .folder
        let image = NSWorkspace.shared.icon(for: type)
        cache[key] = image
        return image
    }
}

/// プレビューの列に出すサムネイル。パスと変更日時で覚えておく
final class ThumbnailStore: ObservableObject {
    @Published private(set) var images: [String: NSImage] = [:]
    private var pending: Set<String> = []
    private static let size = CGSize(width: 360, height: 240)

    private func key(_ entry: FileEntry) -> String {
        "\(entry.path)|\(entry.modified?.timeIntervalSince1970 ?? 0)"
    }

    /// 作ってあれば返す。なければ作り始めて、できたら`images`に入れる
    func image(for entry: FileEntry) -> NSImage? {
        let k = key(entry)
        if let hit = images[k] { return hit }
        guard !pending.contains(k) else { return nil }
        // DropboxとiCloud Driveのダウンロードしていないファイルは、サムネイルを作るとダウンロードが始まるので作らない
        guard !Self.isDataless(entry.path) else { return nil }
        pending.insert(k)
        let request = QLThumbnailGenerator.Request(
            fileAt: URL(fileURLWithPath: entry.path), size: Self.size,
            scale: NSScreen.main?.backingScaleFactor ?? 2, representationTypes: .thumbnail)
        QLThumbnailGenerator.shared.generateBestRepresentation(for: request) { [weak self] rep, _ in
            DispatchQueue.main.async {
                guard let self else { return }
                self.pending.remove(k)
                guard let rep else { return }
                if self.images.count > 200 { self.images.removeAll() }
                self.images[k] = rep.nsImage
            }
        }
        return nil
    }

    /// 実体がダウンロードされていないファイルか（`SF_DATALESS`）
    static func isDataless(_ path: String) -> Bool {
        var st = stat()
        guard stat(path, &st) == 0 else { return false }
        return st.st_flags & 0x4000_0000 != 0
    }
}
