import AppKit
import Carbon
import Quartz
import SwiftUI

/// キー入力を受けられる、枠のないパネル。前面のアプリは切り替えない
final class FilyPanel: NSPanel {
    var onResignKey: (() -> Void)?

    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }

    override func resignKey() {
        super.resignKey()
        onResignKey?()
    }

    // Quick Lookのパネルは、キー入力を受けているウィンドウに「中身を出してよいか」を聞いてくる
    var quickLook: (QLPreviewPanelDataSource & QLPreviewPanelDelegate)?

    override func acceptsPreviewPanelControl(_ panel: QLPreviewPanel!) -> Bool { quickLook != nil }

    override func beginPreviewPanelControl(_ panel: QLPreviewPanel!) {
        panel.dataSource = quickLook
        panel.delegate = quickLook
        Log.write("quicklook.control_begin")
    }

    override func endPreviewPanelControl(_ panel: QLPreviewPanel!) {
        panel.dataSource = nil
        panel.delegate = nil
    }
}

extension NSScreen {
    /// `point`のある画面（どれにも入らなければ主画面）
    static func containing(_ point: NSPoint) -> NSScreen? {
        let screens = NSScreen.screens
        guard !screens.isEmpty else { return nil }
        return screens[ScreenPick.index(containing: point, in: screens.map(\.frame))]
    }
}

enum CloseReason: String {
    case escape, toggle, lostFocus, dropped, opened, copied, hook
}

/// パネルの開閉・キー操作・ドラッグ
final class PanelController: NSObject, NSDraggingSource, QLPreviewPanelDataSource, QLPreviewPanelDelegate {
    let model: PanelModel
    private let panel: FilyPanel
    private var hosting: NSHostingView<PanelView>?
    private var keyMonitor: Any?
    private var savedInputSource: TISInputSource?

    /// 開いている（掴んでいる間に見えなくしているときも含む）
    private(set) var isOpen = false
    private var closing = false
    /// 開いている間、「最近」の対象のフォルダの変更を受ける
    private var watcher: DirectoryWatcher?
    /// 掴んでいる間はtrue。キー入力を失っても閉じず、ホットキーも無視する
    private(set) var dragging = false
    private var lastDrag: [String: Any] = [:]
    /// Quick Lookを出している間はtrue。キー入力を失っても閉じない
    private(set) var quickLooking = false
    private var quickLookObserver: NSObjectProtocol?
    /// Quick Lookが閉じるアニメーションの途中に、出すよう頼まれたときはtrue。閉じ終わってから出す
    private var quickLookPending = false
    private var keepOpenUntil = Date.distantPast
    private var lastAction = ""
    /// 右クリックのメニューを出している間はtrue。キー入力を失っても閉じない
    private var menuOpen = false
    /// 検索中に↑↓で結果を選んだ直後はtrue。このときのspaceはQuick Lookにする（文字を打つと検索欄に戻る）
    private var resultsFocused = false

    init(model: PanelModel) {
        self.model = model
        panel = FilyPanel(
            contentRect: NSRect(origin: .zero, size: PanelLayout.size),
            // styleMaskはあとから付けても反映されないことがあるので、作るときに指定する
            styleMask: [.borderless, .fullSizeContentView, .nonactivatingPanel], backing: .buffered, defer: false)
        super.init()
        panel.level = .floating
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = true
        panel.hidesOnDeactivate = false
        panel.isMovable = false
        panel.isReleasedWhenClosed = false

        let actions = PanelActions(
            select: { [weak self] column, row, mode in self?.select(column: column, row: row, mode: mode) },
            selectResult: { [weak self] row, mode in
                self?.model.selectResult(row, mode: mode)
                self?.refreshQuickLook()
            },
            contextMenu: { [weak self] entry, event, view in self?.showContextMenu(for: entry, event: event, in: view) },
            find: { [weak self] in self?.find() },
            selectScope: { [weak self] s in self?.selectScope(s) },
            open: { [weak self] _ in self?.perform(.open) },
            drag: { [weak self] entry, event in self?.startDrag(entry, event: event) })
        // 背景は透かさない。面と角の丸みはSwiftUI側（PanelView）で描く
        let host = NSHostingView(rootView: PanelView(model: model, actions: actions))
        host.frame = NSRect(origin: .zero, size: PanelLayout.size)
        panel.contentView = host
        hosting = host

        panel.onResignKey = { [weak self] in
            guard let self, self.isOpen, !self.closing, !self.dragging, !self.menuOpen else { return }
            // Quick Lookのパネルは、出し終えたときに自分をキーウィンドウにする。キー入力はFilyのパネルで受けるので、取り直す
            if self.quickLooking {
                DispatchQueue.main.async { [weak self] in
                    guard let self, self.isOpen, self.quickLooking, !self.panel.isKeyWindow else { return }
                    self.panel.makeKey()
                    self.focusInput()
                    Log.write("quicklook.key_retaken")
                }
                return
            }
            // Quick Lookやメニューを閉じた直後は、一時的にキー入力を失う。取り直すので閉じない
            if Date() < self.keepOpenUntil {
                DispatchQueue.main.async { [weak self] in
                    guard let self, self.isOpen else { return }
                    self.panel.makeKeyAndOrderFront(nil)
                    self.focusInput()
                }
                return
            }
            self.close(.lostFocus)
        }
        panel.quickLook = self
        installKeyMonitor()
    }

    // MARK: - 開く・閉じる

    func toggle() {
        if dragging {
            Log.write("hotkey.ignored reason=dragging")
            return
        }
        if isOpen { close(.toggle) } else { open(anchor: NSEvent.mouseLocation) }
    }

    /// `focus`がfalseのときは、キー入力を取らずに表示だけする（dev版の検証フック用）
    func open(anchor: NSPoint, focus: Bool = true) {
        guard !dragging else { return }
        model.reset()
        resultsFocused = false
        guard let screen = NSScreen.containing(anchor) ?? NSScreen.main else { return }
        let frame = PanelPlacement.frame(size: PanelLayout.size, anchor: anchor, visible: screen.visibleFrame)
        panel.setFrame(frame, display: true)
        hosting?.layoutSubtreeIfNeeded()
        isOpen = true
        watcher = DirectoryWatcher(paths: Places.recentDirs.filter { FileManager.default.fileExists(atPath: $0) },
                                   latency: 0.3, fileEvents: false, queue: .main) { [weak self] _ in
            guard let self, self.isOpen, !self.dragging else { return }
            self.model.reload()
        }
        if focus {
            panel.makeKeyAndOrderFront(nil)
            focusInput()
        } else {
            panel.orderFrontRegardless()
        }
        panel.invalidateShadow()
        Log.write("panel.shown focus=\(focus) anchor=\(Int(anchor.x)),\(Int(anchor.y)) frame=\(Int(frame.minX)),\(Int(frame.minY)) front=\(Self.frontID())")
    }

    func close(_ reason: CloseReason) {
        guard isOpen else { return }
        closing = true
        quickLookPending = false
        if quickLooking { endQuickLook(restoreFocus: false) }
        panel.orderOut(nil)
        closing = false
        isOpen = false
        dragging = false
        watcher?.stop()
        watcher = nil
        restoreInputSource()
        Log.write("panel.closed reason=\(reason.rawValue) front=\(Self.frontID())")
    }

    /// キー入力の受け先を決める。検索欄を出しているときは検索欄、出していないときはパネルの中身
    private func focusInput() {
        func apply() {
            if model.searchActive, let field = SearchField.Field.current {
                if field.currentEditor() == nil { panel.makeFirstResponder(field) }
            } else if !model.searchActive, panel.firstResponder !== hosting {
                panel.makeFirstResponder(hosting)
            }
        }
        apply()
        // 開いた直後や検索欄を出した直後は、次のループでもう一度行う（検索欄はSwiftUIの更新のあとにできる）
        DispatchQueue.main.async { [weak self] in
            guard let self, self.isOpen, !self.dragging else { return }
            if !self.panel.isKeyWindow, !self.quickLooking { self.panel.makeKeyAndOrderFront(nil) }
            apply()
        }
    }

    /// 行を押して選ぶ。⌘を押しながらで足し引き、⇧を押しながらで範囲。
    /// 検索中に今いる場所より左（場所の一覧など）を押したら、別の場所へ移るので検索をやめる
    private func select(column: Int, row: Int, mode: SelectMode = .plain) {
        if model.endsSearchOnSelect(column: column) { endSearch() }
        model.select(column: column, row: row, mode: mode)
        refreshQuickLook()
    }

    // MARK: - 検索

    /// ⌘Fと虫眼鏡。検索欄を出していなければ出し、出していれば範囲を切り替える
    func find() {
        if model.searchActive { toggleScope() } else { beginSearch() }
    }

    /// 検索欄を出す。範囲は今いる場所。入力ソースをABCに切り替え、検索をやめるか閉じると戻す
    func beginSearch() {
        guard isOpen else { return }
        if !model.searchActive {
            if savedInputSource == nil { savedInputSource = InputSource.current() }
            InputSource.selectABC()
            model.beginSearch()
        }
        resultsFocused = false
        if !panel.isKeyWindow { panel.makeKeyAndOrderFront(nil) }
        focusInput()
        Log.write("search.begin scope=\(model.scope.label)")
    }

    /// 範囲を1段ずつ広げる（直下 → フォルダより下 → ホーム全体 → 直下）。打った語はそのまま
    private func toggleScope() {
        guard isOpen, model.searchActive else { return }
        model.toggleScope()
        afterScopeChange()
    }

    /// 範囲の帯のタブを押した。そのタブの範囲にする
    private func selectScope(_ s: SearchScope) {
        guard isOpen, model.searchActive else { return }
        model.setScope(s)
        afterScopeChange()
    }

    private func afterScopeChange() {
        resultsFocused = false
        focusInput()
        refreshQuickLook()
        Log.write("search.scope \(model.shownScope.label)")
    }

    private func endSearch() {
        model.endSearch()
        resultsFocused = false
        restoreInputSource()
        focusInput()
        refreshQuickLook()
        Log.write("search.end")
    }

    private func restoreInputSource() {
        if let s = savedInputSource {
            InputSource.select(s)
            savedInputSource = nil
        }
    }

    private static func frontID() -> String {
        NSWorkspace.shared.frontmostApplication?.bundleIdentifier ?? "-"
    }

    // MARK: - キー

    private func installKeyMonitor() {
        keyMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
            guard let self, self.isOpen, event.window === self.panel else { return event }
            return self.handleKey(event) ? nil : event
        }
    }

    /// 処理したらtrue。変換中の未確定の文字があるときは、IMEに渡す
    private func handleKey(_ event: NSEvent) -> Bool {
        if let editor = panel.firstResponder as? NSTextView, editor.hasMarkedText() { return false }
        let flags = event.modifierFlags.intersection([.command, .control, .option, .shift])
        let searching = model.searchActive
        if searching, handleEditKey(Int(event.keyCode), flags) { return true }
        switch Int(event.keyCode) {
        case kVK_Escape:
            // Quick Look → 検索 → パネル、の順に閉じる
            if quickLooking || quickLookPending { toggleQuickLook() } else if searching { endSearch() } else { close(.escape) }
            return true
        case kVK_Return, kVK_ANSI_KeypadEnter:
            // Enterだけでは何もしない。テキストの入力欄にも渡さない
            if flags.isEmpty { return true }
            if flags == .command { perform(.open); return true }
            return false
        case kVK_Space where flags.isEmpty:
            // Finderと同じく、spaceでQuick Lookを出し入れする。検索欄に打っている間は、語の区切りの空白にする
            if searching, !resultsFocused, !quickLooking, !quickLookPending { return false }
            // 押したままにしたときのキーリピートで、出し入れを繰り返さない
            if !event.isARepeat { perform(.quickLook) }
            return true
        case kVK_ANSI_Y where flags == .command:
            if !event.isARepeat { perform(.quickLook) }
            return true
        case kVK_ANSI_F where flags == .command:
            find()
            return true
        case kVK_ANSI_K where flags == .control && searching:
            // 検索欄では、カーソルより右を消す（macOSの入力欄の標準のキー）。検索していないときは、下の行で選択を上へ動かす
            resultsFocused = false
            return false
        case kVK_ANSI_Period where flags == [.command, .shift]:
            model.toggleHidden()
            refreshQuickLook()
            Log.write("hidden.toggled show=\(model.showHidden ? 1 : 0)")
            return true
        case kVK_ANSI_R where flags == .command:
            perform(.reveal)
            return true
        case kVK_ANSI_A where flags == .command && !searching:
            // 検索欄を出していないときは、フォーカスのある列を全部選ぶ（検索中の⌘Aは、検索欄の全選択）
            model.selectAll()
            refreshQuickLook()
            return true
        case kVK_DownArrow, kVK_UpArrow:
            // ⇧を押しながらなら、選ぶ範囲を伸ばす
            moveSelection(Int(event.keyCode) == kVK_DownArrow ? 1 : -1, extend: flags == .shift)
            return true
        case kVK_LeftArrow where flags.isEmpty && stepQuickLook(-1),
             kVK_RightArrow where flags.isEmpty && stepQuickLook(1):
            return true
        case kVK_ANSI_N where flags == .control, kVK_ANSI_J where flags == .control:
            moveSelection(1)
            return true
        case kVK_ANSI_P where flags == .control, kVK_ANSI_K where flags == .control:
            moveSelection(-1)
            return true
        case kVK_RightArrow where flags.isEmpty && !searching:
            model.moveRight()
            refreshQuickLook()
            return true
        case kVK_LeftArrow where flags.isEmpty && !searching:
            model.moveLeft()
            refreshQuickLook()
            return true
        default:
            if searching {
                // 文字は検索欄へ。打ち始めたら、spaceは空白に戻す
                resultsFocused = false
                return false
            }
            // 検索欄を出していないときは、使わないキーを捨てる（警告音を鳴らさない）。⌘付きはそのまま通す
            return !flags.contains(.command)
        }
    }

    /// 検索欄の編集のキー（⌘A・⌘C・⌘X・⌘V・⌘Z・⌘⇧Z）。メニューを持たないアプリなので、自分で検索欄に渡す。処理したらtrue
    private func handleEditKey(_ keyCode: Int, _ flags: NSEvent.ModifierFlags) -> Bool {
        guard flags == .command || flags == [.command, .shift], let editor = panel.firstResponder as? NSTextView else { return false }
        switch (keyCode, flags == .command) {
        case (kVK_ANSI_A, true):
            editor.selectAll(nil)
        case (kVK_ANSI_C, true):
            editor.copy(nil)
            return true
        case (kVK_ANSI_X, true):
            editor.cut(nil)
        case (kVK_ANSI_V, true):
            // 1行の欄なので、改行は空白にして入れる（Finderでコピーしたファイルは、名前が入る）
            if let s = NSPasteboard.general.string(forType: .string) {
                editor.insertText(s.components(separatedBy: .newlines).joined(separator: " "), replacementRange: editor.selectedRange())
            }
        case (kVK_ANSI_Z, true):
            editor.undoManager?.undo()
        case (kVK_ANSI_Z, false):
            editor.undoManager?.redo()
        default:
            return false
        }
        // 欄を書き換えたら、spaceは空白に戻す
        resultsFocused = false
        return true
    }

    private func moveSelection(_ delta: Int, extend: Bool = false) {
        model.moveVertical(delta, extend: extend)
        if model.searchActive { resultsFocused = true }
        refreshQuickLook()
    }

    // MARK: - 渡す操作

    enum Action: String {
        case open, copyPath, reveal, quickLook
    }

    /// 選んでいるもの（2件以上なら全部）に対して行う。場所の行（「最近」など）は対象にしない
    func perform(_ action: Action) {
        let entries = model.targets
        guard isOpen, let first = entries.first else { return }
        let paths = entries.map(\.path)
        lastAction = "\(action.rawValue) \(paths.joined(separator: " | "))"
        Log.write("action.\(action.rawValue) count=\(entries.count) name=\(first.name)")
        let urls = paths.map { URL(fileURLWithPath: $0) }
        switch action {
        case .open:
            close(.opened)
            for url in urls { NSWorkspace.shared.open(url) }
        case .copyPath:
            close(.copied)
            let pb = NSPasteboard.general
            pb.clearContents()
            // 2件以上なら、1行に1つ
            pb.setString(paths.joined(separator: "\n"), forType: .string)
            Toast.show(paths.count == 1 ? "パスをコピーしました: \(first.path)" : "\(paths.count)件のパスをコピーしました")
        case .reveal:
            close(.opened)
            NSWorkspace.shared.activateFileViewerSelecting(urls)
        case .quickLook:
            toggleQuickLook()
        }
    }

    // MARK: - 右クリックのメニュー

    private func showContextMenu(for entry: FileEntry, event: NSEvent, in view: NSView) {
        guard isOpen, !dragging, !entry.isPlace else { return }
        let menu = NSMenu()
        for (title, action) in [("開く", Action.open), ("Finderで表示", .reveal), ("Quick Look", .quickLook)] {
            let item = NSMenuItem(title: title, action: #selector(menuAction(_:)), keyEquivalent: "")
            item.target = self
            item.representedObject = action.rawValue
            menu.addItem(item)
        }
        menu.addItem(.separator())
        let copy = NSMenuItem(title: "パスをコピー", action: #selector(menuAction(_:)), keyEquivalent: "")
        copy.target = self
        copy.representedObject = Action.copyPath.rawValue
        menu.addItem(copy)
        Log.write("menu.shown name=\(entry.name) count=\(model.targets.count)")
        menuOpen = true
        NSMenu.popUpContextMenu(menu, with: event, for: view)
        menuOpen = false
        // メニューを閉じた直後は、一時的にキー入力を失うことがある
        keepOpenUntil = Date().addingTimeInterval(0.6)
        if isOpen, !quickLooking {
            panel.makeKeyAndOrderFront(nil)
            focusInput()
        }
    }

    @objc private func menuAction(_ sender: NSMenuItem) {
        guard let raw = sender.representedObject as? String, let action = Action(rawValue: raw) else { return }
        perform(action)
    }

    // MARK: - Quick Look

    /// 選択が変わったら、出しているQuick Lookの中身も変える
    private func refreshQuickLook() {
        guard quickLooking else { return }
        QLPreviewPanel.shared()?.reloadData()
    }

    /// プレビューの列のサムネイルの位置（画面座標）。Quick Lookが、ここから広がってここへ戻る。出していなければ`.zero`
    private func previewFrameOnScreen() -> NSRect {
        let f = panel.frame
        let top = PanelLayout.contentTop(searchActive: model.searchActive) + 12
        let area = PanelLayout.size.width - PanelLayout.sidebarWidth - 1
        let paneWidth = (area - CGFloat(PanelLayout.paneCount - 1)) / CGFloat(PanelLayout.paneCount)
        var x: CGFloat
        if model.showsResults {
            guard model.current != nil, model.resultMulti == nil else { return .zero }
            x = f.maxX - paneWidth
        } else {
            let panes = model.browser.panes(count: PanelLayout.paneCount, skipPlaces: true)
            guard let i = panes.firstIndex(where: { if case .preview = $0 { return true } else { return false } }) else { return .zero }
            x = f.minX + PanelLayout.sidebarWidth + 1 + CGFloat(i) * (paneWidth + 1)
        }
        x += 12
        let w = paneWidth - 24, h = w / 1.5
        return NSRect(x: x, y: f.maxY - top - h, width: w, height: h)
    }

    func previewPanel(_ panel: QLPreviewPanel!, sourceFrameOnScreenFor item: QLPreviewItem!) -> NSRect {
        previewFrameOnScreen()
    }

    func previewPanel(_ panel: QLPreviewPanel!, transitionImageFor item: QLPreviewItem!, contentRect: UnsafeMutablePointer<NSRect>!) -> Any! {
        model.current.flatMap { model.thumbnails.image(for: $0) }
    }

    private func toggleQuickLook() {
        guard let ql = QLPreviewPanel.shared() else { return }
        if quickLookPending {
            // 閉じ終わるのを待っている間にもう一度押したら、出すのをやめる
            quickLookPending = false
            Log.write("quicklook.pending_cancelled")
            return
        }
        if quickLooking {
            keepOpenUntil = Date().addingTimeInterval(0.6)
            endQuickLook(restoreFocus: true)
            return
        }
        // 閉じるアニメーションの途中で出すと、閉じ終わったときに、出したばかりのQuick Lookも一緒に閉じる。閉じ終わってから出す
        if ql.isVisible {
            quickLookPending = true
            Log.write("quicklook.pending")
            showQuickLookWhenClosed(attempts: 20)
            return
        }
        showQuickLook(ql)
    }

    private func showQuickLook(_ ql: QLPreviewPanel) {
        quickLooking = true
        // パネルより手前に出す
        ql.level = NSWindow.Level(rawValue: panel.level.rawValue + 1)
        ql.collectionBehavior.insert(.fullScreenAuxiliary)
        quickLookObserver = NotificationCenter.default.addObserver(forName: NSWindow.willCloseNotification, object: ql, queue: .main) { [weak self] _ in
            self?.endQuickLook(restoreFocus: true)
        }
        // 中身の持ち主を決めて、中身を読ませてから出す。先に出すと、「項目が選択されていません」で出たあとに、
        // 中身に合わせて位置と大きさが変わってカクつく。検索欄を出していないときは、updateControllerを呼ばないとFilyのパネルに問い合わせが来ない
        ql.updateController()
        if ql.currentController == nil {
            ql.dataSource = self
            ql.delegate = self
        }
        ql.reloadData()
        // `orderFront`で出す。`orderFrontRegardless`だと、Quick Lookの出し方（位置の計算と広がるアニメーション）を通らず、
        // 画面の左下に「項目が選択されていません」で出てから、中身に合わせて動く。
        // `makeKeyAndOrderFront`も使わない。Quick Lookのパネルは、アクティブでないアプリではキー入力を受けられず、キー入力が前面のアプリへ流れる。
        // キー入力はFilyのパネルが受け続け、↑↓・⌘Y・Escを自分で処理する（出し終えたときにQuick Lookがキーウィンドウを取るので、onResignKeyで取り直す）
        ql.orderFront(nil)
        panel.makeKey()
        focusInput()
        Log.write("quicklook.shown visible=\(ql.isVisible ? 1 : 0) panel_key=\(panel.isKeyWindow ? 1 : 0)")
    }

    /// 閉じるアニメーションが終わるのを待ってから出す。50msごとに見て、1秒たっても閉じ終わらなければ、そのまま出す
    private func showQuickLookWhenClosed(attempts: Int) {
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.05) { [weak self] in
            guard let self, self.quickLookPending else { return }
            guard self.isOpen, !self.dragging else { self.quickLookPending = false; return }
            guard let ql = QLPreviewPanel.shared() else { self.quickLookPending = false; return }
            if attempts > 0, ql.isVisible {
                self.showQuickLookWhenClosed(attempts: attempts - 1)
                return
            }
            self.quickLookPending = false
            Log.write("quicklook.pending_done waited=\((20 - attempts + 1) * 50)ms")
            self.showQuickLook(ql)
        }
    }

    private func endQuickLook(restoreFocus: Bool) {
        guard quickLooking else { return }
        quickLooking = false
        if let o = quickLookObserver { NotificationCenter.default.removeObserver(o) }
        quickLookObserver = nil
        // `orderOut`では画面に残ることがあるので、`close`で閉じる
        if QLPreviewPanel.sharedPreviewPanelExists(), let ql = QLPreviewPanel.shared(), ql.isVisible { ql.close() }
        Log.write("quicklook.closed")
        if restoreFocus, isOpen {
            keepOpenUntil = Date().addingTimeInterval(0.6)
            focusInput()
            panel.makeKeyAndOrderFront(nil)
            focusInput()
        }
    }

    /// Quick Lookに出すのは、選んでいるもの全部。2件以上なら、Quick Lookの中で←→で前後へ移る
    func numberOfPreviewItems(in panel: QLPreviewPanel!) -> Int {
        let targets = model.targets
        Log.write("quicklook.items n=\(targets.count) name=\(targets.first?.name ?? "-")")
        return targets.count
    }

    func previewPanel(_ panel: QLPreviewPanel!, previewItemAt index: Int) -> QLPreviewItem! {
        let targets = model.targets
        return URL(fileURLWithPath: targets.indices.contains(index) ? targets[index].path : "") as NSURL
    }

    /// 2件以上をQuick Lookに出しているときの←→。選択は変えずに、Quick Lookの中で前後の項目へ移る。移ったらtrue
    private func stepQuickLook(_ delta: Int) -> Bool {
        let n = model.targets.count
        guard quickLooking, n >= 2, let ql = QLPreviewPanel.shared() else { return false }
        ql.currentPreviewItemIndex = max(0, min(n - 1, ql.currentPreviewItemIndex + delta))
        Log.write("quicklook.step index=\(ql.currentPreviewItemIndex)")
        return true
    }

    // MARK: - 掴んで落とす

    /// 掴む。選んでいるものの1つを掴んだら、選んでいるもの全部を渡す
    private func startDrag(_ item: FileEntry, event: NSEvent) {
        guard isOpen, !dragging, !item.isPlace, let content = panel.contentView else { return }
        let targets = model.targets
        let entries = targets.contains { $0.path == item.path } ? targets : [item]
        let p = content.convert(event.locationInWindow, from: nil)
        let items: [NSDraggingItem] = entries.enumerated().map { i, e in
            let d = NSDraggingItem(pasteboardWriter: URL(fileURLWithPath: e.path) as NSURL)
            let icon = (IconStore.icon(for: e).copy() as? NSImage) ?? NSImage()
            icon.size = NSSize(width: 48, height: 48)
            // 2件以上は、少しずつずらして重ねる（ずらすのは5枚まで）
            let o = CGFloat(min(i, 4)) * 4
            d.setDraggingFrame(NSRect(x: p.x - 24 + o, y: p.y - 24 - o, width: 48, height: 48), contents: icon)
            return d
        }
        dragging = true
        lastDrag = ["state": "dragging", "name": item.name, "count": entries.count]
        Log.write("drag.started name=\(item.name) count=\(entries.count)")
        let session = content.beginDraggingSession(with: items, event: event, source: self)
        // 2件以上は、重ねた形に件数を添えて運ぶ
        if items.count > 1 { session.draggingFormation = .pile }
        // 掴んでいる間は、パネルを画面から外す。下にあったウィンドウへ落とせるようにするため。
        // `alphaValue = 0`と`ignoresMouseEvents = true`で隠す方法は、ドラッグの終わりの知らせが来なくなるので使わない
        // （2026-12-15に確認。経緯はdocs/plansの初期実装のplanのログ）
        panel.orderOut(nil)
    }

    /// 落とし損ねたとき。同じ場所・同じ選択のまま戻す
    private func restoreAfterDrag() {
        panel.makeKeyAndOrderFront(nil)
        focusInput()
    }

    /// 持ち出しはコピーに限る（Finderで同じボリュームへ落とすと、デフォルトでは移動になるため）
    func draggingSession(_ session: NSDraggingSession, sourceOperationMaskFor context: NSDraggingContext) -> NSDragOperation {
        .copy
    }

    func draggingSession(_ session: NSDraggingSession, endedAt screenPoint: NSPoint, operation: NSDragOperation) {
        dragging = false
        lastDrag = ["state": "ended", "operation": Int(operation.rawValue), "x": Int(screenPoint.x), "y": Int(screenPoint.y),
                    "name": lastDrag["name"] ?? "", "count": lastDrag["count"] ?? 0]
        Log.write("drag.ended operation=\(operation.rawValue) at=\(Int(screenPoint.x)),\(Int(screenPoint.y)) front=\(Self.frontID())")
        if operation != [] {
            close(.dropped)
        } else {
            restoreAfterDrag()
            Log.write("panel.restored_after_drag")
        }
    }

    // MARK: - 検証フック（dev版のみ）

    #if DEBUG
    /// `--open [x,y]`（ホットキーと同じ処理。座標はAppKitの画面座標）/ `--show [x,y]`（キー入力を取らずに表示だけ）/
    /// `--hide` / `--key down|up|left|right|escape|space|hidden|shift-down|shift-up|all` / `--search` / `--action open|copyPath|reveal|quickLook` / `--select <列>,<行>` /
    /// `--click <列>,<行> [cmd|shift]`（列-1は検索結果） / `--query <文字列>` / `--reload` / `--dump-index <txt>` / `--appearance light|dark|system` /
    /// `--dump <json>` / `--snapshot <png>`
    func runHookCommands(_ args: [String]) {
        var queue = args
        func point() -> NSPoint {
            if let s = queue.first, let p = Self.parsePoint(s) {
                queue.removeFirst()
                return p
            }
            return NSEvent.mouseLocation
        }
        func next() {
            guard !queue.isEmpty else { return }
            let cmd = queue.removeFirst()
            switch cmd {
            case "--open":
                open(anchor: point())
                next()
            case "--show":
                open(anchor: point(), focus: false)
                next()
            case "--hide":
                close(.hook)
                next()
            case "--key":
                let k = queue.isEmpty ? "" : queue.removeFirst()
                // 実際のキーと同じ処理を通す
                switch k {
                case "down": moveSelection(1)
                case "up": moveSelection(-1)
                case "right": if !model.searchActive { model.moveRight(); refreshQuickLook() }
                case "left": if !model.searchActive { model.moveLeft(); refreshQuickLook() }
                case "escape":
                    if quickLooking || quickLookPending { toggleQuickLook() } else if model.searchActive { endSearch() } else { close(.escape) }
                case "space":
                    if !(model.searchActive && !resultsFocused && !quickLooking && !quickLookPending) { perform(.quickLook) }
                case "hidden":
                    model.toggleHidden()
                    refreshQuickLook()
                case "shift-down": moveSelection(1, extend: true)
                case "shift-up": moveSelection(-1, extend: true)
                case "all": if !model.searchActive { model.selectAll(); refreshQuickLook() }
                default: Log.write("hook.unknown_key \(k)")
                }
                next()
            case "--select":
                if let p = queue.first.flatMap({ Self.parsePoint($0) }) {
                    queue.removeFirst()
                    select(column: Int(p.x), row: Int(p.y))
                }
                next()
            case "--click":
                // 行を押すのと同じ選び方。cmdは⌘クリック、shiftは⇧クリック。列が-1なら検索結果の行
                if let p = queue.first.flatMap({ Self.parsePoint($0) }) {
                    queue.removeFirst()
                    var mode = SelectMode.plain
                    if let m = queue.first, m == "cmd" || m == "shift" {
                        queue.removeFirst()
                        mode = m == "cmd" ? .toggle : .extend
                    }
                    if Int(p.x) < 0 {
                        model.selectResult(Int(p.y), mode: mode)
                        refreshQuickLook()
                    } else {
                        select(column: Int(p.x), row: Int(p.y), mode: mode)
                    }
                }
                next()
            case "--reload":
                model.reload()
                next()
            case "--action":
                if let a = queue.first.flatMap({ Action(rawValue: $0) }) {
                    queue.removeFirst()
                    perform(a)
                }
                next()
            case "--appearance":
                // 見た目の確認用。light / dark / system
                let name = queue.isEmpty ? "system" : queue.removeFirst()
                panel.appearance = name == "light" ? NSAppearance(named: .aqua) : name == "dark" ? NSAppearance(named: .darkAqua) : nil
                next()
            case "--dump-index":
                let path = queue.isEmpty ? "/tmp/fily-index.txt" : queue.removeFirst()
                try? model.index.index.allPaths().sorted().joined(separator: "\n").write(toFile: path, atomically: true, encoding: .utf8)
                next()
            case "--search":
                // 虫眼鏡・⌘Fと同じ（出していなければ出し、出していれば範囲を切り替える）
                find()
                next()
            case "--query":
                // 検索欄を出して、語を入れる
                if !model.searchActive { beginSearch() }
                model.query = queue.isEmpty ? "" : queue.removeFirst()
                next()
            case "--dump":
                let path = queue.isEmpty ? "/tmp/fily-state.json" : queue.removeFirst()
                // 表示やキー入力の状態が落ち着いてから書く
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) { [weak self] in
                    self?.dump(to: path)
                    next()
                }
            case "--snapshot":
                let path = queue.isEmpty ? "/tmp/fily-snapshot.png" : queue.removeFirst()
                snapshot(to: path) { next() }
            default:
                Log.write("hook.unknown \(cmd)")
                next()
            }
        }
        next()
    }

    private static func parsePoint(_ s: String) -> NSPoint? {
        let parts = s.split(separator: ",").compactMap { Double($0) }
        return parts.count == 2 ? NSPoint(x: parts[0], y: parts[1]) : nil
    }

    private func dump(to path: String) {
        let f = panel.frame
        let primaryHeight = NSScreen.screens.first?.frame.height ?? 0
        let browser = model.browser
        let panes = browser.panes(count: PanelLayout.paneCount, skipPlaces: true)
        let paneWidth = (PanelLayout.size.width - PanelLayout.sidebarWidth - CGFloat(PanelLayout.paneCount)) / CGFloat(PanelLayout.paneCount)
        // 見えている列ごとに、行の中心を、左上が原点の画面座標で出す（マウスを動かすツールに渡す用。スクロールしていない前提）
        var paneInfo: [[String: Any]] = []
        for (i, pane) in panes.enumerated() {
            let x0 = f.minX + PanelLayout.sidebarWidth + 1 + CGFloat(i) * (paneWidth + 1)
            switch pane {
            case .column(let c):
                let rows: [[Int]] = browser.columns[c].entries.indices.prefix(11).map { r in
                    let yFromTop = PanelLayout.contentTop(searchActive: model.searchActive) + PanelLayout.panePadding + CGFloat(r) * PanelLayout.rowHeight + PanelLayout.rowHeight / 2
                    return [Int(x0 + paneWidth / 2), Int(primaryHeight - (f.maxY - yFromTop))]
                }
                paneInfo.append(["kind": "column", "column": c, "rowCenters": rows])
            case .preview(let e):
                paneInfo.append(["kind": "preview", "name": e.name, "hasThumbnail": model.thumbnails.image(for: e) != nil])
            case .empty:
                paneInfo.append(["kind": "empty"])
            }
        }
        let columns: [[String: Any]] = browser.columns.enumerated().map { i, c in
            ["names": c.entries.map(\.name), "selection": c.selection ?? -1,
             "selected": c.entries.indices.filter { browser.isSelected(column: i, row: $0) }]
        }
        // 検索結果の行の中心（結果を出しているときだけ。スクロールしていない前提）
        let resultsWidth = PanelLayout.size.width - PanelLayout.sidebarWidth - 1 - paneWidth.rounded() - 1
        let resultRowCenters: [[Int]] = model.showsResults ? model.results.indices.prefix(7).map { r in
            let yFromTop = PanelLayout.contentTop(searchActive: model.searchActive) + PanelLayout.panePadding + CGFloat(r) * ResultRow.height + ResultRow.height / 2
            return [Int(f.minX + PanelLayout.sidebarWidth + 1 + resultsWidth / 2), Int(primaryHeight - (f.maxY - yFromTop))]
        } : []
        let state: [String: Any] = [
            "open": isOpen,
            "visible": panel.isVisible,
            "key": panel.isKeyWindow,
            "frame": [Int(f.minX), Int(f.minY), Int(f.width), Int(f.height)],
            "frameTopLeft": [Int(f.minX), Int(primaryHeight - f.maxY)],
            "appActive": NSApp.isActive,
            "front": Self.frontID(),
            "dragging": dragging,
            "quickLooking": quickLooking,
            "quickLookVisible": QLPreviewPanel.sharedPreviewPanelExists() && (QLPreviewPanel.shared()?.isVisible ?? false),
            "lastAction": lastAction,
            "lastToast": Toast.lastMessage,
            "fullDiskAccess": Permissions.hasFullDiskAccess,
            "pasteboardFiles": (NSPasteboard.general.readObjects(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true]) as? [URL] ?? []).map(\.path),
            "pasteboardString": NSPasteboard.general.string(forType: .string) ?? "",
            "lastDrag": lastDrag,
            "query": model.query,
            "searching": model.isSearching,
            "results": model.results.prefix(30).map { HomePath.abbreviated($0.path, home: Env.home) },
            "showsResults": model.showsResults,
            "homeTotal": model.homeTotal ?? -1,
            "filterColumn": model.browser.filter?.column ?? -1,
            "resultSelection": model.resultSelection,
            "resultMulti": model.resultMulti != nil,
            "resultRowCenters": resultRowCenters,
            "multiColumn": browser.multi?.column ?? -1,
            "targets": model.targets.map { HomePath.abbreviated($0.path, home: Env.home) },
            "indexCount": model.index.index.count,
            "indexBuilding": model.index.isBuilding,
            "indexBuildMs": model.index.lastBuildMillis,
            "home": Env.home,
            "focus": browser.focus,
            "columns": columns,
            "panes": paneInfo,
            "current": model.current?.path ?? "",
            "pathBar": model.current.map { $0.isPlace ? [$0.name] : HomePath.components($0.path, home: Env.home) } ?? [],
            "fieldIsFirstResponder": SearchField.Field.current?.currentEditor() != nil,
            "searchActive": model.searchActive,
            "scope": model.name(of: model.shownScope),
            "showsPath": model.showsPath,
            "localScope": model.name(of: model.localScope),
            "subtreeTotal": model.subtreeTotal ?? -1,
            "scopeTabs": model.shownTabs.map { s in
                ["name": model.name(of: s), "selected": s == model.shownScope, "total": model.total(in: s) ?? -1] as [String: Any]
            },
            "showHidden": model.showHidden,
            "resultsFocused": resultsFocused,
            "previewFrame": { let r = previewFrameOnScreen(); return [Int(r.minX), Int(r.minY), Int(r.width), Int(r.height)] }(),
            "version": Env.version,
        ]
        do {
            let data = try JSONSerialization.data(withJSONObject: state, options: [.prettyPrinted, .sortedKeys])
            try data.write(to: URL(fileURLWithPath: path))
            Log.write("hook.dump \(path)")
        } catch {
            Log.write("hook.dump_failed \(error)")
        }
    }

    private func snapshot(to path: String, completion: @escaping () -> Void) {
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) { [weak self] in
            guard let self, let view = self.panel.contentView else { completion(); return }
            view.layoutSubtreeIfNeeded()
            if let rep = view.bitmapImageRepForCachingDisplay(in: view.bounds) {
                view.cacheDisplay(in: view.bounds, to: rep)
                if let png = rep.representation(using: .png, properties: [:]) {
                    do {
                        try png.write(to: URL(fileURLWithPath: path))
                        Log.write("snapshot.saved \(path) \(Int(view.bounds.width))x\(Int(view.bounds.height))")
                    } catch {
                        Log.write("snapshot.failed \(error)")
                    }
                }
            }
            completion()
        }
    }
    #endif
}
