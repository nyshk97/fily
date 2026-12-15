import AppKit
import CoreGraphics

// 使い方: drag <x1> <y1> <x2> <y2> <開始点にあるべきアプリ名> [escape]
// 座標は、左上が原点の画面座標（ポイント）。開始点のいちばん手前のウィンドウが指定のアプリでなければ、何もせずに終わる。
// 最後の引数がescapeなら、離す前にEscを押してドラッグを取り消す
let a = CommandLine.arguments
guard a.count >= 6, let x1 = Double(a[1]), let y1 = Double(a[2]), let x2 = Double(a[3]), let y2 = Double(a[4]) else {
    print("usage"); exit(2)
}
let owner = a[5]
let cancel = a.count > 6 && a[6] == "escape"

func topOwner(at p: CGPoint) -> String {
    let list = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID) as? [[String: Any]] ?? []
    for w in list {
        guard let b = w[kCGWindowBounds as String] as? [String: CGFloat] else { continue }
        let r = CGRect(x: b["X"] ?? 0, y: b["Y"] ?? 0, width: b["Width"] ?? 0, height: b["Height"] ?? 0)
        // DockとWindow Serverは、画面全体に透明なウィンドウを重ねることがあるので、数えない
        let owner = w[kCGWindowOwnerName as String] as? String ?? "?"
        if owner == "Dock" || owner == "Window Server" { continue }
        if r.contains(p) { return owner }
    }
    return "-"
}
let start = CGPoint(x: x1, y: y1), end = CGPoint(x: x2, y: y2)
let top = topOwner(at: start)
guard top == owner else { print("ABORT top_at_start=\(top) expected=\(owner)"); exit(3) }

let src = CGEventSource(stateID: .hidSystemState)
func post(_ type: CGEventType, _ p: CGPoint) {
    let e = CGEvent(mouseEventSource: src, mouseType: type, mouseCursorPosition: p, mouseButton: .left)!
    e.post(tap: .cghidEventTap)
}
post(.mouseMoved, start); usleep(150_000)
post(.leftMouseDown, start); usleep(200_000)
let steps = 40
for i in 1...steps {
    let t = Double(i) / Double(steps)
    post(.leftMouseDragged, CGPoint(x: x1 + (x2 - x1) * t, y: y1 + (y2 - y1) * t)); usleep(25_000)
}
// 落とす先が受け入れを決めるまで、少し揺らして待つ
for d in [2.0, -2.0, 1.0, 0.0] { post(.leftMouseDragged, CGPoint(x: x2 + d, y: y2 + d)); usleep(150_000) }
print("top_at_end_before_up=\(topOwner(at: end))")
if cancel {
    let down = CGEvent(keyboardEventSource: src, virtualKey: 53, keyDown: true)!, up = CGEvent(keyboardEventSource: src, virtualKey: 53, keyDown: false)!
    down.post(tap: .cghidEventTap); usleep(50_000); up.post(tap: .cghidEventTap); usleep(300_000)
}
post(.leftMouseUp, end); usleep(300_000)
let loc = NSEvent.mouseLocation
print("done mouse=\(Int(loc.x)),\(Int(loc.y))")
