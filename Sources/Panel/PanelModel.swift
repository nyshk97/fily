import AppKit
import Combine

/// パネルの状態
final class PanelModel: ObservableObject {
    @Published var query = "" {
        didSet { if query != oldValue { runSearch() } }
    }
    @Published private(set) var browser = ColumnBrowser(listPlace: Places.recentPath)
    /// 検索欄を出しているか。虫眼鏡か⌘Fで出し、Escで戻す
    @Published private(set) var searchActive = false
    /// 今の検索の範囲。検索欄を出したときは、今いる場所
    @Published private(set) var scope: SearchScope = .home
    /// 検索欄を出したときにいた場所。ホーム全体まで広げたあと、⌘Fでここに戻す
    @Published private(set) var localScope: SearchScope = .home
    /// 範囲の帯のタブ。検索欄を出したときに決める（始めた場所、フォルダならそのフォルダより下、ホーム）
    @Published private(set) var scopeTabs: [SearchScope] = []
    /// 検索欄を出したときに、今いる場所の中身を出していた列。範囲が今いる場所のときは、この列をその場で絞り込む。
    /// 始めた場所がホームならnil（列は絞り込まず、ホーム全体を探す）
    private(set) var searchColumn: Int?
    /// 隠しファイルを列に出すか（⌘⇧.で切り替える。次に開いたときも同じ）
    @Published private(set) var showHidden = UserDefaults.standard.bool(forKey: "showHidden")
    /// インデックスで探した結果（上から200件）。範囲がホーム全体かフォルダより下のときだけ、列の代わりに出す
    @Published private(set) var results: [FileEntry] = []
    /// ホーム全体で当たる件数。範囲の帯のホームのタブに出す。まだ数えていなければnil
    @Published private(set) var homeTotal: Int?
    /// 始めたフォルダより下で当たる件数。範囲の帯の「フォルダより下」のタブに出す。タブがないときと、まだ数えていないときはnil
    @Published private(set) var subtreeTotal: Int?
    @Published private(set) var resultSelection = 0
    /// 経過時間の表示の基準。開いたときに決める
    @Published private(set) var now = Date()
    /// フルディスクアクセスがないときに、パネルの下に出す知らせ。開いたときに確認する
    @Published private(set) var notice: String?
    let thumbnails = ThumbnailStore()
    let index: HomeIndex

    private let searchQueue = DispatchQueue(label: "fily.search", qos: .userInitiated)
    private let generationLock = NSLock()
    private var generation = 0

    init(index: HomeIndex) {
        self.index = index
    }

    /// 検索欄に語があるか
    var isSearching: Bool { searchActive && !FileIndex.tokens(query).isEmpty }

    /// 列の代わりに、インデックスで探した結果を出すか（範囲がホーム全体かフォルダより下）。
    /// 範囲が今いる場所のときは、列をその場で絞り込むので出さない
    var showsResults: Bool { isSearching && !scope.filtersInPlace }

    /// 範囲の名前。ホームは、場所の一覧と同じ名前（`Env.homeName`）で出す
    func name(of s: SearchScope) -> String { s == .home ? Env.homeName : s.label }

    /// 範囲の帯のタブに出す件数。今いる場所は絞り込んだ列の行の数、フォルダより下とホームはインデックスで当たった数。
    /// 語がないときと、まだ数えていないときはnil
    func total(in s: SearchScope) -> Int? {
        guard isSearching else { return nil }
        if s == .home { return homeTotal }
        if case .subtree = s { return subtreeTotal }
        guard let f = browser.filter, browser.columns.indices.contains(f.column) else { return nil }
        return browser.columns[f.column].entries.count
    }

    /// 列`column`の行を押したとき、先に検索をやめるか。今いる場所より左（場所の一覧など）を押したら、別の場所へ移るのでやめる
    func endsSearchOnSelect(column: Int) -> Bool {
        searchActive && column < (searchColumn ?? 1)
    }

    /// ⌘Fで切り替える先。タブの並びの次（直下 → フォルダより下 → ホーム → 直下）。始めた場所がホームなら、ない
    var nextScope: SearchScope? { SearchScope.next(after: scope, in: scopeTabs) }

    /// 始めたフォルダの下に、孫より下のものがインデックスにあるか。あれば「フォルダより下」のタブを出す。
    /// インデックスに入れないフォルダ（除外したもの・深い場所のリンクの先・ホームの外）は、何もないのでfalseになる
    private func hasNested(_ s: SearchScope) -> Bool {
        guard case .folder(let path, _, _) = s, path.hasPrefix(Env.home + "/") else { return false }
        return index.index.hasNested(under: String(path.dropFirst(Env.home.count + 1)))
    }

    private func load(_ entry: FileEntry) -> [FileEntry] { Places.load(entry, showHidden: showHidden) }

    /// 選んでいるもの
    var current: FileEntry? {
        showsResults ? (results.indices.contains(resultSelection) ? results[resultSelection] : nil) : browser.current
    }

    /// 列1が「最近」の一覧か（経過時間を出すかどうかに使う）
    var showsRecents: Bool { browser.columns.first?.selected?.path == Places.recentPath }

    /// 開くたびに呼ぶ。検索をやめて、「最近」のいちばん新しいものを選ぶ
    func reset() {
        now = Date()
        notice = Permissions.hasFullDiskAccess ? nil : "フルディスクアクセスがないので、読めないフォルダがあります。メニューバーのFilyから許可できます"
        endSearch()
        browser.reset(places: Places.all(), loader: load)
    }

    /// 検索欄を出す。範囲は今いる場所（選んでいるものがフォルダならそのフォルダ、ファイルならその列のフォルダ）
    func beginSearch() {
        let s = SearchScope.of(browser.location, home: Env.home, recentPath: Places.recentPath)
        localScope = s
        scopeTabs = SearchScope.tabs(local: s, hasNested: hasNested(s))
        searchColumn = s == .home ? nil : browser.locationColumn
        scope = s
        searchActive = true
        runSearch()
    }

    /// ⌘F。範囲を1段ずつ広げ、ホーム全体の次は始めた場所に戻す。打った語はそのまま
    func toggleScope() {
        guard searchActive, let next = nextScope else { return }
        scope = next
        runSearch()
    }

    /// 範囲の帯のタブを押した。そのタブの範囲にする
    func setScope(_ s: SearchScope) {
        guard searchActive, s != scope, scopeTabs.contains(s) else { return }
        scope = s
        runSearch()
    }

    /// ホーム全体に広げる（欄が空のときのBackspace）
    func widenScope() {
        guard searchActive, scope != .home else { return }
        scope = .home
        runSearch()
    }

    /// 検索をやめる。絞り込んでいた列は元の中身に戻し、選んでいたものは選んだまま
    func endSearch() {
        searchActive = false
        scope = .home
        localScope = .home
        scopeTabs = []
        query = ""
        browser.clearFilter(loader: load)
        searchColumn = nil
        results = []
        homeTotal = nil
        subtreeTotal = nil
    }

    func toggleHidden() {
        showHidden.toggle()
        UserDefaults.standard.set(showHidden, forKey: "showHidden")
        reload()
    }

    func moveVertical(_ delta: Int) {
        if showsResults {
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

    /// 今いる場所の列はその場で絞り込み、ホーム全体は別のスレッドで探す。次の文字が打たれたら、前の検索は途中でやめる
    private func runSearch() {
        generationLock.lock()
        generation += 1
        let g = generation
        generationLock.unlock()
        let q = query
        guard isSearching else {
            browser.clearFilter(loader: load)
            results = []
            homeTotal = nil
            subtreeTotal = nil
            resultSelection = 0
            return
        }
        // 今いる場所は、列の中身を名前で絞るだけ（並びは列のまま、下の階層は探さない）
        if let c = searchColumn { browser.applyFilter(q, column: c, loader: load) }
        // ホーム全体とフォルダより下は、範囲がほかのときも、タブの件数のために探す
        let current = scope
        let home = Env.home
        // 「フォルダより下」のタブがあれば、そのフォルダ（ホームから見たパス）
        let subtreeFolder: String? = scopeTabs.lazy.compactMap { s -> String? in
            if case .subtree(let path, _, _) = s { return String(path.dropFirst(home.count + 1)) }
            return nil
        }.first
        searchQueue.async { [weak self] in
            guard let self else { return }
            let t0 = Date()
            let cancelled = { self.currentGeneration() != g }
            guard let all = self.index.index.search(q, limit: 200, isCancelled: cancelled) else { return }
            var below: FileIndex.Result?
            if let folder = subtreeFolder {
                guard let r = self.index.index.search(q, under: folder, limit: 200, isCancelled: cancelled) else { return }
                below = r
            }
            var shown = all
            if case .subtree = current, let below { shown = below }
            let entries = shown.items.map { item in
                FileEntry(path: home + "/" + item.path, name: (item.path as NSString).lastPathComponent,
                          kind: item.isDirectory ? .folder : .file, added: nil, modified: Date(timeIntervalSince1970: item.modified))
            }
            let ms = Date().timeIntervalSince(t0) * 1000
            DispatchQueue.main.async {
                guard self.currentGeneration() == g else { return }
                self.results = entries
                self.homeTotal = all.total
                self.subtreeTotal = below?.total
                self.resultSelection = 0
                let local = self.total(in: self.localScope).map(String.init) ?? "-"
                let sub = below.map { String($0.total) } ?? "-"
                Log.write("search.done scope=\(current.label) tokens=\(FileIndex.tokens(q).count) home=\(all.total) subtree=\(sub) local=\(local) ms=\(String(format: "%.1f", ms))")
            }
        }
    }
}
