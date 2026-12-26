import Foundation

/// 名前とパスで絞り込むためのインデックス（メモリだけに持つ）。
///
/// パスはホームから見た形（`station/docs/a.md`）で持つ。探すためのバイト列は、NFCにそろえて小文字にしたUTF-8を
/// `\0` + パス の形でつないだもの。語に`\0`は入らないので、隣のパスをまたいで当たることはない。
/// 削除は印を付けるだけにして、たまったら詰め直す。操作はロックで守るので、作っている途中でも検索できる
final class FileIndex {
    struct Item: Equatable {
        let path: String
        let isDirectory: Bool
        let modified: TimeInterval
    }

    struct Result: Equatable {
        let items: [Item]
        /// 当たった件数（`items`は上から`limit`件まで）
        let total: Int
    }

    private let lock = NSLock()
    /// 探す用: `\0` + 正規化したパス の並び。最後に`\0`を1つ置く
    private var hay: [UInt8] = [0]
    /// 表示用: 元のパスのUTF-8をつないだもの
    private var raw: [UInt8] = []
    private var hayStart: [Int32] = []   // 各件の正規化したパスの開始位置（`\0`の次）
    private var hayName: [Int32] = []    // 各件の名前の開始位置（`hay`の中）
    private var rawStart: [Int32] = []
    private var rawLength: [Int32] = []
    private var modified: [Float64] = []
    private var flags: [UInt8] = []      // bit0: フォルダ、bit1: 削除した、bit2: 隠しファイルか、隠しフォルダの中
    private var deleted = 0

    var count: Int {
        lock.lock(); defer { lock.unlock() }
        return flags.count - deleted
    }

    // MARK: - 正規化

    /// NFCにそろえてから小文字にしたUTF-8
    static func normalize(_ s: String) -> [UInt8] {
        Array(s.precomposedStringWithCanonicalMapping.lowercased().utf8)
    }

    /// スペースで区切った語。空の語は捨てる。
    /// `/`を含む語（貼ったパスの一部）は、頭の`./`と末尾の行番号（`:12`）を外す
    static func tokens(_ query: String) -> [[UInt8]] {
        query.split(whereSeparator: { $0 == " " || $0 == "\u{3000}" }).map { part in
            guard part.count > 2, part.contains("/") else { return normalize(String(part)) }
            return normalize(PathQuery.droppingLineNumber(String(part.hasPrefix("./") ? part.dropFirst(2) : part)))
        }.filter { !$0.isEmpty }
    }

    /// ドットで始まる2文字以上の語（`.png`）は拡張子として扱い、名前の末尾にだけ当てる。フォルダには当てない。
    /// `/`を含む語（`.claude/skills`）は、パスの一部なので拡張子にしない
    static func isExtension(_ token: [UInt8]) -> Bool {
        token.count > 1 && token[0] == UInt8(ascii: ".") && !isPathToken(token)
    }

    /// `/`を含む語（`docs/a.md`）は、パスの一部。名前には`/`が入らないので、名前だけを見る絞り込みでは当たらない
    static func isPathToken(_ token: [UInt8]) -> Bool {
        token.count > 1 && token.contains(UInt8(ascii: "/"))
    }

    /// `/`だけの語は、フォルダだけを残す印。パスの区切りには当てない
    static func isFolderToken(_ token: [UInt8]) -> Bool {
        token == [UInt8(ascii: "/")]
    }

    // MARK: - 足す・消す

    func add(_ items: [Item]) {
        lock.lock(); defer { lock.unlock() }
        for item in items { appendLocked(item) }
    }

    private func appendLocked(_ item: Item) {
        let norm = Self.normalize(item.path)
        let start = hay.count
        hay.append(contentsOf: norm)
        hay.append(0)
        var nameAt = start
        if let slash = norm.lastIndex(of: UInt8(ascii: "/")) { nameAt = start + slash + 1 }
        let rawBytes = Array(item.path.utf8)
        hayStart.append(Int32(start))
        hayName.append(Int32(nameAt))
        rawStart.append(Int32(raw.count))
        rawLength.append(Int32(rawBytes.count))
        raw.append(contentsOf: rawBytes)
        modified.append(item.modified)
        flags.append((item.isDirectory ? 1 : 0) | (IndexRules.isHidden(item.path) ? 4 : 0))
    }

    /// 同じパスがあれば変更日時だけ書き換え、なければ足す
    func upsert(_ item: Item) {
        lock.lock(); defer { lock.unlock() }
        if let i = findExactLocked(Self.normalize(item.path)) {
            modified[i] = item.modified
        } else {
            appendLocked(item)
        }
    }

    /// そのパスと、その下にあるものをすべて消す。消した件数を返す
    @discardableResult
    func removeSubtree(_ path: String) -> Int {
        lock.lock(); defer { lock.unlock() }
        let norm = Self.normalize(path)
        var removed = 0
        if let i = findExactLocked(norm) {
            flags[i] |= 2
            removed += 1
        }
        // `\0` + パス + `/` で始まるものが、その下にあるもの
        let needle: [UInt8] = [0] + norm + [UInt8(ascii: "/")]
        var from = 0
        while let pos = Self.find(needle, in: hay, from: from) {
            let i = indexLocked(ofHayPosition: pos + 1)
            if flags[i] & 2 == 0 {
                flags[i] |= 2
                removed += 1
            }
            from = pos + 1
        }
        deleted += removed
        compactIfNeededLocked()
        return removed
    }

    private func findExactLocked(_ norm: [UInt8]) -> Int? {
        let needle: [UInt8] = [0] + norm + [0]
        var from = 0
        while let pos = Self.find(needle, in: hay, from: from) {
            let i = indexLocked(ofHayPosition: pos + 1)
            if flags[i] & 2 == 0 { return i }
            from = pos + 1
        }
        return nil
    }

    /// `hay`の位置が、何件目の中にあるか
    private func indexLocked(ofHayPosition pos: Int) -> Int {
        var lo = 0, hi = hayStart.count - 1
        while lo < hi {
            let mid = (lo + hi + 1) / 2
            if Int(hayStart[mid]) <= pos { lo = mid } else { hi = mid - 1 }
        }
        return lo
    }

    private func compactIfNeededLocked() {
        guard deleted > 10_000, deleted * 5 > flags.count else { return }
        let keep = (0..<flags.count).filter { flags[$0] & 2 == 0 }.map(itemLocked)
        hay = [0]; raw = []
        hayStart = []; hayName = []; rawStart = []; rawLength = []; modified = []; flags = []
        deleted = 0
        for item in keep { appendLocked(item) }
    }

    private func itemLocked(_ i: Int) -> Item {
        let s = Int(rawStart[i]), n = Int(rawLength[i])
        return Item(path: String(decoding: raw[s..<(s + n)], as: UTF8.self), isDirectory: flags[i] & 1 != 0, modified: modified[i])
    }

    /// 入っているパスをすべて返す（確認用）
    func allPaths() -> [String] {
        lock.lock(); defer { lock.unlock() }
        return (0..<flags.count).filter { flags[$0] & 2 == 0 }.map { itemLocked($0).path }
    }

    // MARK: - 探す

    /// すべての語を含むものを返す。すべての語が名前に含まれるものが先で、その中では変更日時の新しい順。
    /// 隠しファイルと、隠しフォルダの中のものは、名前に含まれていても、ほかのすべての後ろに並べる。
    /// `/`だけの語があれば、フォルダだけを返す。
    /// `folder`（ホームから見たパス）を渡すと、そのフォルダの下にあるものだけを返し、語はフォルダより下の部分にだけ当てる。
    /// `isCancelled`がtrueを返したら、途中でやめてnilを返す
    func search(_ query: String, under folder: String? = nil, limit: Int = 200, isCancelled: () -> Bool = { false }) -> Result? {
        let all = Self.tokens(query)
        guard !all.isEmpty else { return Result(items: [], total: 0) }
        let foldersOnly = all.contains(where: Self.isFolderToken)
        let toks = all.filter { !Self.isFolderToken($0) }
        if toks.isEmpty { return folders(under: folder, limit: limit) }
        // いちばん長い語がいちばん当たりにくいので、それで全体を探し、残りの語は当たった件の中だけで確認する
        let order = toks.sorted { $0.count > $1.count }
        let first = order[0], rest = Array(order.dropFirst())
        let firstIsExtension = Self.isExtension(first)
        let scope: [UInt8] = folder.map { $0.isEmpty ? [] : Self.normalize($0) + [UInt8(ascii: "/")] } ?? []

        lock.lock(); defer { lock.unlock() }
        var top = TopK(limit: limit)
        var total = 0
        let n = hayStart.count
        guard n > 0 else { return Result(items: [], total: 0) }
        var cancelled = false
        hay.withUnsafeBufferPointer { h in
            hayStart.withUnsafeBufferPointer { starts in
                let base = h.baseAddress!, hayCount = h.count
                func find(_ needle: [UInt8], _ from: Int, _ to: Int) -> Int? {
                    guard to - from >= needle.count else { return nil }
                    return needle.withUnsafeBufferPointer { nb in
                        memmem(base + from, to - from, nb.baseAddress!, nb.count).map { base.distance(to: $0.assumingMemoryBound(to: UInt8.self)) }
                    }
                }
                var from = 0
                var i = 0 // 当たった位置は前へ進むだけなので、何件目かも前から順に進める
                var checked = 0
                while let pos = find(first, from, hayCount) {
                    // 近ければ順に進め、遠ければ二分探索で飛ぶ
                    var steps = 0
                    while i + 1 < n, Int(starts[i + 1]) <= pos, steps < 8 { i += 1; steps += 1 }
                    if i + 1 < n, Int(starts[i + 1]) <= pos {
                        var lo = i, hi = n - 1
                        while lo < hi {
                            let mid = (lo + hi + 1) / 2
                            if Int(starts[mid]) <= pos { lo = mid } else { hi = mid - 1 }
                        }
                        i = lo
                    }
                    let start = Int(starts[i])
                    let end = i + 1 < n ? Int(starts[i + 1]) - 1 : hayCount - 1 // この件の終わり（`\0`の位置）
                    from = end + 1
                    checked += 1
                    if checked & 0x3FFF == 0, isCancelled() { cancelled = true; break }
                    guard flags[i] & 2 == 0 else { continue }
                    // 範囲のフォルダの下にあるものだけ。語は、範囲のフォルダより下の部分に当てる
                    var below = start
                    if !scope.isEmpty {
                        guard end - start > scope.count else { continue }
                        var inside = true
                        for k in 0..<scope.count where h[start + k] != scope[k] {
                            inside = false
                            break
                        }
                        guard inside else { continue }
                        below = start + scope.count
                    }
                    let isDirectory = flags[i] & 1 != 0
                    if foldersOnly, !isDirectory { continue }
                    func hasSuffix(_ t: [UInt8]) -> Bool {
                        guard !isDirectory, end - below >= t.count else { return false }
                        for k in 0..<t.count where h[end - t.count + k] != t[k] { return false }
                        return true
                    }
                    if firstIsExtension {
                        guard hasSuffix(first) else { continue }
                    } else if pos < below {
                        guard find(first, below, end) != nil else { continue }
                    }
                    var all = true
                    for t in rest where Self.isExtension(t) ? !hasSuffix(t) : find(t, below, end) == nil {
                        all = false
                        break
                    }
                    guard all else { continue }
                    // 拡張子の語は、名前に含まれるものとして数える
                    let nameAt = Int(hayName[i])
                    var inName = firstIsExtension || pos >= nameAt || find(first, nameAt, end) != nil
                    if inName {
                        for t in rest where !Self.isExtension(t) && find(t, nameAt, end) == nil {
                            inName = false
                            break
                        }
                    }
                    total += 1
                    top.insert(index: Int32(i), rank: (inName ? 0 : 1) + (flags[i] & 4 != 0 ? 2 : 0), modified: modified[i])
                }
            }
        }
        if cancelled { return nil }
        return Result(items: top.sorted().map { itemLocked(Int($0)) }, total: total)
    }

    /// `folder`（ホームから見たパス）の下に、孫より下のもの（`folder/a/b`）があるか。
    /// なければ、フォルダより下を探しても直下と変わらない
    func hasNested(under folder: String) -> Bool {
        let norm = Self.normalize(folder)
        guard !norm.isEmpty else { return false }
        lock.lock(); defer { lock.unlock() }
        let slash = UInt8(ascii: "/")
        // `\0` + パス + `/` で始まるものが、その下にあるもの
        let needle: [UInt8] = [0] + norm + [slash]
        var from = 0
        while let pos = Self.find(needle, in: hay, from: from) {
            let i = indexLocked(ofHayPosition: pos + 1)
            let end = i + 1 < hayStart.count ? Int(hayStart[i + 1]) - 1 : hay.count - 1
            if flags[i] & 2 == 0, hay[(pos + needle.count)..<end].contains(slash) { return true }
            from = end
        }
        return false
    }

    /// `/`だけで探したとき。フォルダをすべて、変更日時の新しい順に返す（隠しフォルダは後ろ）
    private func folders(under folder: String?, limit: Int) -> Result {
        let scope: [UInt8] = folder.map { $0.isEmpty ? [] : Self.normalize($0) + [UInt8(ascii: "/")] } ?? []
        lock.lock(); defer { lock.unlock() }
        var top = TopK(limit: limit)
        var total = 0
        let n = hayStart.count
        hay.withUnsafeBufferPointer { h in
            for i in 0..<n where flags[i] & 3 == 1 { // フォルダで、消していないもの
                if !scope.isEmpty {
                    let start = Int(hayStart[i])
                    let end = i + 1 < n ? Int(hayStart[i + 1]) - 1 : h.count - 1
                    guard end - start > scope.count else { continue }
                    var inside = true
                    for k in 0..<scope.count where h[start + k] != scope[k] {
                        inside = false
                        break
                    }
                    guard inside else { continue }
                }
                total += 1
                top.insert(index: Int32(i), rank: flags[i] & 4 != 0 ? 1 : 0, modified: modified[i])
            }
        }
        return Result(items: top.sorted().map { itemLocked(Int($0)) }, total: total)
    }

    /// `needle`が`hay[from..<to]`の中で最初に現れる位置
    private static func find(_ needle: [UInt8], in hay: [UInt8], from: Int, to: Int? = nil) -> Int? {
        let end = to ?? hay.count
        guard !needle.isEmpty, from >= 0, end - from >= needle.count else { return nil }
        return hay.withUnsafeBytes { h in
            needle.withUnsafeBytes { n in
                guard let p = memmem(h.baseAddress! + from, end - from, n.baseAddress!, needle.count) else { return nil }
                return h.baseAddress!.distance(to: p)
            }
        }
    }

    /// 上から`limit`件だけを持つ入れ物。全部を並べ替えずに済ませる
    private struct TopK {
        struct Entry {
            let index: Int32
            let rank: UInt8
            let modified: Float64
            /// 並び順で前に来るか
            func before(_ o: Entry) -> Bool {
                if rank != o.rank { return rank < o.rank }
                if modified != o.modified { return modified > o.modified }
                return index < o.index
            }
        }

        let limit: Int
        /// いちばん後ろに来るものを先頭に置くヒープ
        private var heap: [Entry] = []

        init(limit: Int) { self.limit = limit }

        mutating func insert(index: Int32, rank: UInt8, modified: Float64) {
            let e = Entry(index: index, rank: rank, modified: modified)
            if heap.count < limit {
                heap.append(e)
                var i = heap.count - 1
                while i > 0 {
                    let parent = (i - 1) / 2
                    guard heap[parent].before(heap[i]) else { break }
                    heap.swapAt(parent, i)
                    i = parent
                }
            } else if let worst = heap.first, e.before(worst) {
                heap[0] = e
                var i = 0
                while true {
                    let l = i * 2 + 1, r = l + 1
                    var last = i
                    if l < heap.count, heap[last].before(heap[l]) { last = l }
                    if r < heap.count, heap[last].before(heap[r]) { last = r }
                    guard last != i else { break }
                    heap.swapAt(last, i)
                    i = last
                }
            }
        }

        func sorted() -> [Int32] {
            heap.sorted { $0.before($1) }.map(\.index)
        }
    }
}

/// インデックスに入れないもののルール（純粋関数）。パスは、ホームから見た形
enum IndexRules {
    /// この名前のフォルダは、どこにあっても中に入らない
    static let excludedFolderNames: Set<String> = [
        "node_modules", ".git", "build", "dist", "DerivedData", "Pods", ".build", ".next", "__pycache__", ".venv", "venv", "target",
        ".Trash", ".cache", ".wrangler",
    ]

    /// 隠しファイルのうち、macOSが勝手に作るもの
    static let excludedFileNames: Set<String> = [".DS_Store", ".localized"]

    /// `.claude/worktrees`の中は、リポジトリの複製なので入らない
    private static func isWorktrees(_ parent: Substring, _ name: Substring) -> Bool { parent == ".claude" && name == "worktrees" }

    /// 隠しファイルか、隠しフォルダの中のものか
    static func isHidden(_ path: String) -> Bool { path.hasPrefix(".") || path.contains("/.") }

    /// ホームの直下で、この名前のものは中に入らない
    static let excludedAtTop: Set<String> = ["Library", "OrbStack", ".Trash"]

    /// `~/Library`の中で、これだけは対象にする（Capitのキャッシュと、iCloud Drive）
    static let includedUnderLibrary = ["Library/Caches/capit", iCloudDrive]

    /// iCloud Driveの実体（ホームから見たパス）
    static let iCloudDrive = "Library/Mobile Documents/com~apple~CloudDocs"

    /// このパスのものを入れるか。途中のフォルダが除外の対象なら入れない。
    /// 隠しファイルと隠しフォルダの中は入れるが、ホームの直下（`~/.npm`・`~/.local`など。ほとんどがキャッシュとログ）と、
    /// `~/Library`の中で対象にする場所では入れない
    static func isIncluded(_ path: String) -> Bool {
        let parts = path.split(separator: "/", omittingEmptySubsequences: true)
        guard let top = parts.first else { return false }
        var rest = parts[...]
        var allowsHidden = true
        if let root = includedUnderLibrary.first(where: { path == $0 || path.hasPrefix($0 + "/") }) {
            // `~/Library`の中で対象にする場所は、その下にだけルールを当てる
            rest = parts.dropFirst(root.split(separator: "/").count)
            allowsHidden = false
        } else if excludedAtTop.contains(String(top)) || top.hasPrefix(".") {
            return false
        }
        // 最後の1つは、名前の除外を当てない（`build`という名前のファイルは入れる）。隠しファイル（`.git`など）には当てる
        var parent: Substring = ""
        for (i, part) in rest.enumerated() {
            let isLast = i == rest.count - 1
            if part.hasPrefix(".") {
                guard allowsHidden, !excludedFolderNames.contains(String(part)), !excludedFileNames.contains(String(part)) else { return false }
            } else if !isLast, excludedFolderNames.contains(String(part)) || isWorktrees(parent, part) {
                return false
            }
            parent = part
        }
        return true
    }

    /// 歩いている途中で、このフォルダの中に入るか。`path`はそのフォルダのパス
    static func shouldDescend(_ path: String) -> Bool {
        guard isIncluded(path) else { return false }
        let last = path.split(separator: "/").suffix(2)
        if last.count == 2, isWorktrees(last.first!, last.last!) { return false }
        return !excludedFolderNames.contains((path as NSString).lastPathComponent)
    }
}
