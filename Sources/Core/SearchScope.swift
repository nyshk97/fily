import Foundation

/// 検索の範囲（純粋な値）。⌘Fで検索欄を出すと、今いる場所が範囲になる。もう一度⌘Fを押すとホーム全体に広がる
enum SearchScope: Equatable {
    case home
    /// 「最近」の一覧の中
    case recent
    /// フォルダの中（下の階層も含む）。`symbol`は、場所の一覧から選んだときのアイコン。フォルダならnil
    case folder(path: String, name: String, symbol: String?)

    /// チップと案内に出す名前
    var label: String {
        switch self {
        case .home: return "ホーム全体"
        case .recent: return "最近"
        case .folder(_, let name, _): return name
        }
    }

    /// チップに出すアイコン（SF Symbols）
    var symbol: String {
        switch self {
        case .home: return "house"
        case .recent: return "clock"
        case .folder(_, _, let symbol): return symbol ?? "folder.fill"
        }
    }

    /// 今いる場所（`ColumnBrowser.location`）から範囲を決める。ホームそのものと、ホームの外は、ホーム全体にする
    static func of(_ location: FileEntry?, home: String, recentPath: String) -> SearchScope {
        guard let e = location, e.isContainer else { return .home }
        if e.path == recentPath { return .recent }
        guard e.path != home else { return .home }
        if case .place(let symbol) = e.kind { return .folder(path: e.path, name: e.name, symbol: symbol) }
        return .folder(path: e.path, name: e.name, symbol: nil)
    }
}

/// 手元にある一覧（「最近」、インデックスに入れないフォルダの中身）を、インデックスの検索と同じルールで絞る（純粋関数）
enum EntryFilter {
    /// すべての語を含むものを返す。語は`base`より下の部分のパスに当て、拡張子の語（`.png`）は名前の末尾に当てる。
    /// 並びは、すべての語が名前に含まれるものが先で、その中では渡した順のまま
    static func filter(_ entries: [FileEntry], query: String, base: String, limit: Int = 200) -> (items: [FileEntry], total: Int) {
        let toks = FileIndex.tokens(query)
        guard !toks.isEmpty else { return ([], 0) }
        let words = toks.filter { !FileIndex.isExtension($0) }
        let exts = toks.filter(FileIndex.isExtension)
        var inName: [FileEntry] = [], inPath: [FileEntry] = []
        for e in entries {
            let name = FileIndex.normalize(e.name)
            if !exts.isEmpty {
                guard e.kind == .file, exts.allSatisfy({ name.endsWithBytes($0) }) else { continue }
            }
            let below = FileIndex.normalize(relative(e.path, to: base))
            guard words.allSatisfy({ below.containsBytes($0) }) else { continue }
            if words.allSatisfy({ name.containsBytes($0) }) { inName.append(e) } else { inPath.append(e) }
        }
        let all = inName + inPath
        return (Array(all.prefix(limit)), all.count)
    }

    /// `base`より下の部分。`base`の下になければ、そのまま
    static func relative(_ path: String, to base: String) -> String {
        path.hasPrefix(base + "/") ? String(path.dropFirst(base.count + 1)) : path
    }
}

private extension Array where Element == UInt8 {
    func endsWithBytes(_ s: [UInt8]) -> Bool { count >= s.count && Array(self[(count - s.count)...]) == s }

    func containsBytes(_ s: [UInt8]) -> Bool {
        guard !s.isEmpty else { return true }
        guard count >= s.count else { return false }
        for i in 0...(count - s.count) where self[i] == s[0] && Array(self[i..<(i + s.count)]) == s { return true }
        return false
    }
}
