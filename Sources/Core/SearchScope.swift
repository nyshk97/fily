import Foundation

/// 検索の範囲（純粋な値）。⌘Fで検索欄を出すと、今いる場所が範囲になる。もう一度⌘Fを押すとホーム全体に広がる。
/// 画面では、ホームは場所の一覧と同じ名前（ユーザー名）で出す（`PanelModel.name(of:)`）
enum SearchScope: Equatable {
    case home
    /// 「最近」の一覧の中
    case recent
    /// フォルダの中（下の階層も含む）。`symbol`は、場所の一覧から選んだときのアイコン。フォルダならnil
    case folder(path: String, name: String, symbol: String?)

    /// 範囲の帯のタブに出す名前。ホームだけは、画面ではユーザー名に置き換える
    var label: String {
        switch self {
        case .home: return "ホーム"
        case .recent: return "最近"
        case .folder(_, let name, _): return name
        }
    }

    /// 範囲の帯のタブに出すアイコン（SF Symbols）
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

/// その場の絞り込み（純粋関数）。今いる場所の列を、名前が語に当たるものだけにするのに使う
enum NameFilter {
    /// すべての語が名前に含まれるか。大文字小文字とNFC・NFDの違いは無視する。
    /// 拡張子の語（`.png`）は名前の末尾に当ててフォルダには当てず、`/`だけの語はフォルダ（場所を含む）だけを残す
    static func matches(_ entry: FileEntry, tokens: [[UInt8]]) -> Bool {
        let name = FileIndex.normalize(entry.name)
        for t in tokens {
            if FileIndex.isFolderToken(t) {
                guard entry.isContainer else { return false }
            } else if FileIndex.isExtension(t) {
                guard entry.kind == .file, name.endsWithBytes(t) else { return false }
            } else {
                guard name.containsBytes(t) else { return false }
            }
        }
        return true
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
