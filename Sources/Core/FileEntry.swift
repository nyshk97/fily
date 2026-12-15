import Foundation

/// 列・検索結果に出す1件（純粋な値）。`path`は、たどってきた側の絶対パス（シンボリックリンクは、リンクの側のパス）
struct FileEntry: Equatable, Identifiable {
    enum Kind: Equatable {
        /// 場所の一覧の行（「最近」など）。貼る・コピー・ドラッグの対象にしない
        case place(String)
        case folder
        case file
    }

    let path: String
    let name: String
    let kind: Kind
    var added: Date?
    var modified: Date?
    /// 隠しファイルか（表示を切り替えたときに、薄く出す）
    var isHidden = false

    var id: String { path }
    var isPlace: Bool { if case .place = kind { return true } else { return false } }
    /// 中へ入れるか（場所とフォルダ）
    var isContainer: Bool { kind != .file }
    var ext: String { (name as NSString).pathExtension.lowercased() }
}

/// 「最近」の並び（純粋関数）
enum RecentSort {
    /// 並べるときの日時。追加した日時と変更した日時の新しいほう。
    /// ダウンロードしたファイルは変更日時が古いことがあり、上書きの書き出しは追加日時が変わらないため
    static func date(added: Date?, modified: Date?) -> Date {
        max(added ?? .distantPast, modified ?? .distantPast)
    }

    /// 新しい順に並べて、上から`limit`件
    static func sorted(_ entries: [FileEntry], limit: Int = 200) -> [FileEntry] {
        let keyed = entries.map { (date(added: $0.added, modified: $0.modified), $0) }
        return keyed.sorted { a, b in a.0 != b.0 ? a.0 > b.0 : a.1.name < b.1.name }.prefix(limit).map(\.1)
    }
}

/// 経過時間の短い表示（純粋関数）
enum RelativeTime {
    /// 列の行に出す、いちばん短い形。名前の幅を残すため
    static func short(since date: Date, now: Date) -> String {
        let minutes = Int(max(0, now.timeIntervalSince(date)) / 60)
        if minutes < 1 { return "今" }
        if minutes < 60 { return "\(minutes)分" }
        let hours = minutes / 60
        if hours < 24 { return "\(hours)時間" }
        let days = hours / 24
        if days == 1 { return "昨日" }
        if days < 30 { return "\(days)日" }
        if days < 365 { return "\(days / 30)か月" }
        return "\(days / 365)年"
    }

    static func label(since date: Date, now: Date) -> String {
        let seconds = max(0, now.timeIntervalSince(date))
        let minutes = Int(seconds / 60)
        if minutes < 1 { return "たった今" }
        if minutes < 60 { return "\(minutes)分前" }
        let hours = minutes / 60
        if hours < 24 { return "\(hours)時間前" }
        let days = hours / 24
        if days == 1 { return "昨日" }
        if days < 30 { return "\(days)日前" }
        if days < 365 { return "\(days / 30)か月前" }
        return "\(days / 365)年前"
    }
}

/// ホームから見たパスの表示（純粋関数）
enum HomePath {
    /// `/Users/me/station/docs` → `["~", "station", "docs"]`。ホームの外は、先頭を`/`にしてそのまま分ける
    static func components(_ path: String, home: String) -> [String] {
        if path == home { return ["~"] }
        if path.hasPrefix(home + "/") {
            return ["~"] + path.dropFirst(home.count + 1).split(separator: "/").map(String.init)
        }
        return ["/"] + path.split(separator: "/").map(String.init)
    }

    /// `/Users/me/station/docs` → `~/station/docs`
    static func abbreviated(_ path: String, home: String) -> String {
        if path == home { return "~" }
        if path.hasPrefix(home + "/") { return "~" + path.dropFirst(home.count) }
        return path
    }
}
