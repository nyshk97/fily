import AppKit
import Combine

/// パネルの状態
final class PanelModel: ObservableObject {
    @Published var query = "" {
        didSet { if query != oldValue { runSearch() } }
    }
    @Published private(set) var browser = ColumnBrowser()
    /// 検索欄を出しているか。虫眼鏡か⌘Fで出し、Escで戻す
    @Published private(set) var searchActive = false
    /// 今の検索の範囲。検索欄を出したときは、今いる場所
    @Published private(set) var scope: SearchScope = .home
    /// 検索欄を出したときにいた場所。ホーム全体に広げたあと、⌘Fでここに戻す
    @Published private(set) var localScope: SearchScope = .home
    /// もう一方の範囲（`otherScope`）で当たる件数。結果の下の「ホーム全体ではN件」に出す
    @Published private(set) var otherTotal: Int?
    /// 隠しファイルを列に出すか（⌘⇧.で切り替える。次に開いたときも同じ）
    @Published private(set) var showHidden = UserDefaults.standard.bool(forKey: "showHidden")
    /// 検索結果（上から200件）
    @Published private(set) var results: [FileEntry] = []
    @Published private(set) var resultTotal = 0
    @Published private(set) var resultSelection = 0
    /// 経過時間の表示の基準。開いたときに決める
    @Published private(set) var now = Date()
    /// フルディスクアクセスがないときに、パネルの下に出す知らせ。開いたときに確認する
    @Published private(set) var notice: String?
    /// キーの案内に出す、Enterでペーストする先。開いたときの前面のアプリで決める
    @Published private(set) var pasteHint: PasteHint = .paste(app: nil)
    private(set) var pasteIcon: NSImage?
    let thumbnails = ThumbnailStore()
    let index: HomeIndex

    /// 範囲の中身をどこから探すか
    private enum Source {
        /// インデックス。`folder`はホームから見たパスで、nilならホーム全体
        case index(folder: String?)
        /// 手元の一覧（「最近」と、インデックスに入れないフォルダの中身）。語は`base`より下の部分に当てる
        case list([FileEntry], base: String)
    }
    /// `localScope`の中身の探し方。検索欄を出したときに決める
    private var localSource: Source = .index(folder: nil)

    private let searchQueue = DispatchQueue(label: "fily.search", qos: .userInitiated)
    private let generationLock = NSLock()
    private var generation = 0

    init(index: HomeIndex) {
        self.index = index
    }

    /// 検索欄に語があるか。あるときは、列の代わりに検索結果を出す
    var isSearching: Bool { searchActive && !FileIndex.tokens(query).isEmpty }

    /// ⌘Fで切り替える先。今がホーム全体なら始めた場所、そうでなければホーム全体。始めた場所がホームなら、ない
    var otherScope: SearchScope? {
        if scope != .home { return .home }
        return localScope != .home ? localScope : nil
    }

    private func load(_ entry: FileEntry) -> [FileEntry] { Places.load(entry, showHidden: showHidden) }

    /// 選んでいるもの
    var current: FileEntry? {
        isSearching ? (results.indices.contains(resultSelection) ? results[resultSelection] : nil) : browser.current
    }

    /// 列1が「最近」の一覧か（経過時間を出すかどうかに使う）
    var showsRecents: Bool { browser.columns.first?.selected?.path == Places.recentPath }

    /// 開くたびに呼ぶ。検索をやめて、「最近」のいちばん新しいものを選ぶ
    func reset() {
        now = Date()
        notice = Permissions.hasFullDiskAccess ? nil : "フルディスクアクセスがないので、読めないフォルダがあります。メニューバーのFilyから許可できます"
        // Filyは前面のアプリを切り替えないので、今の前面のアプリがEnterでペーストする先になる
        let front = NSWorkspace.shared.frontmostApplication
        let frontIsSelf = front?.processIdentifier == ProcessInfo.processInfo.processIdentifier
        pasteIcon = frontIsSelf ? nil : front?.icon
        pasteHint = PasteHint.of(frontName: front?.localizedName, frontIsSelf: frontIsSelf, canPaste: Permissions.hasAccessibility)
        endSearch()
        browser.reset(places: Places.all(), loader: load)
    }

    /// 検索欄を出す。範囲は今いる場所
    func beginSearch() {
        let s = SearchScope.of(browser.location, home: Env.home, recentPath: Places.recentPath)
        localScope = s
        localSource = source(for: s)
        scope = s
        searchActive = true
        runSearch()
    }

    /// ⌘F。ホーム全体と、始めた場所を切り替える。打った語はそのまま
    func toggleScope() {
        guard searchActive, let other = otherScope else { return }
        scope = other
        runSearch()
    }

    /// ホーム全体に広げる（欄が空のときのBackspace・チップの×）
    func widenScope() {
        guard searchActive, scope != .home else { return }
        scope = .home
        runSearch()
    }

    /// 検索をやめて、打つ前にいた場所に戻る
    func endSearch() {
        searchActive = false
        scope = .home
        localScope = .home
        localSource = .index(folder: nil)
        query = ""
        otherTotal = nil
    }

    /// 範囲の中身の探し方。フォルダは、インデックスに中身が入っていればインデックスで探し（下の階層も含む）、
    /// 入っていなければ（`node_modules`の中、深い場所のリンクの先など）、そのフォルダの直下だけを絞る
    private func source(for s: SearchScope) -> Source {
        let home = Env.home
        switch s {
        case .home:
            return .index(folder: nil)
        case .recent:
            return .list(Places.recents(), base: home)
        case .folder(let path, _, _):
            if path.hasPrefix(home + "/") {
                let relative = String(path.dropFirst(home.count + 1))
                if index.index.contains(under: relative) { return .index(folder: relative) }
            }
            let list = DirectoryLister.entries(in: path, showHidden: showHidden).sorted { ($0.modified ?? .distantPast) > ($1.modified ?? .distantPast) }
            return .list(list, base: path)
        }
    }

    func toggleHidden() {
        showHidden.toggle()
        UserDefaults.standard.set(showHidden, forKey: "showHidden")
        reload()
    }

    func moveVertical(_ delta: Int) {
        if isSearching {
            guard !results.isEmpty else { return }
            resultSelection = max(0, min(results.count - 1, resultSelection + delta))
        } else {
            browser.moveVertical(delta, loader: load)
        }
    }

    func moveRight() { browser.moveRight(loader: load) }
    func moveLeft() { browser.moveLeft() }
    func select(column: Int, row: Int) { browser.select(column: column, row: row, loader: load) }
    func selectResult(_ row: Int) { if results.indices.contains(row) { resultSelection = row } }

    /// フォルダの中身を読み直す（ファイルが増減したとき）
    func reload() {
        now = Date()
        browser.reload(loader: load)
    }

    // MARK: - 検索

    private func currentGeneration() -> Int {
        generationLock.lock(); defer { generationLock.unlock() }
        return generation
    }

    /// 別のスレッドで探す。次の文字が打たれたら、前の検索は途中でやめる
    private func runSearch() {
        generationLock.lock()
        generation += 1
        let g = generation
        generationLock.unlock()
        let q = query
        guard isSearching else {
            results = []
            resultTotal = 0
            resultSelection = 0
            otherTotal = nil
            return
        }
        let main = scope == localScope ? localSource : .index(folder: nil)
        let other: Source? = otherScope.map { $0 == localScope ? localSource : .index(folder: nil) }
        let scopeLabel = scope.label
        searchQueue.async { [weak self] in
            guard let self else { return }
            let t0 = Date()
            guard let r = self.find(q, in: main, limit: 200, generation: g) else { return }
            // もう一方の範囲は件数だけが必要
            var otherCount: Int?
            if let other {
                guard let o = self.find(q, in: other, limit: 1, generation: g) else { return }
                otherCount = o.total
            }
            let ms = Date().timeIntervalSince(t0) * 1000
            DispatchQueue.main.async {
                guard self.currentGeneration() == g else { return }
                self.results = r.items
                self.resultTotal = r.total
                self.otherTotal = otherCount
                self.resultSelection = 0
                Log.write("search.done scope=\(scopeLabel) tokens=\(FileIndex.tokens(q).count) total=\(r.total) other=\(otherCount.map(String.init) ?? "-") ms=\(String(format: "%.1f", ms))")
            }
        }
    }

    /// 1つの範囲で探す。途中で次の文字が打たれたらnil
    private func find(_ q: String, in source: Source, limit: Int, generation g: Int) -> (items: [FileEntry], total: Int)? {
        switch source {
        case .index(let folder):
            guard let r = index.index.search(q, under: folder, limit: limit, isCancelled: { self.currentGeneration() != g }) else { return nil }
            let home = Env.home
            let entries = r.items.map { item in
                FileEntry(path: home + "/" + item.path, name: (item.path as NSString).lastPathComponent,
                          kind: item.isDirectory ? .folder : .file, added: nil, modified: Date(timeIntervalSince1970: item.modified))
            }
            return (entries, r.total)
        case .list(let entries, let base):
            return EntryFilter.filter(entries, query: q, base: base, limit: limit)
        }
    }
}
