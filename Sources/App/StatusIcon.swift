import AppKit

/// メニューバーのアイコン。3つの列を並べた形のテンプレート画像（明暗はシステムが合わせる）
enum StatusIcon {
    static func make() -> NSImage {
        let image = NSImage(size: NSSize(width: 18, height: 18), flipped: false) { _ in
            let path = NSBezierPath()
            for x in [2.0, 7.0, 12.0] {
                path.appendRoundedRect(NSRect(x: x, y: 3.5, width: 4, height: 11), xRadius: 1.2, yRadius: 1.2)
            }
            NSColor.black.setFill()
            path.fill()
            return true
        }
        image.isTemplate = true
        image.accessibilityDescription = "Fily"
        return image
    }
}
