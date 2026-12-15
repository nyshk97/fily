import Foundation

/// カラム表示の状態と移動（純粋な値。フォルダの中身は`loader`で読む）。
/// 列0は場所の一覧。フォルダを選ぶと次の列に中身が出て、ファイルを選ぶと次にプレビューが出る
struct ColumnBrowser {
    struct Column: Equatable {
        var entries: [FileEntry]
        /// 選んでいる行。選んでいなければnil
        var selection: Int?
        var selected: FileEntry? { selection.flatMap { entries.indices.contains($0) ? entries[$0] : nil } }
    }

    /// 画面に出す1列分
    enum Pane: Equatable {
        case column(Int)
        case preview(FileEntry)
        case empty
    }

    /// その場の絞り込み（docs/mocks/filter-in-place.htmlの「A」）。列`column`を、名前が語に当たるものだけにしている
    struct Filter: Equatable {
        let column: Int
        /// 絞り込む前の中身
        var all: [FileEntry]
        /// 絞り込む前に選んでいたもの。当たるものがない状態でやめたとき、これを選び直す
        let originalSelection: String?
        var tokens: [[UInt8]]
    }

    private(set) var columns: [Column] = []
    /// キー操作の対象の列
    private(set) var focus = 0
    private(set) var filter: Filter?
    /// 中身がフォルダの中身ではなく一覧になっている場所（「最近」）のパス。この場所の一覧の中では、フォルダを選んでも今いる場所を移さない
    private let listPlace: String?

    init(listPlace: String? = nil) {
        self.listPlace = listPlace
    }

    /// 選んでいるもの（フォーカスのある列の選択）
    var current: FileEntry? { columns.indices.contains(focus) ? columns[focus].selected : nil }

    /// 選んでいるものがフォルダか場所で、その中身を右の列に出していれば、それ。
    /// 「最近」の一覧の中では、フォルダを選んでいてもnil（開いてすぐの検索が、選ばれた先頭のフォルダではなく「最近」を絞り込むように）
    private var selectedFolder: FileEntry? {
        guard columns.indices.contains(focus), columns.indices.contains(focus + 1),
              let e = columns[focus].selected, e.isContainer else { return nil }
        if focus == 1, let listPlace, columns[0].selected?.path == listPlace { return nil }
        return e
    }

    /// 今いる場所。Finderのカラム表示と同じで、選んでいるものがフォルダ（場所）ならそのフォルダ、
    /// ファイルなら、そのファイルがある列のフォルダ。ツールバーの名前と、⌘Fで検索したときの範囲になる
    var location: FileEntry? {
        guard columns.indices.contains(focus) else { return nil }
        if let e = selectedFolder { return e }
        return focus == 0 ? columns[0].selected : columns[focus - 1].selected
    }

    /// 今いる場所の中身を出している列。フォルダを選んでいるときは、その右の列
    var locationColumn: Int? {
        let c = selectedFolder != nil ? focus + 1 : max(focus, 1)
        return columns.indices.contains(c) ? c : nil
    }

    /// 開くたびに呼ぶ。場所の先頭（「最近」）を選び、その中身の先頭にフォーカスを置く
    mutating func reset(places: [FileEntry], loader: (FileEntry) -> [FileEntry]) {
        filter = nil
        columns = [Column(entries: places, selection: places.isEmpty ? nil : 0)]
        focus = 0
        sync(0, loader: loader)
        if columns.count > 1, !columns[1].entries.isEmpty {
            focus = 1
            columns[1].selection = 0
            sync(1, loader: loader)
        }
    }

    /// 列`i`の選択が変わったあとに呼ぶ。右の列を捨てて、選んだものがフォルダなら中身の列を足す。
    /// 絞り込んでいる列を捨てたら、絞り込みも捨てる
    private mutating func sync(_ i: Int, loader: (FileEntry) -> [FileEntry]) {
        if let f = filter, f.column > i { filter = nil }
        columns.removeSubrange((i + 1)...)
        if let e = columns[i].selected, e.isContainer {
            columns.append(Column(entries: loader(e), selection: nil))
        }
    }

    mutating func moveVertical(_ delta: Int, loader: (FileEntry) -> [FileEntry]) {
        guard columns.indices.contains(focus), !columns[focus].entries.isEmpty else { return }
        let count = columns[focus].entries.count
        let from = columns[focus].selection ?? (delta > 0 ? -1 : count)
        let to = max(0, min(count - 1, from + delta))
        guard to != columns[focus].selection else { return }
        columns[focus].selection = to
        sync(focus, loader: loader)
    }

    /// 選んだフォルダの中へ入る。入れたらtrue
    @discardableResult
    mutating func moveRight(loader: (FileEntry) -> [FileEntry]) -> Bool {
        guard let e = current, e.isContainer, columns.indices.contains(focus + 1), !columns[focus + 1].entries.isEmpty else { return false }
        focus += 1
        columns[focus].selection = 0
        sync(focus, loader: loader)
        return true
    }

    /// 1つ左の列に戻る。戻れたらtrue。今の列は、選択を外して残す
    @discardableResult
    mutating func moveLeft() -> Bool {
        guard focus > 0 else { return false }
        columns[focus].selection = nil
        columns.removeSubrange((focus + 1)...)
        focus -= 1
        return true
    }

    /// クリックで選ぶ
    mutating func select(column: Int, row: Int, loader: (FileEntry) -> [FileEntry]) {
        guard columns.indices.contains(column), columns[column].entries.indices.contains(row) else { return }
        focus = column
        columns[column].selection = row
        sync(column, loader: loader)
    }

    // MARK: - その場の絞り込み

    /// 列`column`を、名前が語に当たるものだけにする。並びは列のまま。
    /// 選んでいたものが残れば選んだまま（右の列もそのまま）、消えたら先頭を選ぶ。語がなければ元に戻す
    mutating func applyFilter(_ query: String, column: Int, loader: (FileEntry) -> [FileEntry]) {
        let tokens = FileIndex.tokens(query)
        guard !tokens.isEmpty else { clearFilter(loader: loader); return }
        if let f = filter, f.column != column { clearFilter(loader: loader) }
        guard columns.indices.contains(column) else { return }
        if filter == nil {
            filter = Filter(column: column, all: columns[column].entries, originalSelection: columns[column].selected?.path, tokens: tokens)
        }
        filter?.tokens = tokens
        let kept = columns[column].selected?.path
        let entries = filter!.all.filter { NameFilter.matches($0, tokens: tokens) }
        columns[column].entries = entries
        columns[column].selection = kept.flatMap { p in entries.firstIndex { $0.path == p } } ?? (entries.isEmpty ? nil : 0)
        focus = column
        if columns[column].selected?.path != kept || kept == nil { sync(column, loader: loader) }
    }

    /// 絞り込みをやめて、列を元の中身に戻す。選んでいたものは選んだまま。当たるものがなかったときは、絞り込む前の選択に戻す。
    /// 絞り込む前も何も選んでいなかったら、フォーカスを左の列に戻す
    mutating func clearFilter(loader: (FileEntry) -> [FileEntry]) {
        guard let f = filter else { return }
        filter = nil
        guard columns.indices.contains(f.column) else { return }
        let c = f.column
        let selected = columns[c].selected?.path
        columns[c].entries = f.all
        columns[c].selection = (selected ?? f.originalSelection).flatMap { p in f.all.firstIndex { $0.path == p } }
        if selected == nil { sync(c, loader: loader) }
        // 何も選んでいない列（フォルダを選んだだけで絞り込み、当たるものがなかった）にフォーカスを残さず、元の列に戻す
        if columns[c].selection == nil, focus == c, c > 0 { focus = c - 1 }
    }

    /// 中身を読み直す（開き直したとき・ファイルが増減したとき）。選択は、同じパスがあれば保つ。絞り込んでいる列は、読み直した中身を絞り直す
    mutating func reload(loader: (FileEntry) -> [FileEntry]) {
        guard columns.count > 1 else { return }
        for i in 1..<columns.count {
            guard let parent = columns[i - 1].selected, parent.isContainer else { break }
            let old = columns[i].selected?.path
            var entries = loader(parent)
            if var f = filter, f.column == i {
                f.all = entries
                filter = f
                entries = entries.filter { NameFilter.matches($0, tokens: f.tokens) }
            }
            columns[i].entries = entries
            if let old {
                if let j = entries.firstIndex(where: { $0.path == old }) {
                    columns[i].selection = j
                } else {
                    // 選んでいたものが消えた。近い行を選び直して、右の列を作り直す
                    columns[i].selection = entries.isEmpty ? nil : min(columns[i].selection ?? 0, entries.count - 1)
                    if focus > i { focus = i }
                    if entries.isEmpty, focus == i, i > 0 { focus = i - 1 }
                    sync(i, loader: loader)
                    return
                }
            }
        }
    }

    /// 画面に出す列。場所の一覧（列0）を別に出すなら`skipPlaces`をtrueにする。いちばん右の`count`個を返し、足りない分は空で埋める
    func panes(count: Int, skipPlaces: Bool) -> [Pane] {
        var panes: [Pane] = []
        let first = skipPlaces ? 1 : 0
        if columns.count > first {
            for i in first..<columns.count { panes.append(.column(i)) }
        }
        if let last = columns.last, let e = last.selected, !e.isContainer { panes.append(.preview(e)) }
        panes = Array(panes.suffix(count))
        while panes.count < count { panes.append(.empty) }
        return panes
    }
}
