import Foundation

extension String {
    /// `max`文字を超えるときは、中央を「…」で省略する（文字は書記素で数える）。検索の範囲のチップで使う
    func middleTruncated(max: Int) -> String {
        guard count > max else { return self }
        let half = (max - 1) / 2
        return String(prefix(half)) + "…" + String(suffix(half))
    }
}
