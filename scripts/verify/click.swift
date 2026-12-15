import AppKit
import CoreGraphics

// 使い方: click <x> <y> <そこにあるべきアプリ名>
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

let src = CGEventSource(stateID: .hidSystemState)
func post(_ t: CGEventType) {
    CGEvent(mouseEventSource: src, mouseType: t, mouseCursorPosition: p, mouseButton: .left)!.post(tap: .cghidEventTap)
}
post(.mouseMoved); usleep(150_000)
post(.leftMouseDown); usleep(80_000)
post(.leftMouseUp); usleep(300_000)
print("clicked")
