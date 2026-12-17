import Foundation

/// 行を押したときの選び方。Finderと同じく、⌘を押しながらで足し引き、⇧を押しながらで範囲
enum SelectMode: Equatable {
    case plain
    /// ⌘クリック。選んでいなければ足し、選んでいれば外す
    case toggle
    /// ⇧クリック。起点からその行までを選ぶ
    case extend
}

/// 1つの一覧（列・検索結果）の中で、複数のものを選ぶ（純粋な値）。⌘クリックで足し引きし、⇧クリックと⇧↑↓で起点からの範囲を選ぶ。
/// 行の番号ではなくパスで持つ。絞り込みや読み直しで並びが変わっても、選んだものを保つため
struct MultiSelection: Equatable {
    /// 選んでいるもの
    private(set) var paths: Set<String>
    /// 主の行。最後に押した・動かした行で、↑↓と⇧↑↓はここから動く。パスの表示もこれ
    private(set) var cursor: String?
    /// ⇧で範囲を選ぶときの起点
    private(set) var anchor: String?
    /// 起点を決めたときに選んでいたもの。⇧で選ぶ範囲は、これに足す（⇧で範囲を縮めても、⌘クリックで足したものを残すため）
    private var base: Set<String> = []

    /// `path`だけを選んだ状態。nilなら何も選んでいない
    init(_ path: String?) {
        paths = path.map { [$0] } ?? []
        cursor = path
        anchor = path
    }

    /// `order`を全部選んだ状態（⌘A）。主の行は`cursor`（一覧になければ先頭）
    static func all(_ order: [String], cursor: String?) -> MultiSelection {
        let c = cursor.flatMap { order.contains($0) ? $0 : nil } ?? order.first
        var s = MultiSelection(c)
        s.paths = Set(order)
        return s
    }

    var count: Int { paths.count }
    func contains(_ path: String) -> Bool { paths.contains(path) }

    /// ⌘クリック。選んでいなければ足し、選んでいれば外す。`order`は一覧の並び（主の行を外したとき、次の主の行を決める）
    mutating func toggle(_ path: String, order: [String]) {
        if paths.contains(path) {
            paths.remove(path)
            if cursor == path { cursor = order.first(where: paths.contains) }
        } else {
            paths.insert(path)
            cursor = path
        }
        anchor = cursor
        base = paths
    }

    /// ⇧クリック・⇧↑↓。起点から`path`までを選ぶ。起点が一覧にない（絞り込みで消えた）ときは、`path`だけを選ぶ
    mutating func extend(to path: String, order: [String]) {
        guard let anchor, let a = order.firstIndex(of: anchor), let b = order.firstIndex(of: path) else {
            self = MultiSelection(path)
            return
        }
        paths = base.union(order[min(a, b)...max(a, b)])
        cursor = path
    }

    /// 一覧にないもの（絞り込み・読み直しで消えたもの）を外す。主の行が消えたら、残ったものの先頭にする
    mutating func prune(to order: [String]) {
        let present = Set(order)
        paths.formIntersection(present)
        base.formIntersection(present)
        if let c = cursor, !paths.contains(c) { cursor = order.first(where: paths.contains) }
        if let a = anchor, !present.contains(a) { anchor = cursor }
    }
}
