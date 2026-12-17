import Foundation

/// フォルダの中身を読む
enum DirectoryLister {
    private static let keys: Set<URLResourceKey> = [
        .isDirectoryKey, .isPackageKey, .isSymbolicLinkKey, .isHiddenKey, .addedToDirectoryDateKey, .contentModificationDateKey,
    ]

    /// 1件分。`url`は実際に読む場所、`path`は一覧に出すパス（リンクをたどってきたときは、リンクの側のパス）。
    /// シンボリックリンクは、リンク先がフォルダならフォルダとして扱う。リンク先がないものはnil。
    /// パッケージ（`.app`など）は1つのファイルとして扱う
    static func entry(for url: URL, path: String) -> FileEntry? {
        guard let v = try? url.resourceValues(forKeys: keys) else { return nil }
        var isDirectory = v.isDirectory ?? false
        var isPackage = v.isPackage ?? false
        if v.isSymbolicLink == true {
            // `fileExists`はリンクをたどるので、リンク先がなければfalseになる
            guard FileManager.default.fileExists(atPath: url.path),
                  let t = try? url.resolvingSymlinksInPath().resourceValues(forKeys: [.isDirectoryKey, .isPackageKey]) else { return nil }
            isDirectory = t.isDirectory ?? false
            isPackage = t.isPackage ?? false
        }
        return FileEntry(path: path, name: url.lastPathComponent, kind: isDirectory && !isPackage ? .folder : .file,
                         added: v.addedToDirectoryDate, modified: v.contentModificationDate, isHidden: v.isHidden ?? false)
    }

    /// 直下の一覧（並べ替えない）。`showHidden`がfalseなら、隠しファイルは入れない。
    /// `dir`がシンボリックリンクのときは、リンク先を読んで、パスは`dir`の下のものとして返す
    static func entries(in dir: String, showHidden: Bool = false) -> [FileEntry] {
        let real = URL(fileURLWithPath: dir, isDirectory: true).resolvingSymlinksInPath()
        let urls = (try? FileManager.default.contentsOfDirectory(at: real, includingPropertiesForKeys: Array(keys), options: showHidden ? [] : [.skipsHiddenFiles])) ?? []
        return urls.compactMap { entry(for: $0, path: (dir as NSString).appendingPathComponent($0.lastPathComponent)) }
    }

    /// 列に出す一覧。「最近」と同じく新しい順（追加した日時と変更した日時の新しいほう）で、フォルダとファイルを分けない。件数は絞らない
    static func list(_ dir: String, showHidden: Bool = false) -> [FileEntry] {
        RecentSort.sorted(entries(in: dir, showHidden: showHidden), limit: .max)
    }
}

/// 場所の一覧と「最近」
enum Places {
    static let recentPath = "place:recent"

    private static func dir(_ relative: String) -> String { (Env.home as NSString).appendingPathComponent(relative) }

    /// 「最近」の対象のフォルダ
    static var recentDirs: [String] { [dir("Downloads"), dir("Desktop"), dir("Library/Caches/capit")] }

    /// 場所の一覧。フォルダがないもの（Capitを入れていないMacのキャッシュ、iCloud Driveを使っていないMacなど）は出さない
    static func all() -> [FileEntry] {
        var out = [FileEntry(path: recentPath, name: "最近", kind: .place("clock"))]
        let candidates: [(String, String, String)] = [
            ("ダウンロード", "arrow.down.circle", dir("Downloads")),
            ("デスクトップ", "menubar.dock.rectangle", dir("Desktop")),
            ("Capit", "camera", dir("Library/Caches/capit")),
            (Env.homeName, "house", Env.home),
            ("iCloud Drive", "icloud", dir(IndexRules.iCloudDrive)),
            ("Dropbox", "shippingbox", dir("Dropbox")),
        ]
        var isDir: ObjCBool = false
        for (name, symbol, path) in candidates where FileManager.default.fileExists(atPath: path, isDirectory: &isDir) && isDir.boolValue {
            out.append(FileEntry(path: path, name: name, kind: .place(symbol)))
        }
        return out
    }

    /// 列に出す中身。「最近」には、隠しファイルを出さない（`.DS_Store`などが上に来るため）
    static func load(_ entry: FileEntry, showHidden: Bool) -> [FileEntry] {
        entry.path == recentPath ? recents() : DirectoryLister.list(entry.path, showHidden: showHidden)
    }

    static func recents() -> [FileEntry] {
        RecentSort.sorted(recentDirs.flatMap { DirectoryLister.entries(in: $0) })
    }
}
