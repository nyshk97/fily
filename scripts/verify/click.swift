import AppKit
import CoreGraphics

// 使い方: click <x> <y> <そこにあるべきアプリ名> [cmd|shift]
// 座標は、左上が原点の画面座標（ポイント）。いちばん手前のウィンドウが指定のアプリでなければ、何もせずに終わる。
// drag.swiftは押している間に揺れを送るので、SwiftUIのタップ（検索欄を押す）はこちらで確認する
let a = CommandLine.arguments
guard a.count >= 4, let x = Double(a[1]), let y = Double(a[2]) else { print("usage"); exit(2) }
let p = CGPoint(x: x, y: y)

func topOwner(at p: CGPoint) -> String {
    let list = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID) as? [[String: Any]] ?? []
    for w in list {
        guard let b = w[kCGWindowBounds as String] as? [String: CGFloat] else { continue }
        let r = CGRect(x: b["X"] ?? 0, y: b["Y"] ?? 0, width: b["Width"] ?? 0, height: b["Height"] ?? 0)
        let owner = w[kCGWindowOwnerName as String] as? String ?? "?"
        if owner == "Dock" || owner == "Window Server" { continue }
        if r.contains(p) { return owner }
    }
    return "-"
}
let top = topOwner(at: p)
guard top == a[3] else { print("ABORT top=\(top) expected=\(a[3])"); exit(3) }

// 最後の引数がcmdかshiftなら、そのキーを押しながら押す（⌘クリック・⇧クリック）。
// キーは押して離す。マウスのイベントに修飾キーを付けるだけだと、システムの状態に押したままで残り、
// 次に送ったイベント（と、その画面で人が打つキー）にも付いてしまう（2026-12-17）
let modifier: (flags: CGEventFlags, key: CGKeyCode)? = a.count > 4 ? (a[4] == "cmd" ? (.maskCommand, 55) : a[4] == "shift" ? (.maskShift, 56) : nil) : nil
let flags = modifier?.flags ?? []
let src = CGEventSource(stateID: .hidSystemState)
func post(_ t: CGEventType) {
    let e = CGEvent(mouseEventSource: src, mouseType: t, mouseCursorPosition: p, mouseButton: .left)!
    e.flags = flags
    e.post(tap: .cghidEventTap)
}
func key(_ down: Bool) {
    guard let m = modifier else { return }
    let e = CGEvent(keyboardEventSource: src, virtualKey: m.key, keyDown: down)!
    e.flags = down ? m.flags : []
    e.post(tap: .cghidEventTap)
    usleep(50_000)
}
post(.mouseMoved); usleep(150_000)
key(true)
post(.leftMouseDown); usleep(80_000)
post(.leftMouseUp); usleep(100_000)
key(false)
usleep(200_000)
print("clicked")
