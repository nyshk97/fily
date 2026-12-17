import AppKit

// 使い方: droptarget <x> <y> <幅> <高さ> [待つ秒数]
// 座標は、左上が原点の画面座標（ポイント）。その位置に、ファイルを落とせるだけのウィンドウを出す。
// 落ちたファイルのパスを1行に1つ出して終わる。待つ秒数（デフォルトは30）の間に何も落ちなければ、`TIMEOUT`と出して終わる。
// Finderを落とす先にすると、カラム表示ではどのフォルダに落ちたかが分かりにくく、ファイルもコピーされるので、こちらを使う
let a = CommandLine.arguments
guard a.count >= 5, let x = Double(a[1]), let y = Double(a[2]), let w = Double(a[3]), let h = Double(a[4]) else {
    print("usage"); exit(2)
}
let wait = a.count > 5 ? Double(a[5]) ?? 30 : 30

final class DropView: NSView {
    override init(frame: NSRect) {
        super.init(frame: frame)
        registerForDraggedTypes([.fileURL])
        wantsLayer = true
        layer?.backgroundColor = NSColor.systemTeal.withAlphaComponent(0.3).cgColor
    }
    required init?(coder: NSCoder) { fatalError() }

    override func draggingEntered(_ sender: NSDraggingInfo) -> NSDragOperation { .copy }
    override func draggingUpdated(_ sender: NSDraggingInfo) -> NSDragOperation { .copy }

    override func performDragOperation(_ sender: NSDraggingInfo) -> Bool {
        let urls = sender.draggingPasteboard.readObjects(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true]) as? [URL] ?? []
        print("DROPPED count=\(urls.count)")
        for u in urls { print(u.path) }
        fflush(stdout)
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) { exit(0) }
        return true
    }
}

let app = NSApplication.shared
app.setActivationPolicy(.accessory)
let primaryHeight = NSScreen.screens.first?.frame.height ?? 0
let window = NSWindow(contentRect: NSRect(x: x, y: primaryHeight - y - h, width: w, height: h),
                      styleMask: [.borderless], backing: .buffered, defer: false)
window.contentView = DropView(frame: NSRect(x: 0, y: 0, width: w, height: h))
window.level = .normal
window.orderFrontRegardless()
print("READY")
fflush(stdout)
DispatchQueue.main.asyncAfter(deadline: .now() + wait) {
    print("TIMEOUT")
    exit(1)
}
app.run()
