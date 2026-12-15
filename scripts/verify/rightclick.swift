import AppKit
import CoreGraphics

// 使い方: rightclick <x> <y> <その点にあるべきアプリ名>
// 座標は、左上が原点の画面座標（ポイント）。その点のいちばん手前のウィンドウが指定のアプリでなければ、何もせずに終わる
let a = CommandLine.arguments
guard a.count >= 4, let x = Double(a[1]), let y = Double(a[2]) else { print("usage"); exit(2) }
let p = CGPoint(x: x, y: y)
func topOwner(at p: CGPoint) -> String {
    let list = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID) as? [[String: Any]] ?? []
    for w in list {
        guard let b = w[kCGWindowBounds as String] as? [String: CGFloat] else { continue }
        // DockとWindow Serverは、画面全体に透明なウィンドウを重ねることがあるので、数えない
        let owner = w[kCGWindowOwnerName as String] as? String ?? "?"
        if owner == "Dock" || owner == "Window Server" { continue }
        if CGRect(x: b["X"] ?? 0, y: b["Y"] ?? 0, width: b["Width"] ?? 0, height: b["Height"] ?? 0).contains(p) {
            return owner
        }
    }
    return "-"
}
let top = topOwner(at: p)
guard top == a[3] else { print("ABORT top=\(top) expected=\(a[3])"); exit(3) }
let src = CGEventSource(stateID: .hidSystemState)
func post(_ type: CGEventType, _ button: CGMouseButton) {
    CGEvent(mouseEventSource: src, mouseType: type, mouseCursorPosition: p, mouseButton: button)!.post(tap: .cghidEventTap)
}
post(.mouseMoved, .left); usleep(150_000)
post(.rightMouseDown, .right); usleep(80_000)
post(.rightMouseUp, .right); usleep(300_000)
print("done")
