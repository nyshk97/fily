import XCTest

final class PanelPlacementTests: XCTestCase {
    private let visible = CGRect(x: 0, y: 0, width: 1728, height: 1080)
    private let size = CGSize(width: 720, height: 400)

    func testPlacesBelowRightOfCursor() {
        let f = PanelPlacement.frame(size: size, anchor: CGPoint(x: 300, y: 900), visible: visible)
        XCTAssertEqual(f.minX, 300)
        XCTAssertEqual(f.maxY, 894) // カーソルの下にgapの6ptを空ける
    }

    func testFlipsAboveWhenNoRoomBelow() {
        let f = PanelPlacement.frame(size: size, anchor: CGPoint(x: 300, y: 200), visible: visible)
        XCTAssertEqual(f.minY, 206)
    }

    func testShiftsLeftAtRightEdge() {
        let f = PanelPlacement.frame(size: size, anchor: CGPoint(x: 1700, y: 900), visible: visible)
        XCTAssertEqual(f.maxX, 1720) // 右端からmarginの8pt内側
    }
}

final class ScreenPickTests: XCTestCase {
    func testPicksScreenContainingPoint() {
        let frames = [CGRect(x: 0, y: 0, width: 1728, height: 1117), CGRect(x: 1728, y: 0, width: 2560, height: 1440)]
        XCTAssertEqual(ScreenPick.index(containing: CGPoint(x: 2000, y: 500), in: frames), 1)
        XCTAssertEqual(ScreenPick.index(containing: CGPoint(x: 100, y: 1117), in: frames), 0) // 上端ちょうど
        XCTAssertEqual(ScreenPick.index(containing: CGPoint(x: -50, y: -50), in: frames), 0) // どれにも入らない
    }
}

final class ColumnBrowserTests: XCTestCase {
    private func place(_ name: String) -> FileEntry { FileEntry(path: "place:" + name, name: name, kind: .place(name)) }
    private func dir(_ path: String) -> FileEntry { FileEntry(path: path, name: (path as NSString).lastPathComponent, kind: .folder) }
    private func file(_ path: String) -> FileEntry { FileEntry(path: path, name: (path as NSString).lastPathComponent, kind: .file) }

    private var tree: [String: [FileEntry]] {
        [
            "place:最近": [file("/h/Downloads/a.png"), file("/h/Desktop/b.pdf")],
            "place:ホーム": [dir("/h/station"), file("/h/memo.md"), dir("/h/empty")],
            "/h/station": [file("/h/station/CHANGELOG.md"), dir("/h/station/docs")],
            "/h/station/docs": [file("/h/station/docs/operations.md"), dir("/h/station/docs/workbench")],
            "/h/station/docs/workbench": [file("/h/station/docs/workbench/ui.md")],
            "/h/empty": [],
        ]
    }
    private func load(_ e: FileEntry) -> [FileEntry] { tree[e.path] ?? [] }
    private func make() -> ColumnBrowser {
        var b = ColumnBrowser(listPlace: "place:最近")
        b.reset(places: [place("最近"), place("ホーム")], loader: load)
        return b
    }

    func testResetSelectsNewestRecent() {
        let b = make()
        XCTAssertEqual(b.focus, 1)
        XCTAssertEqual(b.current?.name, "a.png")
        XCTAssertEqual(b.panes(count: 3, skipPlaces: true), [.column(1), .preview(file("/h/Downloads/a.png")), .empty])
    }

    func testVerticalMoveUpdatesPreviewAndClamps() {
        var b = make()
        b.moveVertical(1, loader: load)
        XCTAssertEqual(b.current?.name, "b.pdf")
        b.moveVertical(5, loader: load)
        XCTAssertEqual(b.current?.name, "b.pdf")
        b.moveVertical(-9, loader: load)
        XCTAssertEqual(b.current?.name, "a.png")
    }

    func testEnterFoldersAndBack() {
        var b = make()
        XCTAssertTrue(b.moveLeft()) // 場所の列へ
        XCTAssertEqual(b.focus, 0)
        b.moveVertical(1, loader: load) // ホーム
        XCTAssertEqual(b.columns[1].entries.map(\.name), ["station", "memo.md", "empty"])
        XCTAssertNil(b.columns[1].selection)
        XCTAssertTrue(b.moveRight(loader: load)) // station
        XCTAssertEqual(b.current?.name, "station")
        XCTAssertTrue(b.moveRight(loader: load)) // CHANGELOG.md
        XCTAssertEqual(b.current?.name, "CHANGELOG.md")
        XCTAssertFalse(b.moveRight(loader: load)) // ファイルには入れない
        b.moveVertical(1, loader: load) // docs
        XCTAssertTrue(b.moveRight(loader: load)) // operations.md
        XCTAssertEqual(b.current?.path, "/h/station/docs/operations.md")
        // 場所は別に出す。右の3つだけが見える
        XCTAssertEqual(b.panes(count: 3, skipPlaces: true), [.column(2), .column(3), .preview(file("/h/station/docs/operations.md"))])
        XCTAssertTrue(b.moveLeft())
        XCTAssertEqual(b.current?.name, "docs")
        XCTAssertNil(b.columns[3].selection) // 戻った先の右の列は、選択を外して残す
        XCTAssertEqual(b.panes(count: 3, skipPlaces: true), [.column(1), .column(2), .column(3)])
    }

    func testCannotEnterEmptyFolder() {
        var b = make()
        b.moveLeft()
        b.moveVertical(1, loader: load)
        b.moveRight(loader: load)
        b.moveVertical(2, loader: load) // empty
        XCTAssertEqual(b.current?.name, "empty")
        XCTAssertFalse(b.moveRight(loader: load))
        XCTAssertEqual(b.panes(count: 3, skipPlaces: true), [.column(1), .column(2), .empty])
    }

    func testClickSelectsAndTruncates() {
        var b = make()
        b.select(column: 0, row: 1, loader: load)
        b.select(column: 1, row: 0, loader: load)
        b.select(column: 2, row: 1, loader: load)
        XCTAssertEqual(b.columns.count, 4)
        b.select(column: 1, row: 1, loader: load) // memo.md
        XCTAssertEqual(b.columns.count, 2)
        XCTAssertEqual(b.focus, 1)
        XCTAssertEqual(b.panes(count: 2, skipPlaces: false), [.column(1), .preview(file("/h/memo.md"))])
    }

    func testReloadKeepsSelectionByPath() {
        var b = make()
        b.moveVertical(1, loader: load) // b.pdf
        let newer = file("/h/Downloads/new.png")
        b.reload(loader: { e in e.path == "place:最近" ? [newer] + self.load(e) : self.load(e) })
        XCTAssertEqual(b.columns[1].entries.count, 3)
        XCTAssertEqual(b.current?.name, "b.pdf")
    }

    func testReloadWhenSelectedDisappears() {
        var b = make()
        b.moveVertical(1, loader: load) // b.pdf
        b.reload(loader: { e in e.path == "place:最近" ? [self.file("/h/Downloads/a.png")] : self.load(e) })
        XCTAssertEqual(b.current?.name, "a.png")
    }

    /// 今いる場所は、選んでいるものがフォルダならそのフォルダ、ファイルならその列のフォルダ（Finderのカラム表示と同じ）
    func testLocationFollowsSelectedFolder() {
        var b = make()
        XCTAssertEqual(b.location?.name, "最近") // 開いた直後は「最近」の中にいる
        b.moveLeft()
        XCTAssertEqual(b.location?.name, "最近") // 場所の一覧では、選んでいる場所
        XCTAssertEqual(b.locationColumn, 1)
        b.moveVertical(1, loader: load)
        XCTAssertEqual(b.location?.name, "ホーム")
        b.moveRight(loader: load) // ホームの列で、先頭のstationを選んだ。選んだだけで、stationが今いる場所になる
        XCTAssertEqual(b.focus, 1)
        XCTAssertEqual(b.location?.path, "/h/station")
        XCTAssertEqual(b.locationColumn, 2) // 中身は右の列
        b.moveVertical(1, loader: load) // memo.md。ファイルを選んでいるときは、その列のフォルダ
        XCTAssertEqual(b.location?.name, "ホーム")
        XCTAssertEqual(b.locationColumn, 1)
        b.moveVertical(1, loader: load) // empty。中身が空のフォルダでも同じ
        XCTAssertEqual(b.location?.path, "/h/empty")
        XCTAssertEqual(b.locationColumn, 2)
        b.moveVertical(-2, loader: load)
        b.moveRight(loader: load) // stationの中へ。先頭はCHANGELOG.md
        XCTAssertEqual(b.location?.path, "/h/station")
        XCTAssertEqual(b.locationColumn, 2)
        b.moveVertical(1, loader: load) // docs
        XCTAssertEqual(b.location?.path, "/h/station/docs")
        XCTAssertEqual(b.locationColumn, 3)
    }

    /// 「最近」の一覧の中では、フォルダを選んでいても「最近」のまま。中へ入れば、そのフォルダになる
    func testLocationStaysInRecentList() {
        let unzipped = dir("/h/Downloads/unzipped")
        let loader: (FileEntry) -> [FileEntry] = { e in
            e.path == "place:最近" ? [unzipped, self.file("/h/Downloads/a.png")] : e.path == unzipped.path ? [self.file("/h/Downloads/unzipped/x.txt")] : self.load(e)
        }
        var b = ColumnBrowser(listPlace: "place:最近")
        b.reset(places: [place("最近"), place("ホーム")], loader: loader)
        XCTAssertEqual(b.current?.name, "unzipped") // 開いた直後に、いちばん新しいものとしてフォルダが選ばれている
        XCTAssertEqual(b.location?.name, "最近")
        XCTAssertEqual(b.locationColumn, 1)
        b.moveRight(loader: loader)
        XCTAssertEqual(b.location?.path, unzipped.path)
        XCTAssertEqual(b.locationColumn, 2)
        // 一覧の場所を渡していなければ、ほかの列と同じく、選んだフォルダになる
        var plain = ColumnBrowser()
        plain.reset(places: [place("最近"), place("ホーム")], loader: loader)
        XCTAssertEqual(plain.location?.path, unzipped.path)
        XCTAssertEqual(plain.locationColumn, 2)
    }

    /// フォルダを選んだだけで、その中身の列を絞り込む。やめたとき、当たるものがなければフォーカスを元の列に戻す
    func testFilterSelectedFolderAndClear() {
        var b = make()
        b.select(column: 0, row: 1, loader: load)
        b.select(column: 1, row: 0, loader: load) // station を選んだだけ（フォーカスは列1）
        XCTAssertEqual(b.locationColumn, 2)
        b.applyFilter("zzz", column: 2, loader: load)
        XCTAssertEqual(b.columns[2].entries, [])
        XCTAssertEqual(b.focus, 2)
        b.clearFilter(loader: load)
        XCTAssertEqual(b.focus, 1) // 何も選んでいない列に残さない
        XCTAssertEqual(b.current?.name, "station")
        XCTAssertEqual(b.columns[2].entries.map(\.name), ["CHANGELOG.md", "docs"])
        // 当たったものを選んでいれば、選んだまま（フォーカスは中身の列）
        b.applyFilter("change", column: 2, loader: load)
        XCTAssertEqual(b.current?.name, "CHANGELOG.md")
        b.clearFilter(loader: load)
        XCTAssertEqual(b.focus, 2)
        XCTAssertEqual(b.current?.name, "CHANGELOG.md")
    }

    // MARK: - その場の絞り込み

    /// ホームの列（station・memo.md・empty）を絞り込む。並びは列のまま、選んでいたものが消えたら先頭を選ぶ
    func testFilterKeepsOrderAndPicksFirst() {
        var b = make()
        b.select(column: 0, row: 1, loader: load) // ホーム。列1は選んでいない
        XCTAssertEqual(b.locationColumn, 1)
        b.applyFilter("m", column: 1, loader: load)
        XCTAssertEqual(b.columns[1].entries.map(\.name), ["memo.md", "empty"]) // 列の並びのまま
        XCTAssertEqual(b.focus, 1)
        XCTAssertEqual(b.current?.name, "memo.md")
        XCTAssertEqual(b.panes(count: 3, skipPlaces: true), [.column(1), .preview(file("/h/memo.md")), .empty])
    }

    /// 選んでいたものが当たり続けるなら、選んだまま（右の列もそのまま）
    func testFilterKeepsSelectionAndRightColumns() {
        var b = make()
        b.select(column: 0, row: 1, loader: load)
        b.select(column: 1, row: 0, loader: load) // station
        b.select(column: 2, row: 1, loader: load) // station/docs
        b.applyFilter("st", column: 1, loader: load)
        XCTAssertEqual(b.columns[1].entries.map(\.name), ["station"])
        XCTAssertEqual(b.columns[1].selected?.name, "station")
        XCTAssertEqual(b.columns[2].selected?.name, "docs") // 右の列の選択は残す
        XCTAssertEqual(b.focus, 1)
    }

    /// `/`はフォルダだけ。やめると元の中身に戻り、選んでいたものは選んだまま
    func testFolderTokenAndClear() {
        var b = make()
        b.select(column: 0, row: 1, loader: load)
        b.applyFilter("/", column: 1, loader: load)
        XCTAssertEqual(b.columns[1].entries.map(\.name), ["station", "empty"])
        b.moveVertical(1, loader: load) // empty
        b.clearFilter(loader: load)
        XCTAssertNil(b.filter)
        XCTAssertEqual(b.columns[1].entries.map(\.name), ["station", "memo.md", "empty"])
        XCTAssertEqual(b.current?.name, "empty")
    }

    /// 当たるものがない状態でやめたら、絞り込む前の選択と右の列に戻す
    func testClearAfterNoMatchRestoresOriginalSelection() {
        var b = make()
        b.select(column: 0, row: 1, loader: load)
        b.select(column: 1, row: 0, loader: load) // station
        b.applyFilter("zzz", column: 1, loader: load)
        XCTAssertEqual(b.columns[1].entries, [])
        XCTAssertNil(b.current)
        XCTAssertEqual(b.columns.count, 2)
        b.clearFilter(loader: load)
        XCTAssertEqual(b.current?.name, "station")
        XCTAssertEqual(b.columns[2].entries.map(\.name), ["CHANGELOG.md", "docs"])
    }

    /// 語を変えると、絞り込む前の中身から絞り直す。語が空なら元に戻す
    func testRefilterFromAllAndEmptyQuery() {
        var b = make()
        b.select(column: 0, row: 1, loader: load)
        b.applyFilter("memo", column: 1, loader: load)
        XCTAssertEqual(b.columns[1].entries.map(\.name), ["memo.md"])
        b.applyFilter("e", column: 1, loader: load) // 広げても、元の中身から絞る
        XCTAssertEqual(b.columns[1].entries.map(\.name), ["memo.md", "empty"])
        b.applyFilter("  ", column: 1, loader: load)
        XCTAssertNil(b.filter)
        XCTAssertEqual(b.columns[1].entries.map(\.name), ["station", "memo.md", "empty"])
        XCTAssertEqual(b.current?.name, "memo.md")
    }

    /// 読み直したら、新しい中身を同じ語で絞り直す
    func testReloadRefilters() {
        var extra: [FileEntry] = []
        let loader: (FileEntry) -> [FileEntry] = { e in e.path == "place:ホーム" ? (self.tree[e.path] ?? []) + extra : (self.tree[e.path] ?? []) }
        var b = ColumnBrowser()
        b.reset(places: [place("最近"), place("ホーム")], loader: loader)
        b.select(column: 0, row: 1, loader: loader)
        b.applyFilter(".md", column: 1, loader: loader)
        XCTAssertEqual(b.columns[1].entries.map(\.name), ["memo.md"])
        extra = [file("/h/new.md"), file("/h/new.png")]
        b.reload(loader: loader)
        XCTAssertEqual(b.columns[1].entries.map(\.name), ["memo.md", "new.md"])
        XCTAssertEqual(b.current?.name, "memo.md")
        b.clearFilter(loader: loader)
        XCTAssertEqual(b.columns[1].entries.count, 5) // 読み直した中身ごと戻る
    }

    /// 絞り込んでいる列より左を選ぶと、その列は作り直されるので、絞り込みも捨てる
    func testSelectingLeftDropsFilter() {
        var b = make()
        b.select(column: 0, row: 1, loader: load)
        b.applyFilter("m", column: 1, loader: load)
        b.select(column: 0, row: 0, loader: load) // 最近
        XCTAssertNil(b.filter)
        XCTAssertEqual(b.columns[1].entries.map(\.name), ["a.png", "b.pdf"])
    }

    // MARK: - 複数の選択

    /// ⌘クリックで足し引きする。2件以上のときは右に何も出さず、1件に戻るとまたプレビューを出す
    func testToggleAddsAndRemoves() {
        var b = make() // a.pngを選んでいる
        b.toggle(column: 1, row: 1, loader: load)
        XCTAssertEqual(b.multi?.column, 1)
        XCTAssertEqual(b.selectedEntries.map(\.name), ["a.png", "b.pdf"])
        XCTAssertEqual(b.current?.name, "b.pdf") // 主の行は最後に押した行
        XCTAssertTrue(b.isSelected(column: 1, row: 0))
        XCTAssertTrue(b.isSelected(column: 1, row: 1))
        XCTAssertEqual(b.panes(count: 3, skipPlaces: true), [.column(1), .empty, .empty])
        b.toggle(column: 1, row: 1, loader: load) // b.pdfを外す
        XCTAssertNil(b.multi)
        XCTAssertEqual(b.current?.name, "a.png")
        XCTAssertEqual(b.panes(count: 3, skipPlaces: true), [.column(1), .preview(file("/h/Downloads/a.png")), .empty])
        b.toggle(column: 1, row: 0, loader: load) // 最後の1件も外せる
        XCTAssertNil(b.current)
        XCTAssertEqual(b.selectedEntries, [])
    }

    /// ⇧クリックは起点からの範囲。範囲を縮めても、⌘クリックで足したものは残す
    func testExtendKeepsCommandAdded() {
        var b = make()
        b.select(column: 0, row: 1, loader: load) // ホーム
        b.select(column: 1, row: 0, loader: load) // station（右に中身）
        XCTAssertEqual(b.columns.count, 3)
        b.toggle(column: 1, row: 2, loader: load) // empty を足す（起点）
        b.extend(column: 1, row: 1, loader: load) // empty から memo.md まで
        XCTAssertEqual(b.selectedEntries.map(\.name), ["station", "memo.md", "empty"])
        b.extend(column: 1, row: 2, loader: load) // 範囲を empty だけに縮める
        XCTAssertEqual(b.selectedEntries.map(\.name), ["station", "empty"])
        // フォルダを含んでいても、右に中身は出さない。今いる場所は、その列のフォルダ
        XCTAssertEqual(b.columns.count, 2)
        XCTAssertEqual(b.location?.name, "ホーム")
        XCTAssertEqual(b.locationColumn, 1)
        XCTAssertFalse(b.moveRight(loader: load))
    }

    /// ⇧↑↓で範囲を伸ばし縮めし、ただの↑↓で主の行から動いて1件に戻る
    func testExtendVerticalAndPlainMove() {
        var b = make()
        b.extendVertical(1, loader: load)
        XCTAssertEqual(b.selectedEntries.map(\.name), ["a.png", "b.pdf"])
        b.extendVertical(-1, loader: load) // 起点まで戻ると1件
        XCTAssertNil(b.multi)
        XCTAssertEqual(b.panes(count: 3, skipPlaces: true), [.column(1), .preview(file("/h/Downloads/a.png")), .empty])
        b.extendVertical(1, loader: load)
        b.moveVertical(1, loader: load) // 端で動けなくても、主の行の1件に戻してプレビューを出す
        XCTAssertNil(b.multi)
        XCTAssertEqual(b.current?.name, "b.pdf")
        XCTAssertEqual(b.panes(count: 3, skipPlaces: true), [.column(1), .preview(file("/h/Desktop/b.pdf")), .empty])
        b.extendVertical(-1, loader: load)
        b.moveVertical(-1, loader: load)
        XCTAssertNil(b.multi)
        XCTAssertEqual(b.current?.name, "a.png")
    }

    /// ⌘Aはフォーカスのある列を全部。場所の一覧では何もしない。ただのクリックで1件に戻る
    func testSelectAllAndPlainClick() {
        var b = make()
        b.selectAll(loader: load)
        XCTAssertEqual(b.selectedEntries.map(\.name), ["a.png", "b.pdf"])
        XCTAssertEqual(b.current?.name, "a.png")
        b.select(column: 1, row: 1, loader: load)
        XCTAssertNil(b.multi)
        XCTAssertEqual(b.selectedEntries.map(\.name), ["b.pdf"])
        b.moveLeft()
        b.selectAll(loader: load)
        XCTAssertNil(b.multi)
        // 場所の一覧の⌘クリックは、ただ選ぶ
        b.toggle(column: 0, row: 1, loader: load)
        XCTAssertNil(b.multi)
        XCTAssertEqual(b.current?.name, "ホーム")
    }

    /// 左の列で⌘クリックすると、その列に移って、右の列を捨てる
    func testToggleInLeftColumn() {
        var b = make()
        b.select(column: 0, row: 1, loader: load)
        b.select(column: 1, row: 0, loader: load) // station
        XCTAssertTrue(b.moveRight(loader: load)) // CHANGELOG.md
        b.toggle(column: 1, row: 1, loader: load) // memo.md を足す
        XCTAssertEqual(b.focus, 1)
        XCTAssertEqual(b.columns.count, 2)
        XCTAssertEqual(b.selectedEntries.map(\.name), ["station", "memo.md"])
        // 左の場所を押すと、複数の選択も捨てる
        b.select(column: 0, row: 0, loader: load)
        XCTAssertNil(b.multi)
    }

    /// その場で絞り込むと、当たらなくなったものを外す。1件になったら、いつもの1件の選択に戻す
    func testFilterPrunesMulti() {
        var b = make()
        b.select(column: 0, row: 1, loader: load)
        b.select(column: 1, row: 1, loader: load) // memo.md
        b.toggle(column: 1, row: 2, loader: load) // empty
        b.applyFilter("m", column: 1, loader: load) // station は消える
        XCTAssertEqual(b.columns[1].entries.map(\.name), ["memo.md", "empty"])
        XCTAssertEqual(b.selectedEntries.map(\.name), ["memo.md", "empty"])
        XCTAssertEqual(b.columns.count, 2)
        b.applyFilter("mo", column: 1, loader: load) // memo.md だけ
        XCTAssertNil(b.multi)
        XCTAssertEqual(b.current?.name, "memo.md")
        XCTAssertEqual(b.panes(count: 3, skipPlaces: true), [.column(1), .preview(file("/h/memo.md")), .empty])
        b.clearFilter(loader: load)
        XCTAssertEqual(b.current?.name, "memo.md")
    }

    /// やめたときは、絞り込んだ中で選んだものを選んだまま元の中身に戻す
    func testClearFilterKeepsMulti() {
        var b = make()
        b.select(column: 0, row: 1, loader: load)
        b.applyFilter("m", column: 1, loader: load) // memo.md, empty（先頭を選ぶ）
        b.toggle(column: 1, row: 1, loader: load)
        b.clearFilter(loader: load)
        XCTAssertEqual(b.columns[1].entries.count, 3)
        XCTAssertEqual(b.selectedEntries.map(\.name), ["memo.md", "empty"])
        XCTAssertTrue(b.isSelected(column: 1, row: 1))
        XCTAssertFalse(b.isSelected(column: 1, row: 0))
    }

    /// 読み直したら、消えたものを外す。増えただけなら選んだまま
    func testReloadPrunesMulti() {
        var b = make()
        b.selectAll(loader: load)
        let newer = file("/h/Downloads/new.png")
        b.reload(loader: { e in e.path == "place:最近" ? [newer] + self.load(e) : self.load(e) })
        XCTAssertEqual(b.selectedEntries.map(\.name), ["a.png", "b.pdf"])
        XCTAssertEqual(b.columns[1].selection, 1) // 主の行（a.png）の新しい位置
        b.reload(loader: { e in e.path == "place:最近" ? [newer, self.file("/h/Desktop/b.pdf")] : self.load(e) })
        XCTAssertNil(b.multi)
        XCTAssertEqual(b.current?.name, "b.pdf")
        XCTAssertEqual(b.panes(count: 3, skipPlaces: true), [.column(1), .preview(file("/h/Desktop/b.pdf")), .empty])
    }
}

final class MultiSelectionTests: XCTestCase {
    private let order = ["/a", "/b", "/c", "/d"]

    func testToggleMovesCursorToRemaining() {
        var s = MultiSelection("/b")
        s.toggle("/d", order: order)
        XCTAssertEqual(s.paths, ["/b", "/d"])
        XCTAssertEqual(s.cursor, "/d")
        s.toggle("/d", order: order) // 主の行を外すと、残ったものの先頭
        XCTAssertEqual(s.paths, ["/b"])
        XCTAssertEqual(s.cursor, "/b")
    }

    func testExtendBothDirections() {
        var s = MultiSelection("/b")
        s.extend(to: "/d", order: order)
        XCTAssertEqual(s.paths, ["/b", "/c", "/d"])
        s.extend(to: "/a", order: order) // 起点の上へ
        XCTAssertEqual(s.paths, ["/a", "/b"])
        XCTAssertEqual(s.cursor, "/a")
        XCTAssertEqual(s.anchor, "/b")
    }

    /// 起点が一覧にないときは、押したものだけ
    func testExtendWithoutAnchor() {
        var s = MultiSelection("/x")
        s.extend(to: "/c", order: order)
        XCTAssertEqual(s.paths, ["/c"])
        var none = MultiSelection(nil)
        none.extend(to: "/a", order: order)
        XCTAssertEqual(none.paths, ["/a"])
    }

    func testPrune() {
        var s = MultiSelection.all(order, cursor: "/c")
        XCTAssertEqual(s.count, 4)
        s.prune(to: ["/a", "/d"])
        XCTAssertEqual(s.paths, ["/a", "/d"])
        XCTAssertEqual(s.cursor, "/a")
        // 起点も消えていたら、主の行を起点にする
        s.extend(to: "/d", order: ["/a", "/d"])
        XCTAssertEqual(s.paths, ["/a", "/d"])
    }
}

final class RecentSortTests: XCTestCase {
    private let t0 = Date(timeIntervalSince1970: 1_800_000_000)
    private func f(_ name: String, added: TimeInterval?, modified: TimeInterval?) -> FileEntry {
        FileEntry(path: "/h/" + name, name: name, kind: .file,
                  added: added.map { t0.addingTimeInterval($0) }, modified: modified.map { t0.addingTimeInterval($0) })
    }

    func testUsesNewerOfAddedAndModified() {
        // 古い変更日時のままダウンロードしたファイルは、追加した日時で上に来る
        let downloaded = f("old-report.pdf", added: 100, modified: -90000)
        // 上書きした書き出しは、追加日時が古いままでも、変更した日時で上に来る
        let overwritten = f("export.png", added: -5000, modified: 200)
        let stale = f("stale.txt", added: -8000, modified: -7000)
        XCTAssertEqual(RecentSort.sorted([stale, downloaded, overwritten]).map(\.name), ["export.png", "old-report.pdf", "stale.txt"])
    }

    func testLimit() {
        let many = (0..<250).map { f("f\($0)", added: TimeInterval($0), modified: nil) }
        let out = RecentSort.sorted(many)
        XCTAssertEqual(out.count, 200) // 250件を入れて、上限の200件で切れる
        XCTAssertEqual(out.first?.name, "f249")
    }

    /// フォルダの列は、件数を絞らずに新しい順に並べる。日時が取れないものは、名前の順でいちばん下
    func testNoLimitForFolderColumns() {
        let many = (0..<250).map { f("f\($0)", added: TimeInterval($0), modified: nil) } + [f("b-nodate", added: nil, modified: nil), f("a-nodate", added: nil, modified: nil)]
        let out = RecentSort.sorted(many, limit: .max)
        XCTAssertEqual(out.count, 252) // 252件を入れて、切れない
        XCTAssertEqual(out.first?.name, "f249")
        XCTAssertEqual(out.suffix(3).map(\.name), ["f0", "a-nodate", "b-nodate"])
    }
}

final class RelativeTimeAndHomePathTests: XCTestCase {
    func testRelativeTime() {
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        XCTAssertEqual(RelativeTime.label(since: now.addingTimeInterval(-30), now: now), "たった今")
        XCTAssertEqual(RelativeTime.label(since: now.addingTimeInterval(-240), now: now), "4分前")
        XCTAssertEqual(RelativeTime.label(since: now.addingTimeInterval(-7300), now: now), "2時間前")
        XCTAssertEqual(RelativeTime.label(since: now.addingTimeInterval(-90000), now: now), "昨日")
        XCTAssertEqual(RelativeTime.label(since: now.addingTimeInterval(-86400 * 3), now: now), "3日前")
        XCTAssertEqual(RelativeTime.short(since: now.addingTimeInterval(-30), now: now), "今")
        XCTAssertEqual(RelativeTime.short(since: now.addingTimeInterval(-7300), now: now), "2時間")
    }

    func testHomePath() {
        XCTAssertEqual(HomePath.components("/Users/me/station/docs/a.md", home: "/Users/me"), ["~", "station", "docs", "a.md"])
        XCTAssertEqual(HomePath.components("/Users/me", home: "/Users/me"), ["~"])
        XCTAssertEqual(HomePath.components("/Volumes/x/a", home: "/Users/me"), ["/", "Volumes", "x", "a"])
        XCTAssertEqual(HomePath.abbreviated("/Users/me/station", home: "/Users/me"), "~/station")
        XCTAssertEqual(HomePath.abbreviated("/Users/mexico/a", home: "/Users/me"), "/Users/mexico/a") // 前方一致だけでは縮めない
    }
}

final class FileIndexTests: XCTestCase {
    private func item(_ path: String, dir: Bool = false, modified: TimeInterval = 0) -> FileIndex.Item {
        FileIndex.Item(path: path, isDirectory: dir, modified: modified)
    }
    private func names(_ index: FileIndex, _ q: String, limit: Int = 200) -> [String] {
        index.search(q, limit: limit)!.items.map(\.path)
    }

    func testAllTokensMustMatchAnywhereInPath() {
        let index = FileIndex()
        index.add([item("station/docs/mini.md"), item("station/CHANGELOG.md"), item("mycast/VERIFY.md"), item("station/scripts/release.mjs")])
        XCTAssertEqual(Set(names(index, "station md")), ["station/docs/mini.md", "station/CHANGELOG.md"])
        XCTAssertEqual(names(index, "md station docs"), ["station/docs/mini.md"])
        XCTAssertEqual(names(index, "zzz"), [])
        XCTAssertEqual(names(index, "   "), [])
    }

    func testCaseAndNormalizationAreIgnored() {
        let index = FileIndex()
        let nfd = "Downloads/" + "ガイドブック.txt".decomposedStringWithCanonicalMapping
        index.add([item(nfd), item("Documents/README.MD")])
        XCTAssertEqual(names(index, "ガイド"), [nfd]) // 打った語はNFC、名前はNFD
        XCTAssertEqual(names(index, "readme.md"), ["Documents/README.MD"])
        XCTAssertEqual(names(index, "ＲＥＡＤＭＥ"), []) // 全角と半角の違いは吸収しない
    }

    func testNameMatchesComeFirstThenNewest() {
        let index = FileIndex()
        index.add([
            item("plan/notes/a.txt", modified: 900), // パスにだけ「plan」
            item("docs/plan-old.md", modified: 100),
            item("docs/plan-new.md", modified: 500),
            item("plan", dir: true, modified: 50),
        ])
        XCTAssertEqual(names(index, "plan"), ["docs/plan-new.md", "docs/plan-old.md", "plan", "plan/notes/a.txt"])
    }

    func testDoesNotMatchAcrossNeighbouringPaths() {
        let index = FileIndex()
        index.add([item("a/foo"), item("bar/b")])
        // 隣り合う2件をつなぐと「foobar」「foo\0bar」になるが、当たらない
        XCTAssertEqual(names(index, "foobar"), [])
        XCTAssertEqual(names(index, "oba"), [])
        XCTAssertEqual(names(index, "foo"), ["a/foo"])
    }

    func testLimitAndTotal() {
        let index = FileIndex()
        index.add((0..<500).map { item("many/file-\($0).txt", modified: TimeInterval($0)) })
        let r = index.search("file", limit: 200)!
        XCTAssertEqual(r.total, 500) // 500件に当たり、上限の200件で切れる
        XCTAssertEqual(r.items.count, 200)
        XCTAssertEqual(r.items.first?.path, "many/file-499.txt")
        XCTAssertEqual(r.items.last?.path, "many/file-300.txt")
    }

    func testAddRemoveRenameChangeResults() {
        let index = FileIndex()
        index.add([item("proj", dir: true), item("proj/a.txt"), item("proj/sub", dir: true), item("proj/sub/b.txt"), item("project-x.txt")])
        XCTAssertEqual(index.count, 5)
        XCTAssertEqual(names(index, "b.txt"), ["proj/sub/b.txt"])
        // フォルダを消すと、その下も消える。名前が前方一致するだけの別のファイルは消えない
        XCTAssertEqual(index.removeSubtree("proj"), 4)
        XCTAssertEqual(names(index, "proj"), ["project-x.txt"])
        XCTAssertEqual(index.count, 1)
        // 名前の変更は、消して足す
        index.removeSubtree("project-x.txt")
        index.add([item("renamed.txt")])
        XCTAssertEqual(names(index, "project"), [])
        XCTAssertEqual(names(index, "renamed"), ["renamed.txt"])
        // 同じパスをもう一度入れても増えず、変更日時だけ変わる
        index.upsert(item("renamed.txt", modified: 77))
        XCTAssertEqual(index.count, 1)
        XCTAssertEqual(index.search("renamed")!.items.first?.modified, 77)
        index.upsert(item("fresh.txt"))
        XCTAssertEqual(index.count, 2)
    }

    func testCompactionKeepsResults() {
        let index = FileIndex()
        index.add((0..<30_000).map { item("bulk/f\($0).txt") })
        index.add([item("keep/target.md")])
        XCTAssertEqual(index.removeSubtree("bulk"), 30_000) // 1万件を超えて2割以上なので、詰め直しが動く
        XCTAssertEqual(index.count, 1)
        XCTAssertEqual(names(index, "target"), ["keep/target.md"])
        index.add([item("keep/after.md")])
        XCTAssertEqual(names(index, "keep").count, 2)
    }

    func testCancel() {
        let index = FileIndex()
        index.add((0..<40_000).map { item("c/f\($0).txt") })
        XCTAssertNil(index.search("f", isCancelled: { true }))
    }

    /// `/`を含む語は、パスの一部として当てる。ドットで始まっていても、拡張子にはしない
    func testPathToken() {
        let index = FileIndex()
        index.add([item("Dropbox/dotfiles/.claude/skills/weekly_notes/SKILL.md"), item("Dropbox/dotfiles/.claude/skills/commit/SKILL.md"), item("proj/src/a.swift")])
        let skill = ["Dropbox/dotfiles/.claude/skills/weekly_notes/SKILL.md"]
        XCTAssertEqual(names(index, "skills/weekly_notes/SKILL.md "), skill)
        XCTAssertEqual(names(index, ".claude/skills/weekly_notes/SKILL.md"), skill)
        XCTAssertEqual(names(index, "./src/a.swift"), ["proj/src/a.swift"])
        XCTAssertEqual(names(index, "src/a.swift:12"), ["proj/src/a.swift"])
        XCTAssertEqual(names(index, "src/a.swift:12:5"), ["proj/src/a.swift"])
    }

    /// 隠しファイルは、名前に当たっていて新しくても、ほかのすべての後ろに並ぶ
    func testHiddenComesLast() {
        let index = FileIndex()
        index.add([
            item("x/.claude/plan.md", modified: 900), item("plan/notes/a.txt", modified: 10), item("docs/plan.md", modified: 20),
            item("x/.claude", dir: true, modified: 900), item("docs", dir: true, modified: 5), item(".hidden/plan/b.txt", modified: 990),
        ])
        XCTAssertEqual(names(index, "plan"), ["docs/plan.md", "plan/notes/a.txt", "x/.claude/plan.md", ".hidden/plan/b.txt"])
        XCTAssertEqual(names(index, "/"), ["docs", "x/.claude"])
    }

    /// 50万件で、いちばん多く当たる1文字の語を、並べ替えと200件の取り出しまで含めて測る
    func testSearchSpeedOnHalfMillionPaths() {
        let index = FileIndex()
        let dirs = ["station/docs", "mycast/Sources/Launcher", "Documents/書類/2025", "Downloads", "proj/src/components/panel"]
        var batch: [FileIndex.Item] = []
        for i in 0..<500_000 {
            batch.append(item("\(dirs[i % dirs.count])/sub\(i % 977)/file-\(i).\(i % 3 == 0 ? "md" : "swift")", modified: TimeInterval(i % 10_007)))
        }
        index.add(batch)
        XCTAssertEqual(index.count, 500_000)
        func time(_ q: String) -> (Double, Int) {
            var best = Double.infinity, total = 0
            for _ in 0..<5 {
                let t = Date()
                total = index.search(q)!.total
                best = min(best, Date().timeIntervalSince(t) * 1000)
            }
            return (best, total)
        }
        let one = time("e"), two = time("station md"), rare = time("file-499999")
        print("SPEED one_char=\(String(format: "%.1f", one.0))ms total=\(one.1) two_tokens=\(String(format: "%.1f", two.0))ms total=\(two.1) rare=\(String(format: "%.1f", rare.0))ms total=\(rare.1)")
        XCTAssertEqual(one.1, 500_000) // 全件に当たっている
        XCTAssertEqual(rare.1, 1)
    }

    /// 範囲のフォルダの下だけを返し、語はフォルダより下の部分にだけ当てる
    func testSearchUnderFolder() {
        let index = FileIndex()
        index.add([
            item("Downloads", dir: true), item("Downloads/a.png", modified: 30), item("Downloads/sub", dir: true, modified: 5),
            item("Downloads/sub/b.png", modified: 20), item("Downloads/downloads-list.txt", modified: 10),
            item("Downloads2/c.png", modified: 99), item("Desktop/d.png", modified: 98),
        ])
        func under(_ q: String, _ folder: String) -> [String] { index.search(q, under: folder)!.items.map(\.path) }
        XCTAssertEqual(under("png", "Downloads"), ["Downloads/a.png", "Downloads/sub/b.png"]) // 名前が似た隣のフォルダは入らない
        XCTAssertEqual(under("downloads", "Downloads"), ["Downloads/downloads-list.txt"]) // 範囲のフォルダの名前には当てない
        XCTAssertEqual(under("sub", "Downloads"), ["Downloads/sub", "Downloads/sub/b.png"]) // 下の階層のフォルダの名前には当てる
        XCTAssertEqual(under("png", "downloads/SUB"), ["Downloads/sub/b.png"]) // 大文字小文字は無視する
        XCTAssertEqual(under("png", ""), ["Downloads2/c.png", "Desktop/d.png", "Downloads/a.png", "Downloads/sub/b.png"]) // 空ならホーム全体
        XCTAssertEqual(index.search("png", under: "Downloads")!.total, 2)
    }

    /// フォルダの下に、孫より下のものがあるか（「フォルダより下」のタブを出すかどうか）
    func testHasNested() {
        let index = FileIndex()
        index.add([
            item("Downloads", dir: true), item("Downloads/a.png"), item("Downloads/Sub", dir: true), item("Downloads/Sub/b.png"),
            item("Downloads2/x/y.png"), item("Desktop", dir: true), item("Desktop/d.png"), item("Desktop/empty", dir: true),
            item("notes/ideas/deep/z.md"),
        ])
        XCTAssertTrue(index.hasNested(under: "Downloads"))
        XCTAssertTrue(index.hasNested(under: "downloads")) // 大文字小文字は無視する
        XCTAssertFalse(index.hasNested(under: "Downloads/Sub")) // 直下にファイルがあるだけ
        XCTAssertFalse(index.hasNested(under: "Desktop")) // 直下のファイルと空のフォルダだけ
        XCTAssertFalse(index.hasNested(under: "Download")) // 名前が似た隣のフォルダは見ない
        XCTAssertTrue(index.hasNested(under: "notes"))
        XCTAssertTrue(index.hasNested(under: "notes/ideas"))
        XCTAssertFalse(index.hasNested(under: "notes/ideas/deep"))
        XCTAssertFalse(index.hasNested(under: "nowhere"))
        XCTAssertFalse(index.hasNested(under: "")) // ホーム全体は、ホームのタブで探す
        // 消したものは数えない
        index.removeSubtree("Downloads/Sub")
        XCTAssertFalse(index.hasNested(under: "Downloads"))
    }

    /// `/`だけの語はフォルダだけを残す。パスの区切りには当てない
    func testFolderToken() {
        let index = FileIndex()
        index.add([
            item("shots", dir: true, modified: 10), item("shots/a.png", modified: 40), item("shots/old", dir: true, modified: 30),
            item("docs", dir: true, modified: 20), item("docs/shots.md", modified: 50),
        ])
        XCTAssertEqual(names(index, "/"), ["shots/old", "docs", "shots"]) // フォルダを変更日時の新しい順に
        XCTAssertEqual(names(index, "/ shots"), ["shots", "shots/old"]) // 名前に当たるものが先
        XCTAssertEqual(names(index, "shots"), ["docs/shots.md", "shots", "shots/a.png", "shots/old"]) // `/`がなければファイルも
        XCTAssertEqual(index.search("/", under: "shots")!.items.map(\.path), ["shots/old"])
        XCTAssertEqual(index.search("/")!.total, 3)
    }

    /// ドットで始まる語は、名前の末尾にだけ当てる。フォルダには当てない
    func testExtensionToken() {
        let index = FileIndex()
        index.add([
            item("shots/a.png", modified: 40), item("shots/IMG.PNG", modified: 30), item("shots/x.png.zip", modified: 20),
            item("pngs/readme.txt", modified: 10), item("shots/old.png", dir: true, modified: 50), item("a-dir/z.png", modified: 60),
        ])
        XCTAssertEqual(names(index, ".png"), ["a-dir/z.png", "shots/a.png", "shots/IMG.PNG"])
        XCTAssertEqual(names(index, ".PNG"), ["a-dir/z.png", "shots/a.png", "shots/IMG.PNG"])
        // 名前に語が入っているものが先（z.pngは「a」がパスにだけある）
        XCTAssertEqual(names(index, "a .png"), ["shots/a.png", "a-dir/z.png"])
        XCTAssertEqual(names(index, ".zip"), ["shots/x.png.zip"])
        XCTAssertEqual(index.search(".png", under: "shots")!.items.map(\.path), ["shots/a.png", "shots/IMG.PNG"])
        XCTAssertEqual(names(index, "."), ["a-dir/z.png", "shots/old.png", "shots/a.png", "shots/IMG.PNG", "shots/x.png.zip", "pngs/readme.txt"]) // 1文字のドットは普通の語
    }
}

final class IndexRulesTests: XCTestCase {
    func testIncluded() {
        XCTAssertTrue(IndexRules.isIncluded("station/docs/mini.md"))
        XCTAssertTrue(IndexRules.isIncluded("Dropbox/Brewfile.txt"))
        XCTAssertTrue(IndexRules.isIncluded("Library/Caches/capit/2026-12-15_14-02-11.png"))
        XCTAssertTrue(IndexRules.isIncluded("Library/Mobile Documents/com~apple~CloudDocs/Documents/memo.md"))
        XCTAssertTrue(IndexRules.isIncluded("Library/Mobile Documents/com~apple~CloudDocs/build")) // 最後の1つは、名前の除外を当てない
        XCTAssertTrue(IndexRules.isIncluded("proj/build")) // 最後の1つは、名前の除外を当てない（フォルダなら中に入らないだけ）
        XCTAssertTrue(IndexRules.isIncluded("builder/a.txt")) // 名前が一部重なるだけ
    }

    func testExcluded() {
        XCTAssertFalse(IndexRules.isIncluded("proj/node_modules/pkg/index.js"))
        XCTAssertFalse(IndexRules.isIncluded("proj/.git/config"))
        XCTAssertFalse(IndexRules.isIncluded("proj/build/out.o"))
        XCTAssertFalse(IndexRules.isIncluded("Library/Preferences/secret.plist"))
        XCTAssertFalse(IndexRules.isIncluded("Library/CloudStorage/Dropbox/Brewfile.txt")) // Dropboxは、ホームの直下のリンクの側から入れる
        XCTAssertFalse(IndexRules.isIncluded("OrbStack/machine/inside.txt"))
        XCTAssertFalse(IndexRules.isIncluded(".config/tool/config.toml"))
        XCTAssertFalse(IndexRules.isIncluded(".zshrc"))
        XCTAssertFalse(IndexRules.isIncluded("proj/.git")) // 隠しフォルダは、フォルダそのものも入れない
        XCTAssertFalse(IndexRules.isIncluded("proj/.DS_Store"))
        XCTAssertFalse(IndexRules.isIncluded("proj/.claude/node_modules/a.js"))
        XCTAssertFalse(IndexRules.isIncluded("proj/.claude/worktrees/copy/README.md")) // リポジトリの複製
        XCTAssertFalse(IndexRules.isIncluded("Library/Caches/capit/.tmp/x.png"))
        XCTAssertFalse(IndexRules.isIncluded("Library/Caches/capit-dev/x.png"))
        XCTAssertFalse(IndexRules.isIncluded("Library/Mobile Documents/iCloud~md~obsidian/Documents/note.md")) // iCloud Driveの外のアプリの場所
        XCTAssertFalse(IndexRules.isIncluded("Library/Mobile Documents/com~apple~CloudDocs/.Trash/x.txt"))
        XCTAssertFalse(IndexRules.isIncluded("Library/Mobile Documents/com~apple~CloudDocs/proj/node_modules/pkg/index.js"))
    }

    /// 隠しファイルと隠しフォルダの中は、ホームの直下でなければ入れる
    func testHidden() {
        XCTAssertTrue(IndexRules.isIncluded("Dropbox/dotfiles/.claude/skills/weekly_notes/SKILL.md"))
        XCTAssertTrue(IndexRules.isIncluded("Dropbox/dotfiles/.zshrc"))
        XCTAssertTrue(IndexRules.isIncluded("Downloads/.hidden-download"))
        XCTAssertTrue(IndexRules.isIncluded("proj/worktrees/a.md")) // `.claude`の下でなければ入れる
        XCTAssertTrue(IndexRules.shouldDescend("Dropbox/dotfiles/.claude"))
        XCTAssertFalse(IndexRules.shouldDescend(".claude"))
        XCTAssertFalse(IndexRules.shouldDescend("proj/.git"))
        XCTAssertFalse(IndexRules.shouldDescend("proj/.claude/worktrees"))
        XCTAssertTrue(IndexRules.isHidden("Dropbox/dotfiles/.claude/CLAUDE.md"))
        XCTAssertTrue(IndexRules.isHidden(".zshrc"))
        XCTAssertFalse(IndexRules.isHidden("proj/a.b/c.md"))
    }

    func testShouldDescend() {
        XCTAssertTrue(IndexRules.shouldDescend("station/docs"))
        XCTAssertFalse(IndexRules.shouldDescend("proj/build"))
        XCTAssertFalse(IndexRules.shouldDescend("proj/node_modules"))
        XCTAssertFalse(IndexRules.shouldDescend("Library"))
        XCTAssertTrue(IndexRules.shouldDescend("Library/Caches/capit"))
        XCTAssertTrue(IndexRules.shouldDescend("Library/Mobile Documents/com~apple~CloudDocs"))
        XCTAssertFalse(IndexRules.shouldDescend("Library/Mobile Documents"))
    }
}

final class SearchScopeTests: XCTestCase {
    private let home = "/Users/me"
    private func file(_ path: String) -> FileEntry { FileEntry(path: path, name: (path as NSString).lastPathComponent, kind: .file) }
    private func dir(_ path: String) -> FileEntry { FileEntry(path: path, name: (path as NSString).lastPathComponent, kind: .folder) }

    func testScopeFromLocation() {
        let recent = FileEntry(path: "place:recent", name: "最近", kind: .place("clock"))
        let downloads = FileEntry(path: "/Users/me/Downloads", name: "ダウンロード", kind: .place("arrow.down.circle"))
        let homePlace = FileEntry(path: home, name: "me", kind: .place("house"))
        func of(_ e: FileEntry?) -> SearchScope { SearchScope.of(e, home: home, recentPath: "place:recent") }
        XCTAssertEqual(of(recent), .recent)
        XCTAssertEqual(of(downloads), .folder(path: "/Users/me/Downloads", name: "ダウンロード", symbol: "arrow.down.circle"))
        XCTAssertEqual(of(homePlace), .home) // ホームそのものは、ホーム全体と同じ
        XCTAssertEqual(of(dir("/Users/me/Downloads/invoices")), .folder(path: "/Users/me/Downloads/invoices", name: "invoices", symbol: nil))
        XCTAssertEqual(of(file("/Users/me/a.txt")), .home)
        XCTAssertEqual(of(nil), .home)
        XCTAssertEqual(of(recent).label, "最近")
        XCTAssertEqual(of(dir("/Users/me/x")).symbol, "folder.fill")
    }

    /// 範囲の帯のタブの並びと、⌘Fで切り替える順
    func testTabsAndNext() {
        let folder = SearchScope.folder(path: "/Users/me/Downloads/invoices", name: "invoices", symbol: nil)
        let subtree = SearchScope.subtree(path: "/Users/me/Downloads/invoices", name: "invoices", symbol: nil)
        // 下の階層があるフォルダは、間に「フォルダより下」が入る
        let three = SearchScope.tabs(local: folder, hasNested: true)
        XCTAssertEqual(three, [folder, subtree, .home])
        XCTAssertEqual(SearchScope.next(after: folder, in: three), subtree)
        XCTAssertEqual(SearchScope.next(after: subtree, in: three), .home)
        XCTAssertEqual(SearchScope.next(after: .home, in: three), folder) // ホームの次は、始めた場所に戻る
        // 下の階層がなければ、今までと同じ2つ
        let two = SearchScope.tabs(local: folder, hasNested: false)
        XCTAssertEqual(two, [folder, .home])
        XCTAssertEqual(SearchScope.next(after: folder, in: two), .home)
        XCTAssertEqual(SearchScope.next(after: .home, in: two), folder)
        // 「最近」には、フォルダより下がない
        XCTAssertEqual(SearchScope.tabs(local: .recent, hasNested: true), [.recent, .home])
        // ホームから始めたら、ホームだけで、切り替える先もない
        XCTAssertEqual(SearchScope.tabs(local: .home, hasNested: true), [.home])
        XCTAssertNil(SearchScope.next(after: .home, in: [.home]))
        XCTAssertNil(SearchScope.next(after: .recent, in: three)) // タブにない範囲からは切り替えない
        // 列をその場で絞り込むのは、「最近」とフォルダの直下だけ
        XCTAssertTrue(folder.filtersInPlace)
        XCTAssertTrue(SearchScope.recent.filtersInPlace)
        XCTAssertFalse(subtree.filtersInPlace)
        XCTAssertFalse(SearchScope.home.filtersInPlace)
        XCTAssertEqual(subtree.label, "invoices/**")
        // 長い名前は、フォルダの名前だけを省略して、末尾の`/**`は残す
        let long = SearchScope.subtree(path: "/Users/me/a-very-long-folder-name", name: "a-very-long-folder-name", symbol: nil)
        XCTAssertEqual(long.tabTitle(long.label, limit: 12), "a-ver…-name/**")
        XCTAssertEqual(folder.tabTitle("invoices", limit: 12), "invoices")
        XCTAssertEqual(SearchScope.home.tabTitle("a-very-long-user-name", limit: 12), "a-ver…-name")
        XCTAssertEqual(SearchScope.nameLimit(tabs: 3), 12)
        XCTAssertEqual(SearchScope.nameLimit(tabs: 2), 24)
    }

    /// `/`を含む語があるときは、直下の範囲の代わりにホーム全体を探す
    func testShownScopeWithPathToken() {
        let folder = SearchScope.folder(path: "/Users/me/proj", name: "proj", symbol: nil)
        let subtree = SearchScope.subtree(path: "/Users/me/proj", name: "proj", symbol: nil)
        let tabs = [folder, subtree, .home]
        XCTAssertEqual(SearchScope.shown(.recent, hasPathToken: true), .home)
        XCTAssertEqual(SearchScope.shown(folder, hasPathToken: true), .home)
        XCTAssertEqual(SearchScope.shown(subtree, hasPathToken: true), subtree) // 下の階層まで探す範囲は、そのまま
        XCTAssertEqual(SearchScope.shown(folder, hasPathToken: false), folder)
        XCTAssertEqual(SearchScope.shownTabs(tabs, hasPathToken: true), [subtree, .home])
        XCTAssertEqual(SearchScope.shownTabs(tabs, hasPathToken: false), tabs)
        func isPath(_ q: String) -> Bool { FileIndex.tokens(q).contains(where: FileIndex.isPathToken) }
        XCTAssertTrue(isPath("docs/a.md"))
        XCTAssertTrue(isPath("~/Downloads"))
        XCTAssertFalse(isPath("/")) // フォルダだけに絞る語
        XCTAssertFalse(isPath("/ png"))
        XCTAssertFalse(isPath(".png"))
    }

    func testNameFilter() {
        let list = [
            file("/Users/me/Downloads/a.png"), dir("/Users/me/Downloads/png-folder"), file("/Users/me/Downloads/B.PNG"),
            file("/Users/me/Downloads/x.png.zip"), file("/Users/me/Downloads/notes.txt"),
            FileEntry(path: "/Users/me/Downloads/ガイド.txt".decomposedStringWithCanonicalMapping, name: "ガイド.txt".decomposedStringWithCanonicalMapping, kind: .file),
            FileEntry(path: "place:recent", name: "最近", kind: .place("clock")),
        ]
        func names(_ q: String) -> [String] { list.filter { NameFilter.matches($0, tokens: FileIndex.tokens(q)) }.map(\.name) }
        XCTAssertEqual(names(".png"), ["a.png", "B.PNG"]) // 拡張子は名前の末尾だけ。フォルダには当てない。大文字小文字は無視する
        XCTAssertEqual(names("png"), ["a.png", "png-folder", "B.PNG", "x.png.zip"]) // 渡した順のまま
        XCTAssertEqual(names("downloads"), []) // パスには当てない
        XCTAssertEqual(names("/"), ["png-folder", "最近"]) // フォルダと場所だけ
        XCTAssertEqual(names("/ png"), ["png-folder"])
        XCTAssertEqual(names("note .txt"), ["notes.txt"])
        XCTAssertEqual(names("ガイド"), ["ガイド.txt".decomposedStringWithCanonicalMapping]) // NFDの名前にもNFCの語で当たる
    }
}

final class PathQueryTests: XCTestCase {
    private let home = "/Users/me"
    private func first(_ q: String) -> String? { PathQuery.candidates(q, home: home).first }

    func testAbsoluteForms() {
        XCTAssertEqual(first("/Users/me/.claude/skills/a/SKILL.md "), "/Users/me/.claude/skills/a/SKILL.md")
        XCTAssertEqual(first("~/a b/c.txt"), "/Users/me/a b/c.txt") // 空白の入ったパスも1つとして読む
        XCTAssertEqual(first("\"/tmp/a b.txt\""), "/tmp/a b.txt")
        XCTAssertEqual(first("`~/x.md`"), "/Users/me/x.md")
        XCTAssertEqual(first("file:///Users/me/a%20b/%E8%A1%A8.png"), "/Users/me/a b/表.png")
        XCTAssertEqual(first("/Users/me//docs/./x/../y/"), "/Users/me/docs/y")
        XCTAssertEqual(first("~/"), "/Users/me")
    }

    /// 入れたとおりのものを先に、行番号とエスケープを外したものを後にする
    func testFallbackOrder() {
        XCTAssertEqual(PathQuery.candidates("/p/a.swift:12:5", home: home), ["/p/a.swift:12:5", "/p/a.swift"])
        XCTAssertEqual(PathQuery.candidates("/p/My\\ File.txt:3", home: home), ["/p/My\\ File.txt:3", "/p/My\\ File.txt", "/p/My File.txt:3", "/p/My File.txt"])
    }

    func testNotPath() {
        for q in ["", " ", "/", "//", "/ png", "~", "docs/a.md", ".png", "png"] { XCTAssertEqual(PathQuery.candidates(q, home: home), [], q) }
    }

    /// パスにあるものがないときは、ホームから見たパスにしてインデックスで探す
    func testIndexQuery() {
        XCTAssertEqual(PathQuery.indexQuery("/Users/me/station/do", home: home), "station/do")
        XCTAssertEqual(PathQuery.indexQuery("~/station/do", home: home), "station/do")
        XCTAssertEqual(PathQuery.indexQuery("~/a.md:12", home: home), "a.md")
        XCTAssertEqual(PathQuery.indexQuery("/Users/me2/x", home: home), "/Users/me2/x") // 名前が似た別のホーム
        XCTAssertEqual(PathQuery.indexQuery("/ png", home: home), "/ png")
        XCTAssertEqual(PathQuery.indexQuery("docs/a.md x", home: home), "docs/a.md x")
    }

    func testHighlightSplit() {
        let a = PathHighlight.split(["docs/a.md", "x"], folder: "~/proj/docs")
        XCTAssertEqual(a.name, ["a.md", "x"])
        XCTAssertEqual(a.folder, ["docs", "x"])
        let b = PathHighlight.split(["proj/docs"], folder: "~/Proj/docs") // 場所だけに当たっている
        XCTAssertEqual(b.name, [])
        XCTAssertEqual(b.folder, ["proj/docs"])
    }
}

final class MiddleTruncatedTests: XCTestCase {
    func testKeepsShortStrings() {
        XCTAssertEqual("ダウンロード".middleTruncated(max: 24), "ダウンロード")
        XCTAssertEqual(String(repeating: "a", count: 24).middleTruncated(max: 24), String(repeating: "a", count: 24)) // ちょうどは省略しない
    }

    func testTruncatesTheMiddle() {
        let s = "Adobe Photoshop Lightroom Classic".middleTruncated(max: 20)
        XCTAssertEqual(s, "Adobe Pho…m Classic") // 前後9文字ずつと「…」で、20文字に収める
        XCTAssertLessThanOrEqual(s.count, 20)
    }

    func testCountsGraphemes() {
        XCTAssertEqual("👨‍👩‍👧🏳️‍🌈ab".middleTruncated(max: 4), "👨‍👩‍👧🏳️‍🌈ab") // 書記素で4文字なので、そのまま
        XCTAssertEqual("👨‍👩‍👧🏳️‍🌈abc".middleTruncated(max: 4), "👨‍👩‍👧…c")
    }
}

final class FileKindTests: XCTestCase {
    private func file(_ name: String) -> FileEntry { FileEntry(path: "/x/" + name, name: name, kind: .file) }

    func testTable() {
        XCTAssertEqual(FileKind.of(file("見積.pdf")), .pdf)
        XCTAssertEqual(FileKind.of(file("Shot.PNG")), .image) // 大文字の拡張子
        XCTAssertEqual(FileKind.of(file("100-kb.xlsx")), .sheet)
        XCTAssertEqual(FileKind.of(file("0-0-bounce.wav")), .audio)
        XCTAssertEqual(FileKind.of(file("capture.mov")), .video)
        XCTAssertEqual(FileKind.of(file("release.zip")), .archive)
        XCTAssertEqual(FileKind.of(file("Fily-0.3.2.dmg")), .disk)
        XCTAssertEqual(FileKind.of(file("118.27.23.1-nginx.conf")), .config)
        XCTAssertEqual(FileKind.of(file("package.json")), .code)
        XCTAssertEqual(FileKind.of(file("README.md")), .text)
        XCTAssertEqual(FileKind.of(file("review.key")), .slide)
        XCTAssertEqual(FileKind.of(file("notes.docx")), .doc)
    }

    func testFolderAppAndNoExtension() {
        XCTAssertEqual(FileKind.of(FileEntry(path: "/x/Nemo Agent", name: "Nemo Agent", kind: .folder)), .folder)
        XCTAssertEqual(FileKind.of(FileEntry(path: "/x/recent", name: "最近", kind: .place("clock"))), .folder)
        XCTAssertEqual(FileKind.of(file("Station.app")), .app)
        XCTAssertEqual(FileKind.of(file("Makefile")), .other)
        XCTAssertEqual(FileKind.of(file("data.zzzunknown")), .other)
        // フォルダとアプリはシステムのアイコンなので、記号を持たない。ほかは全部持つ
        XCTAssertNil(FileKind.folder.symbol)
        XCTAssertNil(FileKind.app.symbol)
        XCTAssertTrue(FileKind.allCases.filter { $0 != .folder && $0 != .app }.allSatisfy { $0.symbol != nil })
    }

    func testFallsBackToSystemType() {
        // 表にない拡張子は、UTTypeの種類で決める（jp2はシステムが持つJPEG 2000の型）
        XCTAssertEqual(FileKind.of(ext: "jp2"), .image)
    }
}
