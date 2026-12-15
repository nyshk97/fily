import Foundation

/// キーの案内に出す、Enterの文言（純粋な値）。Enterは、パネルを開いたときに前面にあったアプリへ⌘Vを送る。
/// Filyは前面のアプリを切り替えないので、パネルを開いている間、ペーストする先は変わらない
enum PasteHint: Equatable {
    /// 前面のアプリにペーストする。`app`がnilのとき（前面のアプリが分からない・Fily自身）は「ペースト」だけを出す
    case paste(app: String?)
    /// アクセシビリティの許可がないので、ペーストボードに書くだけ
    case copy

    /// これより長いアプリの名前は、中央を省略する
    static let maxNameLength = 20

    static func of(frontName: String?, frontIsSelf: Bool, canPaste: Bool) -> PasteHint {
        guard canPaste else { return .copy }
        guard let name = frontName?.trimmingCharacters(in: .whitespaces), !name.isEmpty, !frontIsSelf else { return .paste(app: nil) }
        return .paste(app: name.middleTruncated(max: maxNameLength))
    }

    /// アプリの名前のあとに続ける語
    static let pasteSuffix = "にペースト"

    /// 案内の文言をつなげたもの（検証フックの`--dump`に出す）
    var text: String {
        switch self {
        case .paste(let app?): return app + Self.pasteSuffix
        case .paste(nil): return "ペースト"
        case .copy: return "コピー"
        }
    }
}

extension String {
    /// `max`文字を超えるときは、中央を「…」で省略する（文字は書記素で数える）
    func middleTruncated(max: Int) -> String {
        guard count > max else { return self }
        let half = (max - 1) / 2
        return String(prefix(half)) + "…" + String(suffix(half))
    }
}
