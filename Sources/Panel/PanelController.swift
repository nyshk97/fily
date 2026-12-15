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
    case escape, toggle, lostFocus, dropped, paste, opened, copied, hook
}

/// パネルの開閉・キー操作・ドラッグ
final class PanelController: NSObject, NSDraggingSource, QLPreviewPanelDataSource, QLPreviewPanelDelegate {
    let model: PanelModel
    private let panel: FilyPanel
    private let effect = NSVisualEffectView()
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
    private var keepOpenUntil = Date.distantPast
    private var lastAction = ""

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

        effect.material = .popover
        effect.blendingMode = .behindWindow
        effect.state = .active
        effect.maskImage = Self.roundedMask(radius: PanelLayout.radius)
        panel.contentView = effect

        let actions = PanelActions(
            select: { [weak self] column, row in self?.model.select(column: column, row: row) },
            selectResult: { [weak self] row in self?.model.selectResult(row) },
            open: { [weak self] _ in self?.perform(.open) },
            drag: { [weak self] entry, event in self?.startDrag(entry, event: event) })
        let host = NSHostingView(rootView: PanelView(model: model, actions: actions))
        host.translatesAutoresizingMaskIntoConstraints = true
        host.autoresizingMask = [.width, .height]
        host.frame = effect.bounds
        effect.addSubview(host)
        hosting = host

        panel.onResignKey = { [weak self] in
            guard let self, self.isOpen, !self.closing, !self.dragging, !self.quickLooking else { return }
            // Quick Lookを閉じた直後は、一時的にキー入力を失う。取り直すので閉じない
            if Date() < self.keepOpenUntil {
                DispatchQueue.main.async { [weak self] in
                    guard let self, self.isOpen else { return }
                    self.panel.makeKeyAndOrderFront(nil)
                    self.focusField()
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

    /// `focus`がfalseのときは、キー入力も入力ソースも取らずに表示だけする（dev版の検証フック用）
    func open(anchor: NSPoint, focus: Bool = true) {
        guard !dragging else { return }
        model.reset()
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
            if savedInputSource == nil { savedInputSource = InputSource.current() }
            InputSource.selectABC()
            panel.makeKeyAndOrderFront(nil)
            focusField()
        } else {
            panel.orderFrontRegardless()
        }
        Log.write("panel.shown focus=\(focus) anchor=\(Int(anchor.x)),\(Int(anchor.y)) frame=\(Int(frame.minX)),\(Int(frame.minY)) front=\(Self.frontID())")
    }

    func close(_ reason: CloseReason) {
        guard isOpen else { return }
        closing = true
        if quickLooking { endQuickLook(restoreFocus: false) }
        panel.orderOut(nil)
        closing = false
        isOpen = false
        dragging = false
        watcher?.stop()
        watcher = nil
        if let s = savedInputSource {
            InputSource.select(s)
            savedInputSource = nil
        }
        Log.write("panel.closed reason=\(reason.rawValue) front=\(Self.frontID())")
    }

    private func focusField() {
        if let field = SearchField.Field.current { panel.makeFirstResponder(field) }
        // 開いた直後はキー入力を受ける状態になりきらないことがあるので、次のループでもう一度行う
        DispatchQueue.main.async { [weak self] in
            guard let self, self.isOpen, !self.dragging else { return }
            if !self.panel.isKeyWindow { self.panel.makeKeyAndOrderFront(nil) }
            guard let field = SearchField.Field.current else {
                Log.write("panel.focus_failed no_field")
                return
            }
            if field.currentEditor() == nil { self.panel.makeFirstResponder(field) }
        }
    }

    private static func frontID() -> String {
        NSWorkspace.shared.frontmostApplication?.bundleIdentifier ?? "-"
    }

    private static func roundedMask(radius: CGFloat) -> NSImage {
        let d = radius * 2 + 1
        let image = NSImage(size: NSSize(width: d, height: d), flipped: false) { rect in
            NSColor.black.setFill()
            NSBezierPath(roundedRect: rect, xRadius: radius, yRadius: radius).fill()
            return true
        }
        image.capInsets = NSEdgeInsets(top: radius, left: radius, bottom: radius, right: radius)
        image.resizingMode = .stretch
        return image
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
        if quickLooking {
            // Quick Lookを出している間は、Escと⌘Yで閉じ、↑↓で中身を切り替える。ほかの操作はそのまま通す
            switch Int(event.keyCode) {
            case kVK_Escape:
                toggleQuickLook()
                return true
            case kVK_DownArrow, kVK_UpArrow:
                model.moveVertical(Int(event.keyCode) == kVK_DownArrow ? 1 : -1)
                QLPreviewPanel.shared()?.reloadData()
                return true
            default:
                break
            }
        }
        switch Int(event.keyCode) {
        case kVK_Escape:
            close(.escape)
            return true
        case kVK_Return, kVK_ANSI_KeypadEnter:
            if flags.isEmpty { perform(.paste); return true }
            if flags == .command { perform(.open); return true }
            return false
        case kVK_ANSI_C:
            guard flags == [.command, .shift] else { return false }
            perform(.copyPath)
            return true
        case kVK_ANSI_Y:
            guard flags == .command else { return false }
            perform(.quickLook)
            return true
        case kVK_ANSI_R:
            guard flags == .command else { return false }
            perform(.reveal)
            return true
        case kVK_DownArrow:
            model.moveVertical(1)
            return true
        case kVK_UpArrow:
            model.moveVertical(-1)
            return true
        case kVK_ANSI_N, kVK_ANSI_J:
            guard flags == .control else { return false }
            model.moveVertical(1)
            return true
        case kVK_ANSI_P, kVK_ANSI_K:
            guard flags == .control else { return false }
            model.moveVertical(-1)
            return true
        case kVK_RightArrow:
            // 検索欄に文字があるときは、検索欄のカーソルを動かす
            guard flags.isEmpty, !model.isSearching, model.query.isEmpty else { return false }
            model.moveRight()
            return true
        case kVK_LeftArrow:
            guard flags.isEmpty, !model.isSearching, model.query.isEmpty else { return false }
            model.moveLeft()
            return true
        default:
            return false
        }
    }

    // MARK: - 渡す操作

    enum Action: String {
        case paste, open, copyPath, reveal, quickLook
    }

    /// 選んでいるものに対して行う。場所の行（「最近」など）は対象にしない
    func perform(_ action: Action) {
        guard isOpen, let entry = model.current, !entry.isPlace else { return }
        lastAction = "\(action.rawValue) \(entry.path)"
        Log.write("action.\(action.rawValue) name=\(entry.name)")
        let url = URL(fileURLWithPath: entry.path)
        switch action {
        case .paste:
            close(.paste)
            Paster.pasteFile(entry.path)
        case .open:
            close(.opened)
            NSWorkspace.shared.open(url)
        case .copyPath:
            close(.copied)
            let pb = NSPasteboard.general
            pb.clearContents()
            pb.setString(entry.path, forType: .string)
            Toast.show("パスをコピーしました: \(entry.path)")
        case .reveal:
            close(.opened)
            NSWorkspace.shared.activateFileViewerSelecting([url])
        case .quickLook:
            toggleQuickLook()
        }
    }

    // MARK: - Quick Look

    private func toggleQuickLook() {
        guard let ql = QLPreviewPanel.shared() else { return }
        if quickLooking {
            keepOpenUntil = Date().addingTimeInterval(0.6)
            ql.orderOut(nil)
            endQuickLook(restoreFocus: true)
            return
        }
        quickLooking = true
        // パネルより手前に出す
        ql.level = NSWindow.Level(rawValue: panel.level.rawValue + 1)
        ql.collectionBehavior.insert(.fullScreenAuxiliary)
        quickLookObserver = NotificationCenter.default.addObserver(forName: NSWindow.willCloseNotification, object: ql, queue: .main) { [weak self] _ in
            self?.endQuickLook(restoreFocus: true)
        }
        // Quick Lookのパネルは、アクティブでないアプリではキー入力を受けられない。そのまま出すと、キー入力が前面のアプリへ流れる。
        // 表示だけさせて、キー入力はFilyのパネルが受け続け、↑↓・⌘Y・Escを自分で処理する
        ql.orderFrontRegardless()
        ql.reloadData()
        panel.makeKey()
        focusField()
        Log.write("quicklook.shown visible=\(ql.isVisible ? 1 : 0) panel_key=\(panel.isKeyWindow ? 1 : 0)")
    }

    private func endQuickLook(restoreFocus: Bool) {
        guard quickLooking else { return }
        quickLooking = false
        if let o = quickLookObserver { NotificationCenter.default.removeObserver(o) }
        quickLookObserver = nil
        if QLPreviewPanel.sharedPreviewPanelExists(), let ql = QLPreviewPanel.shared(), ql.isVisible { ql.orderOut(nil) }
        Log.write("quicklook.closed")
        if restoreFocus, isOpen {
            keepOpenUntil = Date().addingTimeInterval(0.6)
            panel.makeKeyAndOrderFront(nil)
            focusField()
        }
    }

    func numberOfPreviewItems(in panel: QLPreviewPanel!) -> Int {
        model.current.map { $0.isPlace ? 0 : 1 } ?? 0
    }

    func previewPanel(_ panel: QLPreviewPanel!, previewItemAt index: Int) -> QLPreviewItem! {
        URL(fileURLWithPath: model.current?.path ?? "") as NSURL
    }

    /// Quick Lookがキー入力を受けている間のキー。⌘Yで閉じ、↑↓で選択を動かす
    func previewPanel(_ panel: QLPreviewPanel!, handle event: NSEvent!) -> Bool {
        guard event.type == .keyDown else { return false }
        let flags = event.modifierFlags.intersection([.command, .control, .option, .shift])
        switch Int(event.keyCode) {
        case kVK_ANSI_Y where flags == .command:
            toggleQuickLook()
            return true
        case kVK_DownArrow:
            model.moveVertical(1)
            panel.reloadData()
            return true
        case kVK_UpArrow:
            model.moveVertical(-1)
            panel.reloadData()
            return true
        default:
            return false
        }
    }

    // MARK: - 掴んで落とす

    private func startDrag(_ item: FileEntry, event: NSEvent) {
        guard isOpen, !dragging, !item.isPlace, let content = panel.contentView else { return }
        let dragItem = NSDraggingItem(pasteboardWriter: URL(fileURLWithPath: item.path) as NSURL)
        let icon = (IconStore.icon(for: item).copy() as? NSImage) ?? NSImage()
        icon.size = NSSize(width: 48, height: 48)
        let p = content.convert(event.locationInWindow, from: nil)
        dragItem.setDraggingFrame(NSRect(x: p.x - 24, y: p.y - 24, width: 48, height: 48), contents: icon)
        dragging = true
        lastDrag = ["state": "dragging", "name": item.name]
        Log.write("drag.started name=\(item.name)")
        content.beginDraggingSession(with: [dragItem], event: event, source: self)
        // 掴んでいる間は、パネルを画面から外す。下にあったウィンドウへ落とせるようにするため。
        // `alphaValue = 0`と`ignoresMouseEvents = true`で隠す方法は、ドラッグの終わりの知らせが来なくなるので使わない
        // （2026-12-15に確認。経緯はdocs/plansの初期実装のplanのログ）
        panel.orderOut(nil)
    }

    /// 落とし損ねたとき。同じ場所・同じ選択のまま戻す
    private func restoreAfterDrag() {
        panel.makeKeyAndOrderFront(nil)
        focusField()
    }

    /// 持ち出しはコピーに限る（Finderで同じボリュームへ落とすと、デフォルトでは移動になるため）
    func draggingSession(_ session: NSDraggingSession, sourceOperationMaskFor context: NSDraggingContext) -> NSDragOperation {
        .copy
    }

    func draggingSession(_ session: NSDraggingSession, endedAt screenPoint: NSPoint, operation: NSDragOperation) {
        dragging = false
        lastDrag = ["state": "ended", "operation": Int(operation.rawValue), "x": Int(screenPoint.x), "y": Int(screenPoint.y),
                    "name": lastDrag["name"] ?? ""]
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
    /// `--hide` / `--key down|up|left|right|escape` / `--action paste|open|copyPath|reveal|quickLook` / `--select <列>,<行>` / `--query <文字列>` / `--reload` / `--dump-index <txt>` / `--appearance light|dark|system` /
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
                switch k {
                case "down": model.moveVertical(1)
                case "up": model.moveVertical(-1)
                case "right": model.moveRight()
                case "left": model.moveLeft()
                case "escape": close(.escape)
                default: Log.write("hook.unknown_key \(k)")
                }
                next()
            case "--select":
                if let p = queue.first.flatMap({ Self.parsePoint($0) }) {
                    queue.removeFirst()
                    model.select(column: Int(p.x), row: Int(p.y))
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
            case "--query":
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
                    let yFromTop = PanelLayout.searchHeight + 1 + PanelLayout.panePadding + CGFloat(r) * PanelLayout.rowHeight + PanelLayout.rowHeight / 2
                    return [Int(x0 + paneWidth / 2), Int(primaryHeight - (f.maxY - yFromTop))]
                }
                paneInfo.append(["kind": "column", "column": c, "rowCenters": rows])
            case .preview(let e):
                paneInfo.append(["kind": "preview", "name": e.name, "hasThumbnail": model.thumbnails.image(for: e) != nil])
            case .empty:
                paneInfo.append(["kind": "empty"])
            }
        }
        let columns: [[String: Any]] = browser.columns.map { c in
            ["names": c.entries.map(\.name), "selection": c.selection ?? -1]
        }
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
            "accessibility": Permissions.hasAccessibility,
            "pasteboardFiles": (NSPasteboard.general.readObjects(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true]) as? [URL] ?? []).map(\.path),
            "pasteboardString": NSPasteboard.general.string(forType: .string) ?? "",
            "lastDrag": lastDrag,
            "query": model.query,
            "searching": model.isSearching,
            "results": model.results.prefix(30).map { HomePath.abbreviated($0.path, home: Env.home) },
            "resultTotal": model.resultTotal,
            "resultSelection": model.resultSelection,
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
