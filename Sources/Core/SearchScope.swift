import Foundation

/// 検索の範囲（純粋な値）。⌘Fで検索欄を出すと、今いる場所が範囲になる。もう一度⌘Fを押すたびに、1段ずつ広がる
/// （フォルダの直下 → フォルダより下 → ホーム全体）。
/// 画面では、ホームは場所の一覧と同じ名前（ユーザー名）で出す（`PanelModel.name(of:)`）
enum SearchScope: Equatable {
    case home
    /// 「最近」の一覧の中
    case recent
    /// フォルダの直下（列をその場で絞り込む）。`symbol`は、場所の一覧から選んだときのアイコン。フォルダならnil
    case folder(path: String, name: String, symbol: String?)
    /// フォルダより下の階層すべて（インデックスで探す）
    case subtree(path: String, name: String, symbol: String?)

    /// 範囲の帯のタブに出す名前。ホームだけは、画面ではユーザー名に置き換える
    var label: String {
        switch self {
        case .home: return "ホーム"
        case .recent: return "最近"
        case .folder(_, let name, _): return name
        case .subtree(_, let name, _): return name + Self.subtreeSuffix
        }
    }

    /// 「フォルダより下」のタブの名前の末尾（`請求書/**`）
    static let subtreeSuffix = "/**"

    /// タブに出す名前。長い名前は中央を省略する。「フォルダより下」は、フォルダの名前だけを省略して、末尾の`/**`は残す。
    /// `name`は、ホームのときに出す名前（ユーザー名）も含めて、呼ぶ側が決めた範囲の名前
    func tabTitle(_ name: String, limit: Int) -> String {
        if case .subtree(_, let folder, _) = self { return folder.middleTruncated(max: limit) + Self.subtreeSuffix }
        return name.middleTruncated(max: limit)
    }

    /// 列をその場で絞り込む範囲か（「最近」とフォルダの直下）。そうでなければ、インデックスで探した結果の一覧を出す
    var filtersInPlace: Bool {
        switch self {
        case .recent, .folder: return true
        case .home, .subtree: return false
        }
    }

    /// タブに出す名前の長さの上限（超えたら中央を省略する）。フォルダの名前が2つ並ぶときは短くする
    static func nameLimit(tabs: Int) -> Int { tabs >= 3 ? 12 : 24 }

    /// 範囲の帯のタブ。左から、始めた場所、（フォルダなら）そのフォルダより下、ホーム。
    /// `hasNested`は、始めたフォルダの下に、孫より下のものがインデックスにあるか。なければ、直下と変わらないので出さない
    static func tabs(local: SearchScope, hasNested: Bool) -> [SearchScope] {
        switch local {
        case .home, .subtree: return [.home]
        case .recent: return [.recent, .home]
        case .folder(let path, let name, let symbol):
            return hasNested ? [local, .subtree(path: path, name: name, symbol: symbol), .home] : [local, .home]
        }
    }

    /// ⌘Fで切り替える先。タブの並びの次で、最後の次は先頭に戻る。タブが1つならnil
    static func next(after scope: SearchScope, in tabs: [SearchScope]) -> SearchScope? {
        guard tabs.count > 1, let i = tabs.firstIndex(of: scope) else { return nil }
        return tabs[(i + 1) % tabs.count]
    }

    /// `/`を含む語（`docs/a.md`）があるときに出すタブ。列の絞り込みは名前だけに当てるので、当たることがない。直下の範囲は外す
    static func shownTabs(_ tabs: [SearchScope], hasPathToken: Bool) -> [SearchScope] {
        hasPathToken ? tabs.filter { !$0.filtersInPlace } : tabs
    }

    /// 実際に探す範囲。`/`を含む語があるときは、直下の範囲の代わりにホーム全体を探す。語から`/`が消えれば、選んでいた範囲に戻る
    static func shown(_ scope: SearchScope, hasPathToken: Bool) -> SearchScope {
        hasPathToken && scope.filtersInPlace ? .home : scope
    }

    /// 範囲の帯のタブに出すアイコン（SF Symbols）
    var symbol: String {
        switch self {
        case .home: return "house"
        case .recent: return "clock"
        case .folder(_, _, let symbol): return symbol ?? "folder.fill"
        case .subtree: return "list.bullet.indent"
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
