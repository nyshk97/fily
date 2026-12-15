import AppKit
import Combine

/// パネルの状態
final class PanelModel: ObservableObject {
    @Published var query = "" {
        didSet { if query != oldValue { runSearch() } }
    }
    @Published private(set) var browser = ColumnBrowser()
    /// 検索結果（上から200件）
    @Published private(set) var results: [FileEntry] = []
    @Published private(set) var resultTotal = 0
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

    /// 検索欄に語があるか。あるときは、列の代わりに検索結果を出す
    var isSearching: Bool { !FileIndex.tokens(query).isEmpty }

    /// 選んでいるもの
    var current: FileEntry? {
        isSearching ? (results.indices.contains(resultSelection) ? results[resultSelection] : nil) : browser.current
    }

    /// 列1が「最近」の一覧か（経過時間を出すかどうかに使う）
    var showsRecents: Bool { browser.columns.first?.selected?.path == Places.recentPath }

    /// 開くたびに呼ぶ。検索欄を空にして、「最近」のいちばん新しいものを選ぶ
    func reset() {
        now = Date()
        notice = Permissions.hasFullDiskAccess ? nil : "フルディスクアクセスがないので、読めないフォルダがあります。メニューバーのFilyから許可できます"
        query = ""
        browser.reset(places: Places.all(), loader: Places.load)
    }

    func moveVertical(_ delta: Int) {
        if isSearching {
            guard !results.isEmpty else { return }
            resultSelection = max(0, min(results.count - 1, resultSelection + delta))
        } else {
            browser.moveVertical(delta, loader: Places.load)
        }
    }

    func moveRight() { browser.moveRight(loader: Places.load) }
    func moveLeft() { browser.moveLeft() }
    func select(column: Int, row: Int) { browser.select(column: column, row: row, loader: Places.load) }
    func selectResult(_ row: Int) { if results.indices.contains(row) { resultSelection = row } }

    /// フォルダの中身を読み直す（ファイルが増減したとき）
    func reload() {
        now = Date()
        browser.reload(loader: Places.load)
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
            return
        }
        searchQueue.async { [weak self] in
            guard let self else { return }
            let t0 = Date()
            guard let r = self.index.index.search(q, isCancelled: { self.currentGeneration() != g }) else { return }
            let ms = Date().timeIntervalSince(t0) * 1000
            let home = Env.home
            let entries = r.items.map { item in
                FileEntry(path: home + "/" + item.path, name: (item.path as NSString).lastPathComponent,
                          kind: item.isDirectory ? .folder : .file, added: nil, modified: Date(timeIntervalSince1970: item.modified))
            }
            DispatchQueue.main.async {
                guard self.currentGeneration() == g else { return }
                self.results = entries
                self.resultTotal = r.total
                self.resultSelection = 0
                Log.write("search.done tokens=\(FileIndex.tokens(q).count) total=\(r.total) ms=\(String(format: "%.1f", ms))")
            }
        }
    }
}
