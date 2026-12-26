import AppKit
import SwiftUI

enum PanelLayout {
    static let size = CGSize(width: 720, height: 400)
    static let radius: CGFloat = 14
    /// 上のツールバー。今いる場所の名前と検索欄（docs/mocks/toolbar.htmlの「B」）
    static let toolbarHeight: CGFloat = 44
    /// ツールバーの中の検索欄
    static let fieldHeight: CGFloat = 28
    /// 検索していないときの検索欄の幅
    static let idleFieldWidth: CGFloat = 200
    static let sidebarWidth: CGFloat = 148
    static let rowHeight: CGFloat = 26
    static let panePadding: CGFloat = 6
    static let pathBarHeight: CGFloat = 22
    /// フルディスクアクセスがないときだけ、パスの下に出す知らせ
    static let noticeHeight: CGFloat = 26
    /// 検索中だけツールバーの下に出す、範囲のタブの帯（docs/mocks/scope-switch.htmlの「C」）
    static let scopeBarHeight: CGFloat = 28
    /// 場所の一覧の右に並べる列の数
    static let paneCount = 3

    /// 列（検索中は結果）の領域の上端。ツールバーと線の下で、検索中はさらに範囲の帯と線の下
    static func contentTop(searchActive: Bool) -> CGFloat {
        toolbarHeight + 1 + (searchActive ? scopeBarHeight + 1 : 0)
    }
}

/// 行の操作をコントローラへ渡す
struct PanelActions {
    let select: (_ column: Int, _ row: Int, _ mode: SelectMode) -> Void
    let selectResult: (_ row: Int, _ mode: SelectMode) -> Void
    /// 右クリックのメニューを出す。行はもう選んである
    let contextMenu: (FileEntry, NSEvent, NSView) -> Void
    /// 虫眼鏡（⌘Fと同じ）。検索欄を出していなければ出し、出していれば範囲を切り替える
    let find: () -> Void
    /// 範囲の帯で、選んでいないタブを押した。そのタブの範囲にする
    let selectScope: (SearchScope) -> Void
    let open: (FileEntry) -> Void
    let drag: (FileEntry, NSEvent) -> Void
}

/// パネルの中身。左に場所の一覧、右に3つの列（docs/mocks/panel-columns.htmlの「D カラム + 場所」）。
/// Finderと同じく、場所の一覧は上から下まで通し、その右の上にツールバー、下にパスを置く（docs/mocks/toolbar.html）
struct PanelView: View {
    @ObservedObject var model: PanelModel
    let actions: PanelActions

    var body: some View {
        HStack(spacing: 0) {
            sidebar
            Divider()
            VStack(spacing: 0) {
                toolbar
                Divider()
                if model.searchActive {
                    scopeBar
                    Divider()
                }
                HStack(spacing: 0) {
                    // 範囲がホーム全体かフォルダより下のときと、パスを入れたときは、結果の一覧を出す。今いる場所のときは、列を残してその場で絞り込む
                    if model.showsResults {
                        searchResults
                    } else {
                        let panes = model.browser.panes(count: PanelLayout.paneCount, skipPlaces: true)
                        ForEach(Array(panes.enumerated()), id: \.offset) { i, pane in
                            if i > 0 { Divider() }
                            paneView(pane).frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                        }
                    }
                }
                Divider()
                pathBar
                if let notice = model.notice {
                    Divider()
                    noticeBar(notice)
                }
            }
        }
        .frame(width: PanelLayout.size.width, height: PanelLayout.size.height)
        // 背景は透かさない。ライトとダークはシステムに合わせる
        .background(Color(nsColor: .windowBackgroundColor))
        .clipShape(RoundedRectangle(cornerRadius: PanelLayout.radius))
        .overlay(RoundedRectangle(cornerRadius: PanelLayout.radius).strokeBorder(Color.primary.opacity(0.15), lineWidth: 1))
    }

    // MARK: - ツールバー

    /// 左に今いる場所の名前、右に検索欄。検索欄を押すか⌘Fで、ツールバー全体が入力欄になる。
    /// 範囲は入力欄には出さず、下の範囲の帯（`scopeBar`）に出す
    @ViewBuilder
    private var toolbar: some View {
        HStack(spacing: 8) {
            if model.searchActive {
                HStack(spacing: 6) {
                    Image(systemName: "magnifyingglass").foregroundStyle(.secondary)
                    SearchField(text: $model.query, placeholder: "名前かパスで絞り込む（.pngで拡張子、/でフォルダ）")
                }
                .padding(.horizontal, 10)
                .frame(height: PanelLayout.fieldHeight)
                .background(Capsule().fill(Color.primary.opacity(0.08)))
            } else {
                // 名前は、⌘Fで検索したときの範囲と同じもの（選んでいるものがフォルダならそのフォルダ、ファイルならその列のフォルダ）。
                // 押してもパネルを動かせるように、クリックは後ろの`WindowDragArea`へ通す
                Text(model.browser.location?.name ?? "")
                    .font(.system(size: 14, weight: .semibold))
                    .lineLimit(1).truncationMode(.middle)
                    .allowsHitTesting(false)
                Spacer(minLength: 8)
                idleField
            }
        }
        .padding(.leading, model.searchActive ? 8 : 14).padding(.trailing, 8)
        .frame(height: PanelLayout.toolbarHeight)
        // 検索欄の外を掴んで動かすと、パネルごと動かす
        .background(WindowDragArea())
    }

    /// 検索していないときの検索欄。入力は受けず、押すと⌘Fと同じく検索を始める
    private var idleField: some View {
        HStack(spacing: 6) {
            Image(systemName: "magnifyingglass")
            Text("検索")
            Spacer(minLength: 0)
            keycap("⌘F").font(.system(size: 11))
        }
        .font(.system(size: 13))
        .foregroundStyle(.secondary)
        .padding(.leading, 10).padding(.trailing, 6)
        .frame(width: PanelLayout.idleFieldWidth, height: PanelLayout.fieldHeight)
        .background(Capsule().fill(Color.primary.opacity(0.08)))
        .contentShape(Capsule())
        .onTapGesture { actions.find() }
        .help("名前かパスで絞り込む（⌘F）")
    }

    // MARK: - 範囲の帯

    /// 検索中だけ、ツールバーの下に出す。Finderの検索と同じく、始めた場所とホームをタブで並べ、語があれば当たった件数を添える。
    /// 始めた場所がフォルダで、下の階層があれば、間に「フォルダより下」のタブを足す。
    /// 選んでいないタブを押すと、その範囲に切り替わる。⌘Fは1段ずつ広げる。始めた場所がホームなら、ホームのタブだけ。
    /// 入れたパスにあるものを直接出しているときは、範囲に関係がないので、タブの代わりに「パス」とだけ出す
    private var scopeBar: some View {
        HStack(spacing: 4) {
            Text("検索:").foregroundStyle(.secondary).padding(.trailing, 2)
            if model.showsPath {
                scopeLabel(symbol: "arrow.turn.down.right", title: "パス", count: nil, on: true)
            } else {
                ForEach(Array(model.shownTabs.enumerated()), id: \.offset) { _, s in
                    scopeTab(s)
                }
            }
            Spacer(minLength: 8)
            if model.nextScope != nil {
                keycap("⌘F").font(.system(size: 11)).help("範囲を切り替える")
            }
        }
        .font(.system(size: 12))
        .lineLimit(1)
        .padding(.horizontal, 10)
        .frame(height: PanelLayout.scopeBarHeight)
    }

    private func scopeTab(_ s: SearchScope) -> some View {
        let on = model.shownScope == s
        // タブは縮めずに出すので、長いフォルダ名はここで中央を省略する
        return scopeLabel(symbol: s.symbol, title: s.tabTitle(model.name(of: s), limit: SearchScope.nameLimit(tabs: model.shownTabs.count)),
                          count: model.total(in: s), on: on)
            .contentShape(Rectangle())
            .onTapGesture { if !on { actions.selectScope(s) } }
    }

    private func scopeLabel(symbol: String, title: String, count: Int?, on: Bool) -> some View {
        HStack(spacing: 5) {
            Image(systemName: symbol).font(.system(size: 11))
            Text(title).fontWeight(on ? .semibold : .regular)
            if let count {
                Text("\(count)").monospacedDigit().foregroundStyle(.secondary)
            }
        }
        .foregroundStyle(on ? HierarchicalShapeStyle.primary : .secondary)
        .padding(.horizontal, 8)
        .frame(height: 22)
        .background(RoundedRectangle(cornerRadius: 6).fill(on ? Color.primary.opacity(0.12) : .clear))
        .fixedSize()
    }

    private func keycap(_ key: String) -> some View {
        Text(key).foregroundStyle(.primary)
            .padding(.horizontal, 5).padding(.vertical, 1)
            .background(RoundedRectangle(cornerRadius: 4).fill(Color.primary.opacity(0.1)))
    }

    // MARK: - 場所

    private static let sidebarLabelHeight: CGFloat = 20

    private var sidebar: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text("場所").font(.system(size: 11)).foregroundStyle(.secondary)
                .padding(.horizontal, 8).frame(height: Self.sidebarLabelHeight)
            if let places = model.browser.columns.first {
                ForEach(Array(places.entries.enumerated()), id: \.element.id) { row, entry in
                    EntryRow(entry: entry, state: rowState(column: 0, row: row), trailing: nil, showsChevron: false)
                        .overlay(RowMouseArea(inMulti: false, onDown: { _ in actions.select(0, row, .plain) }, onDoubleClick: {}, onDrag: { _ in }, onRightDown: { _, _ in }))
                }
            }
            Spacer(minLength: 0)
        }
        .padding(.horizontal, PanelLayout.panePadding)
        .padding(.bottom, PanelLayout.panePadding)
        // 上から下まで通す。最初の場所の行を、列の最初の行と同じ高さにそろえる
        .padding(.top, PanelLayout.toolbarHeight + 1 + PanelLayout.panePadding - Self.sidebarLabelHeight)
        .frame(width: PanelLayout.sidebarWidth)
        .frame(maxHeight: .infinity)
        .background(Color.primary.opacity(0.05))
        // 場所の一覧の上の余白も、ツールバーと同じくパネルを動かせる帯にする（Finderの信号機のあたりと同じ）
        .overlay(alignment: .top) { WindowDragArea().frame(height: PanelLayout.toolbarHeight) }
    }

    // MARK: - 列

    @ViewBuilder
    private func paneView(_ pane: ColumnBrowser.Pane) -> some View {
        switch pane {
        case .column(let index):
            columnView(index)
        case .preview(let entry):
            PreviewPane(entry: entry, store: model.thumbnails, now: model.now)
        case .empty:
            Color.clear
        }
    }

    /// ⌘Fで切り替える先の名前（当たるものがないときの案内に出す）。長い名前はタブと同じく縮める
    private var nextScopeTitle: String {
        let next = model.nextScope ?? .home
        return next.tabTitle(model.name(of: next), limit: SearchScope.nameLimit(tabs: 2))
    }

    private func columnView(_ index: Int) -> some View {
        let column = model.browser.columns[index]
        let recents = index == 1 && model.showsRecents
        // その場で絞り込んでいる列は、当たった部分に色を付ける
        let filtered = model.browser.filter?.column == index
        let tokens = filtered ? highlightTokens : []
        // 複数を選んでいる列なら、その選択
        let multi = model.browser.multi.flatMap { $0.column == index ? $0.selection : nil }
        return ScrollViewReader { proxy in
            ScrollView {
                LazyVStack(spacing: 0) {
                    if column.entries.isEmpty {
                        Group {
                            if filtered {
                                Text("「\(model.query.trimmingCharacters(in: .whitespaces))」に当たるものはありません\n⌘Fで\(nextScopeTitle)を探す")
                            } else {
                                Text("空のフォルダ")
                            }
                        }
                        .font(.system(size: 12)).foregroundStyle(.secondary).multilineTextAlignment(.center).padding(.top, 20)
                    }
                    ForEach(Array(column.entries.enumerated()), id: \.element.id) { row, entry in
                        EntryRow(entry: entry, state: rowState(column: index, row: row),
                                 trailing: recents ? RelativeTime.short(since: RecentSort.date(added: entry.added, modified: entry.modified), now: model.now) : nil,
                                 showsChevron: entry.isContainer, tokens: tokens)
                            .overlay(RowMouseArea(inMulti: multi?.contains(entry.path) ?? false,
                                                  onDown: { actions.select(index, row, $0) },
                                                  onDoubleClick: { actions.open(entry) },
                                                  onDrag: { actions.drag(entry, $0) },
                                                  onRightDown: { event, view in
                                                      // 複数を選んでいる中の行なら、選んだまま全部をメニューの対象にする
                                                      if !(multi?.contains(entry.path) ?? false) { actions.select(index, row, .plain) }
                                                      actions.contextMenu(entry, event, view)
                                                  }))
                            .id(entry.id)
                    }
                }
                .padding(PanelLayout.panePadding)
            }
            .onChange(of: column.selected?.id) { _, id in
                if let id { proxy.scrollTo(id) }
            }
        }
    }

    // MARK: - 検索結果

    /// 結果の列（幅は2列分）とプレビューの列
    @ViewBuilder
    private var searchResults: some View {
        let width = PanelLayout.size.width - PanelLayout.sidebarWidth - 1
        let previewWidth = ((width - CGFloat(PanelLayout.paneCount - 1)) / CGFloat(PanelLayout.paneCount)).rounded()
        let tokens = highlightTokens
        ScrollViewReader { proxy in
            ScrollView {
                LazyVStack(spacing: 0) {
                    if model.results.isEmpty {
                        Text(emptyMessage).font(.system(size: 12)).foregroundStyle(.secondary).padding(.top, 20)
                    }
                    ForEach(Array(model.results.enumerated()), id: \.element.id) { row, entry in
                        let inMulti = model.resultMulti?.contains(entry.path) ?? false
                        ResultRow(entry: entry, tokens: tokens, selected: model.isResultSelected(row))
                            .overlay(RowMouseArea(inMulti: inMulti,
                                                  onDown: { actions.selectResult(row, $0) },
                                                  onDoubleClick: { actions.open(entry) },
                                                  onDrag: { actions.drag(entry, $0) },
                                                  onRightDown: { event, view in
                                                      if !inMulti { actions.selectResult(row, .plain) }
                                                      actions.contextMenu(entry, event, view)
                                                  }))
                            .id(entry.id)
                    }
                }
                .padding(PanelLayout.panePadding)
            }
            .onChange(of: model.current?.id) { _, id in
                if let id { proxy.scrollTo(id) }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        Divider()
        Group {
            // 2件以上を選んでいるときは、列と同じくプレビューを出さない
            if let e = model.current, model.resultMulti == nil {
                PreviewPane(entry: e, store: model.thumbnails, now: model.now)
            } else {
                Color.clear
            }
        }
        .frame(width: previewWidth)
        .frame(maxHeight: .infinity, alignment: .topLeading)
    }

    private var emptyMessage: String {
        model.index.isBuilding ? "インデックスを作っています" : "当てはまるファイルがありません"
    }

    /// 色を付ける語。`/`（フォルダだけ）は、パスの区切りに色が付くので外す。パスを直接出しているときは、探していないので付けない
    private var highlightTokens: [String] {
        if model.showsPath { return [] }
        return FileIndex.tokens(PathQuery.indexQuery(model.query, home: Env.home)).filter { !FileIndex.isFolderToken($0) }.map { String(decoding: $0, as: UTF8.self) }
    }

    private func rowState(column: Int, row: Int) -> EntryRow.State {
        guard model.browser.isSelected(column: column, row: row) else { return .plain }
        // 検索中は、キー操作の対象が検索結果なので、場所の行は青くしない
        return model.browser.focus == column && !model.showsResults ? .focused : .selected
    }

    // MARK: - パスと知らせ

    /// 選んでいるもののパス。2件以上を選んでいるときは、主の行のパスと、右端に件数を出す
    private var pathBar: some View {
        HStack(spacing: 4) {
            if let e = model.current {
                if e.isPlace {
                    Text(e.name)
                } else {
                    let parts = HomePath.components(e.path, home: Env.home)
                    ForEach(Array(parts.enumerated()), id: \.offset) { i, part in
                        if i > 0 { Text("›").opacity(0.6) }
                        Text(part)
                    }
                }
            }
            Spacer(minLength: 0)
            let count = model.targets.count
            if count >= 2 {
                Text("\(count)項目を選択").monospacedDigit().layoutPriority(1)
            }
        }
        .lineLimit(1)
        .font(.system(size: 11))
        .foregroundStyle(.secondary)
        .padding(.horizontal, 12)
        .frame(height: PanelLayout.pathBarHeight)
    }

    private func noticeBar(_ notice: String) -> some View {
        HStack(spacing: 6) {
            Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.yellow)
            Text(notice).lineLimit(1)
            Spacer(minLength: 0)
        }
        .font(.system(size: 11))
        .padding(.horizontal, 12)
        .frame(height: PanelLayout.noticeHeight)
    }
}

/// 列の1行
struct EntryRow: View {
    enum State { case plain, selected, focused }

    let entry: FileEntry
    let state: State
    let trailing: String?
    let showsChevron: Bool
    /// その場で絞り込んでいるときに、名前の当たった部分に色を付ける語
    var tokens: [String] = []

    var body: some View {
        HStack(spacing: 7) {
            icon
            Text(tokens.isEmpty ? AttributedString(entry.name) : ResultRow.highlighted(entry.name, tokens: tokens)).lineLimit(1).truncationMode(.middle)
            Spacer(minLength: 0)
            if let trailing {
                Text(trailing).font(.system(size: 11)).foregroundStyle(state == .focused ? Color.white.opacity(0.8) : Color.secondary)
            }
            if showsChevron {
                Image(systemName: "chevron.right").font(.system(size: 9, weight: .semibold))
                    .foregroundStyle(state == .focused ? Color.white.opacity(0.8) : Color.secondary)
            }
        }
        .font(.system(size: 13))
        .foregroundStyle(state == .focused ? Color.white : Color.primary)
        // 隠しファイルは、Finderと同じく薄く出す
        .opacity(entry.isHidden && state != .focused ? 0.5 : 1)
        .padding(.horizontal, 8)
        .frame(height: PanelLayout.rowHeight)
        .background(RoundedRectangle(cornerRadius: 6).fill(background))
    }

    @ViewBuilder
    private var icon: some View {
        if case .place(let symbol) = entry.kind {
            Image(systemName: symbol).font(.system(size: 13))
                .foregroundStyle(state == .focused ? Color.white : Color.accentColor)
                .frame(width: 16, height: 16)
        } else {
            KindIcon(entry: entry, onAccent: state == .focused)
        }
    }

    private var background: Color {
        switch state {
        case .plain: return .clear
        case .selected: return Color.primary.opacity(0.12)
        case .focused: return Color.accentColor
        }
    }
}

/// 検索結果の1行。名前と、その下に場所を出す。当たった部分に色を付ける
struct ResultRow: View {
    static let height: CGFloat = 40

    let entry: FileEntry
    let tokens: [String]
    let selected: Bool

    var body: some View {
        let folder = HomePath.abbreviated((entry.path as NSString).deletingLastPathComponent, home: Env.home)
        let marks = PathHighlight.split(tokens, folder: folder)
        HStack(spacing: 9) {
            KindIcon(entry: entry, onAccent: selected)
            VStack(alignment: .leading, spacing: 1) {
                Text(Self.highlighted(entry.name, tokens: marks.name)).font(.system(size: 13)).lineLimit(1).truncationMode(.middle)
                Text(Self.highlighted(folder, tokens: marks.folder))
                    .font(.system(size: 11)).lineLimit(1).truncationMode(.head)
                    .foregroundStyle(selected ? Color.white.opacity(0.8) : Color.secondary)
            }
            Spacer(minLength: 0)
        }
        .foregroundStyle(selected ? Color.white : Color.primary)
        // 隠しファイルと、隠しフォルダの中のものは、列と同じく薄く出す
        .opacity(entry.isHidden && !selected ? 0.5 : 1)
        .padding(.horizontal, 8)
        .frame(height: Self.height)
        .background(RoundedRectangle(cornerRadius: 6).fill(selected ? Color.accentColor : Color.clear))
    }

    /// 語が当たった部分に色を付ける。表示する文字列をNFCにそろえてから、大文字小文字を無視して探す
    static func highlighted(_ text: String, tokens: [String]) -> AttributedString {
        let nfc = text.precomposedStringWithCanonicalMapping
        var out = AttributedString(nfc)
        for token in tokens where !token.isEmpty {
            var from = nfc.startIndex
            while let r = nfc.range(of: token, options: [.caseInsensitive], range: from..<nfc.endIndex) {
                if let lo = AttributedString.Index(r.lowerBound, within: out), let hi = AttributedString.Index(r.upperBound, within: out) {
                    out[lo..<hi].backgroundColor = Color.yellow.opacity(0.45)
                }
                from = r.upperBound
            }
        }
        return out
    }
}

/// 選んだファイルのプレビュー
struct PreviewPane: View {
    let entry: FileEntry
    @ObservedObject var store: ThumbnailStore
    let now: Date

    private static let dateFormat: DateFormatter = {
        let f = DateFormatter()
        f.dateFormat = "yyyy-MM-dd HH:mm"
        return f
    }()

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            ZStack {
                RoundedRectangle(cornerRadius: 6).fill(Color.primary.opacity(0.06))
                if let image = store.image(for: entry) {
                    Image(nsImage: image).resizable().aspectRatio(contentMode: .fit).padding(4)
                } else {
                    KindIcon(entry: entry, side: 48)
                }
            }
            .aspectRatio(1.5, contentMode: .fit)
            Text(entry.name).font(.system(size: 13)).lineLimit(3)
            Grid(alignment: .leadingFirstTextBaseline, horizontalSpacing: 8, verticalSpacing: 2) {
                GridRow { Text("種類").foregroundStyle(.secondary); Text(kind) }
                if let added {
                    GridRow { Text("追加日").foregroundStyle(.secondary); Text(Self.dateFormat.string(from: added)) }
                }
                GridRow { Text("場所").foregroundStyle(.secondary); Text(HomePath.abbreviated((entry.path as NSString).deletingLastPathComponent, home: Env.home)).lineLimit(3) }
            }
            .font(.system(size: 11))
            Spacer(minLength: 0)
        }
        .padding(12)
    }

    /// 検索結果は追加した日時を持っていないので、出すときに読む
    private var added: Date? {
        entry.added ?? (try? URL(fileURLWithPath: entry.path).resourceValues(forKeys: [.addedToDirectoryDateKey]))?.addedToDirectoryDate
    }

    private var kind: String {
        let values = try? URL(fileURLWithPath: entry.path).resourceValues(forKeys: [.localizedTypeDescriptionKey])
        return values?.localizedTypeDescription ?? "書類"
    }
}

/// 掴んで動かすと、パネルごと動かすAppKitのビュー。ツールバーと、場所の一覧の上の余白に敷く。
/// パネルは枠がなくタイトルバーもないので、`performDrag`で動かす（`isMovable`はfalseのままでも動く。2026-12-15に確認）。
/// 動かした位置は閉じるまで保ち、次に開くときはまたカーソルの横に出す
struct WindowDragArea: NSViewRepresentable {
    func makeNSView(context: Context) -> DragView { DragView() }
    func updateNSView(_ nsView: DragView, context: Context) {}

    final class DragView: NSView {
        override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

        override func mouseDown(with event: NSEvent) {
            window?.performDrag(with: event)
        }
    }
}

/// 行のクリック・ダブルクリック・ドラッグの開始を受けるAppKitのビュー。
/// SwiftUIの`onDrag`は、落ちたかどうかを受け取れないので使わない
struct RowMouseArea: NSViewRepresentable {
    /// この行が、2件以上選んでいる中の1つか
    let inMulti: Bool
    let onDown: (SelectMode) -> Void
    let onDoubleClick: () -> Void
    let onDrag: (NSEvent) -> Void
    let onRightDown: (NSEvent, NSView) -> Void

    func makeNSView(context: Context) -> MouseView {
        let v = MouseView()
        update(v)
        return v
    }

    func updateNSView(_ nsView: MouseView, context: Context) { update(nsView) }

    private func update(_ v: MouseView) {
        v.inMulti = inMulti
        v.onDown = onDown
        v.onDoubleClick = onDoubleClick
        v.onDrag = onDrag
        v.onRightDown = onRightDown
    }

    final class MouseView: NSView {
        var inMulti = false
        var onDown: ((SelectMode) -> Void)?
        var onDoubleClick: (() -> Void)?
        var onDrag: ((NSEvent) -> Void)?
        var onRightDown: ((NSEvent, NSView) -> Void)?
        private var downPoint: NSPoint?
        /// 複数を選んでいる中の行を押したときはtrue。掴まずに離したら、この行だけを選ぶ
        private var selectOnUp = false

        override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

        override func rightMouseDown(with event: NSEvent) {
            onRightDown?(event, self)
        }

        override func mouseDown(with event: NSEvent) {
            selectOnUp = false
            let flags = event.modifierFlags
            // controlを押しながらのクリックは、右クリックと同じ
            if flags.contains(.control) {
                downPoint = nil
                onRightDown?(event, self)
                return
            }
            if event.clickCount == 2 {
                downPoint = nil
                onDoubleClick?()
                return
            }
            // ⌘と⇧のクリックは、選ぶだけ（掴まない）
            if flags.contains(.command) || flags.contains(.shift) {
                downPoint = nil
                onDown?(flags.contains(.command) ? .toggle : .extend)
                return
            }
            downPoint = event.locationInWindow
            // 複数を選んでいる中の行は、押しただけでは選び直さない。そのまま掴めば、選んでいるもの全部を渡せる（Finderと同じ）
            if inMulti {
                selectOnUp = true
                return
            }
            onDown?(.plain)
        }

        override func mouseDragged(with event: NSEvent) {
            guard let start = downPoint else { return }
            let p = event.locationInWindow
            guard hypot(p.x - start.x, p.y - start.y) > 3 else { return }
            downPoint = nil
            selectOnUp = false
            onDrag?(event)
        }

        override func mouseUp(with event: NSEvent) {
            downPoint = nil
            if selectOnUp {
                selectOnUp = false
                onDown?(.plain)
            }
        }
    }
}

/// 検索欄。キー入力のフォーカスは、いつもここに置く
struct SearchField: NSViewRepresentable {
    @Binding var text: String
    let placeholder: String

    final class Field: NSTextField {
        static weak var current: Field?
    }

    func makeCoordinator() -> Coordinator { Coordinator(self) }

    func makeNSView(context: Context) -> Field {
        let f = Field()
        f.isBordered = false
        f.drawsBackground = false
        f.focusRingType = .none
        f.font = .systemFont(ofSize: 13)
        f.placeholderString = placeholder
        f.delegate = context.coordinator
        f.cell?.usesSingleLineMode = true
        f.cell?.isScrollable = true
        Field.current = f
        return f
    }

    func updateNSView(_ nsView: Field, context: Context) {
        context.coordinator.parent = self
        // 変換中に書き戻すと、未確定の文字が消える
        let composing = (nsView.currentEditor() as? NSTextView)?.hasMarkedText() ?? false
        if !composing, nsView.stringValue != text { nsView.stringValue = text }
    }

    final class Coordinator: NSObject, NSTextFieldDelegate {
        var parent: SearchField
        init(_ parent: SearchField) { self.parent = parent }

        func controlTextDidChange(_ obj: Notification) {
            guard let f = obj.object as? NSTextField else { return }
            parent.text = f.stringValue
        }
    }
}
