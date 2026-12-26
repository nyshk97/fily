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
    /// 選んでいる検索の範囲。検索欄を出したときは、今いる場所。実際に探す範囲は`shownScope`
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
    /// 検索結果で2件以上を選んでいるとき（⌘クリック・⇧クリック・⇧↑↓）。主の行は`resultSelection`
    @Published private(set) var resultMulti: MultiSelection?
    /// 検索欄に入れたパスが指すものを、そのまま出しているか（結果はその1件だけ）
    @Published private(set) var showsPath = false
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
    var showsResults: Bool { isSearching && !shownScope.filtersInPlace }

    /// 語に、パスの一部（`docs/a.md`）があるか
    private var hasPathToken: Bool { FileIndex.tokens(query).contains(where: FileIndex.isPathToken) }

    /// 実際に探す範囲。`/`を含む語があるときは、今いる場所の代わりにホーム全体になる
    var shownScope: SearchScope { SearchScope.shown(scope, hasPathToken: hasPathToken) }

    /// 範囲の帯に出すタブ
    var shownTabs: [SearchScope] { SearchScope.shownTabs(scopeTabs, hasPathToken: hasPathToken) }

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
    var nextScope: SearchScope? { showsPath ? nil : SearchScope.next(after: shownScope, in: shownTabs) }

    /// 始めたフォルダの下に、孫より下のものがインデックスにあるか。あれば「フォルダより下」のタブを出す。
    /// インデックスに入れないフォルダ（除外したもの・深い場所のリンクの先・ホームの外）は、何もないのでfalseになる
    private func hasNested(_ s: SearchScope) -> Bool {
        guard case .folder(let path, _, _) = s, path.hasPrefix(Env.home + "/") else { return false }
        return index.index.hasNested(under: String(path.dropFirst(Env.home.count + 1)))
    }

    private func load(_ entry: FileEntry) -> [FileEntry] { Places.load(entry, showHidden: showHidden) }

    /// 選んでいるもの。複数を選んでいるときは、主の行（最後に押した・動かした行）
    var current: FileEntry? {
        showsResults ? (results.indices.contains(resultSelection) ? results[resultSelection] : nil) : browser.current
    }

    /// 渡す操作（掴む・開く・Finderで表示・Quick Look・パスをコピー）の対象。並びは一覧のまま。場所の行は入れない
    var targets: [FileEntry] {
        let all: [FileEntry]
        if showsResults {
            if let m = resultMulti {
                all = results.filter { m.contains($0.path) }
            } else {
                all = current.map { [$0] } ?? []
            }
        } else {
            all = browser.selectedEntries
        }
        return all.filter { !$0.isPlace }
    }

    /// 検索結果の行`row`を選んでいるか
    func isResultSelected(_ row: Int) -> Bool {
        if row == resultSelection { return true }
        guard let m = resultMulti, results.indices.contains(row) else { return false }
        return m.contains(results[row].path)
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
        guard searchActive, s != shownScope, shownTabs.contains(s) else { return }
        scope = s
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
        resultMulti = nil
        showsPath = false
        homeTotal = nil
        subtreeTotal = nil
    }

    func toggleHidden() {
        showHidden.toggle()
        UserDefaults.standard.set(showHidden, forKey: "showHidden")
        reload()
    }

    /// ↑↓。`extend`がtrue（⇧↑↓）なら、起点からそこまでを選ぶ
    func moveVertical(_ delta: Int, extend: Bool = false) {
        if showsResults {
            guard !results.isEmpty else { return }
            let to = max(0, min(results.count - 1, resultSelection + delta))
            if extend { selectResult(to, mode: .extend) } else { selectResult(to) }
        } else if extend {
            browser.extendVertical(delta, loader: load)
        } else {
            browser.moveVertical(delta, loader: load)
        }
    }

    func moveRight() { browser.moveRight(loader: load) }
    func moveLeft() { browser.moveLeft() }

    func select(column: Int, row: Int, mode: SelectMode = .plain) {
        switch mode {
        case .plain: browser.select(column: column, row: row, loader: load)
        case .toggle: browser.toggle(column: column, row: row, loader: load)
        case .extend: browser.extend(column: column, row: row, loader: load)
        }
    }

    /// ⌘A。フォーカスのある列を全部選ぶ
    func selectAll() { browser.selectAll(loader: load) }

    func selectResult(_ row: Int, mode: SelectMode = .plain) {
        guard results.indices.contains(row) else { return }
        guard mode != .plain else {
            resultMulti = nil
            resultSelection = row
            return
        }
        let order = results.map(\.path)
        var s = resultMulti ?? MultiSelection(results.indices.contains(resultSelection) ? results[resultSelection].path : nil)
        if mode == .toggle { s.toggle(order[row], order: order) } else { s.extend(to: order[row], order: order) }
        resultMulti = s.count >= 2 ? s : nil
        // 全部外したときは、Finderと違って何も選んでいない状態は作らず、押した行を主の行のままにする
        resultSelection = s.cursor.flatMap { order.firstIndex(of: $0) } ?? row
    }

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
            resultMulti = nil
            showsPath = false
            homeTotal = nil
            subtreeTotal = nil
            resultSelection = 0
            return
        }
        // 今いる場所は、列の中身を名前で絞るだけ（並びは列のまま、下の階層は探さない）
        if let c = searchColumn { browser.applyFilter(q, column: c, loader: load) }
        // ホーム全体とフォルダより下は、範囲がほかのときも、タブの件数のために探す
        let current = shownScope
        let home = Env.home
        let paths = PathQuery.candidates(q, home: home)
        let words = PathQuery.indexQuery(q, home: home)
        // 「フォルダより下」のタブがあれば、そのフォルダ（ホームから見たパス）
        let subtreeFolder: String? = scopeTabs.lazy.compactMap { s -> String? in
            if case .subtree(let path, _, _) = s { return String(path.dropFirst(home.count + 1)) }
            return nil
        }.first
        searchQueue.async { [weak self] in
            guard let self else { return }
            let t0 = Date()
            let cancelled = { self.currentGeneration() != g }
            // パスを入れたときは、範囲に関係なく、そこにあるものをそのまま出す。インデックスに入れていない場所でもよい。
            // つながらないボリュームのパスだと待たされることがあるので、画面のスレッドでは確認しない
            if let hit = paths.lazy.compactMap({ DirectoryLister.entry(for: URL(fileURLWithPath: $0), path: $0) }).first {
                DispatchQueue.main.async {
                    guard self.currentGeneration() == g else { return }
                    self.results = [hit]
                    self.resultMulti = nil
                    self.resultSelection = 0
                    self.homeTotal = nil
                    self.subtreeTotal = nil
                    self.showsPath = true
                    Log.write("search.path kind=\(hit.kind == .folder ? "folder" : "file")")
                }
                return
            }
            guard let all = self.index.index.search(words, limit: 200, isCancelled: cancelled) else { return }
            var below: FileIndex.Result?
            if let folder = subtreeFolder {
                guard let r = self.index.index.search(words, under: folder, limit: 200, isCancelled: cancelled) else { return }
                below = r
            }
            var shown = all
            if case .subtree = current, let below { shown = below }
            let entries = shown.items.map { item in
                FileEntry(path: home + "/" + item.path, name: (item.path as NSString).lastPathComponent,
                          kind: item.isDirectory ? .folder : .file, added: nil, modified: Date(timeIntervalSince1970: item.modified),
                          isHidden: IndexRules.isHidden(item.path))
            }
            let ms = Date().timeIntervalSince(t0) * 1000
            DispatchQueue.main.async {
                guard self.currentGeneration() == g else { return }
                self.showsPath = false
                self.results = entries
                self.homeTotal = all.total
                self.subtreeTotal = below?.total
                // 複数を選んでいたら、新しい結果に残ったものだけを選んだままにする
                var kept = self.resultMulti
                kept?.prune(to: entries.map(\.path))
                self.resultMulti = (kept?.count ?? 0) >= 2 ? kept : nil
                self.resultSelection = self.resultMulti?.cursor.flatMap { p in entries.firstIndex { $0.path == p } } ?? 0
                let local = self.total(in: self.localScope).map(String.init) ?? "-"
                let sub = below.map { String($0.total) } ?? "-"
                Log.write("search.done scope=\(current.label) tokens=\(FileIndex.tokens(q).count) home=\(all.total) subtree=\(sub) local=\(local) ms=\(String(format: "%.1f", ms))")
            }
        }
    }
}
