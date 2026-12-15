import AppKit
import SwiftUI

/// 行のアイコン（docs/mocks/file-icons.htmlの「B」）。塗りのSF Symbolsに種類の色を付ける。
/// フォルダとアプリは、システムのアイコンのまま
struct KindIcon: View {
    let entry: FileEntry
    /// 16（行）か48（プレビューのサムネイルがないとき）
    var side: CGFloat = 16
    /// 青い行の上では、左の場所のアイコンと同じく白にする
    var onAccent = false

    var body: some View {
        let kind = FileKind.of(entry)
        if let symbol = kind.symbol {
            Image(systemName: symbol)
                .symbolRenderingMode(.monochrome)
                // 行は11.5pt、プレビューは28pt（モックと同じ）
                .font(.system(size: side >= 48 ? 28 : 11.5))
                .foregroundStyle(onAccent ? Color.white : kind.color)
                .frame(width: side, height: side)
        } else {
            Image(nsImage: IconStore.icon(for: entry)).resizable().frame(width: side, height: side)
        }
    }
}

extension FileKind {
    /// 種類の色。ライトとダークで濃さを変える（モックの`--g-*`）
    var color: Color { Color(nsColor: Self.colors[self] ?? .secondaryLabelColor) }

    private static let colors: [FileKind: NSColor] = [
        .pdf: dynamic(0xD8343A, 0xFF6166),
        .image: dynamic(0x0C968A, 0x34C7B6),
        .video: dynamic(0x8448C2, 0xB98AF0),
        .audio: dynamic(0xCC3A8E, 0xF46CBD),
        .sheet: dynamic(0x26903F, 0x4CC96A),
        .doc: dynamic(0x2A66D6, 0x6B9CFF),
        .slide: dynamic(0xDC700A, 0xFFA04A),
        .archive: dynamic(0x8F7046, 0xC9A77A),
        .disk: dynamic(0x67676F, 0xA2A2AA),
        .code: dynamic(0x5552C8, 0x9191FF),
        .config: dynamic(0x67676F, 0xA2A2AA),
        .text: dynamic(0x75757D, 0xB4B4BC),
        .other: dynamic(0x8A8A90, 0xA8A8AE),
    ]

    private static func dynamic(_ light: UInt32, _ dark: UInt32) -> NSColor {
        NSColor(name: nil) { appearance in
            rgb(appearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua ? dark : light)
        }
    }

    private static func rgb(_ hex: UInt32) -> NSColor {
        NSColor(srgbRed: CGFloat(hex >> 16 & 0xFF) / 255, green: CGFloat(hex >> 8 & 0xFF) / 255, blue: CGFloat(hex & 0xFF) / 255, alpha: 1)
    }
}
