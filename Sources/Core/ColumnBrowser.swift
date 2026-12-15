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

    private(set) var columns: [Column] = []
    /// キー操作の対象の列
    private(set) var focus = 0

    /// 選んでいるもの（フォーカスのある列の選択）
    var current: FileEntry? { columns.indices.contains(focus) ? columns[focus].selected : nil }

    /// 今いる場所。キー操作の対象の列に中身を出しているもの。場所の一覧にいるときは、選んでいる場所
    var location: FileEntry? {
        guard columns.indices.contains(focus) else { return nil }
        return focus == 0 ? columns[0].selected : columns[focus - 1].selected
    }

    /// 開くたびに呼ぶ。場所の先頭（「最近」）を選び、その中身の先頭にフォーカスを置く
    mutating func reset(places: [FileEntry], loader: (FileEntry) -> [FileEntry]) {
        columns = [Column(entries: places, selection: places.isEmpty ? nil : 0)]
        focus = 0
        sync(0, loader: loader)
        if columns.count > 1, !columns[1].entries.isEmpty {
            focus = 1
            columns[1].selection = 0
            sync(1, loader: loader)
        }
    }

    /// 列`i`の選択が変わったあとに呼ぶ。右の列を捨てて、選んだものがフォルダなら中身の列を足す
    private mutating func sync(_ i: Int, loader: (FileEntry) -> [FileEntry]) {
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

    /// 中身を読み直す（開き直したとき・ファイルが増減したとき）。選択は、同じパスがあれば保つ
    mutating func reload(loader: (FileEntry) -> [FileEntry]) {
        guard columns.count > 1 else { return }
        for i in 1..<columns.count {
            guard let parent = columns[i - 1].selected, parent.isContainer else { break }
            let old = columns[i].selected?.path
            let entries = loader(parent)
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
