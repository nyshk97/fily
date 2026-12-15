import CoreGraphics

/// ホットキーで開いたときに、パネルをカーソルの近くに置く（純粋関数）。
/// 座標は AppKit の画面座標（原点が左下、y が上向き）
enum PanelPlacement {
    /// カーソル（`anchor`）の右下に、パネルの左上の角を置く。
    /// 下に入らなければカーソルの上に出し、右に入らなければ左へずらす。`visible` から `margin` 内側にははみ出さない。
    /// 上にも下にも入らない高さのときは、検索欄のある上端を画面内に残す
    static func frame(size: CGSize, anchor: CGPoint, visible: CGRect,
                      gap: CGFloat = 6, margin: CGFloat = 8) -> CGRect {
        let area = visible.insetBy(dx: margin, dy: margin)

        var x = anchor.x
        x = min(x, area.maxX - size.width)
        x = max(x, area.minX)

        let below = anchor.y - gap - size.height
        let above = anchor.y + gap
        var y: CGFloat
        if below >= area.minY {
            y = below
        } else if above + size.height <= area.maxY {
            y = above
        } else {
            y = below
        }
        y = max(y, area.minY)
        y = min(y, area.maxY - size.height)
        return CGRect(x: x.rounded(), y: y.rounded(), width: size.width, height: size.height)
    }
}
