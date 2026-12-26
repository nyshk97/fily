import Foundation

/// 検索欄に入れたパスの読み取り（純粋関数）。`/`・`~/`・`file://`で始まる語は、検索せずに、そのパスにあるものを直接出す。
/// 実際にあるかどうかは、呼ぶ側が`candidates`の順に確認する
enum PathQuery {
    /// 語が指すパスの候補（絶対パス）。先頭から順に、最初に見つかったものを使う。パスでなければ空。
    /// 名前に`:12`や`\`が入ったファイルもあり得るので、入れたとおりのものを先にして、行番号とエスケープを外したものを後にする
    static func candidates(_ query: String, home: String) -> [String] {
        let raw = absolute(query, home: home)
        guard let raw else { return [] }
        var out: [String] = []
        for path in [raw, droppingLineNumber(raw), unescaped(raw), droppingLineNumber(unescaped(raw))] {
            // `/`そのものは、フォルダだけに絞る語なので候補にしない
            guard let p = standardized(path), !out.contains(p) else { continue }
            out.append(p)
        }
        return out
    }

    /// インデックスで探すときの語。インデックスはホームから見たパスで持っているので、頭のホームの部分を外す
    static func indexQuery(_ query: String, home: String) -> String {
        guard let path = absolute(query, home: home), path.hasPrefix(home + "/") else { return query }
        return droppingLineNumber(String(path.dropFirst(home.count + 1)))
    }

    /// 末尾の行番号（`:12`・`:12:5`）を外す
    static func droppingLineNumber(_ s: String) -> String {
        s.replacingOccurrences(of: #"(:\d+){1,2}$"#, with: "", options: .regularExpression)
    }

    /// 前後の空白と引用符を外し、`~`と`file://`を絶対パスに直す。パスでなければnil
    private static func absolute(_ query: String, home: String) -> String? {
        var s = query.trimmingCharacters(in: .whitespacesAndNewlines)
        for quote in ["\"", "'", "`"] where s.count > 2 && s.hasPrefix(quote) && s.hasSuffix(quote) {
            s = String(s.dropFirst().dropLast())
            break
        }
        if s.hasPrefix("file://") {
            s = String(s.dropFirst("file://".count))
            if s.hasPrefix("localhost/") { s = String(s.dropFirst("localhost".count)) }
            s = s.removingPercentEncoding ?? s
        } else if s.hasPrefix("~/") {
            s = home + s.dropFirst()
        }
        // `/ png`は、フォルダだけに絞る語と名前
        guard s.hasPrefix("/"), !s.hasPrefix("/ "), !s.hasPrefix("/\u{3000}") else { return nil }
        return s
    }

    /// シェルのエスケープ（`My\ File`）を外す
    private static func unescaped(_ s: String) -> String {
        s.replacingOccurrences(of: #"\\(.)"#, with: "$1", options: .regularExpression)
    }

    /// 余分な`/`と、`.`・`..`をなくす。`/`だけになるならnil
    private static func standardized(_ path: String) -> String? {
        var parts: [Substring] = []
        for part in path.split(separator: "/") where part != "." {
            if part == ".." { _ = parts.popLast() } else { parts.append(part) }
        }
        return parts.isEmpty ? nil : "/" + parts.joined(separator: "/")
    }
}

/// 検索結果の行で、語に色を付ける場所（純粋関数）。行は、名前と場所を別々に出す
enum PathHighlight {
    /// `docs/a.md`のように、場所と名前にまたがって当たった語は、最後の`/`で分けて、それぞれに色を付ける
    static func split(_ tokens: [String], folder: String) -> (name: [String], folder: [String]) {
        var name: [String] = [], inFolder: [String] = []
        let folder = folder.precomposedStringWithCanonicalMapping
        for t in tokens {
            guard let slash = t.lastIndex(of: "/"), folder.range(of: t, options: .caseInsensitive) == nil else {
                if !t.contains("/") { name.append(t) }
                inFolder.append(t)
                continue
            }
            name.append(String(t[t.index(after: slash)...]))
            inFolder.append(String(t[..<slash]))
        }
        return (name, inFolder)
    }
}
