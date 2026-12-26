import Foundation

/// ホームを歩いてインデックスを作り、FSEventsで更新する
final class HomeIndex {
    /// 歩く場所。`real`は実際のパス、`prefix`はホームから見たパス（ホームそのものは空）
    private struct Root {
        let real: String
        let prefix: String
    }

    let index = FileIndex()
    private let home: String
    private let queue = DispatchQueue(label: "fily.index", qos: .utility)
    private var roots: [Root] = []
    private var watcher: DirectoryWatcher?
    private let stateLock = NSLock()
    private var building = true
    private var buildMillis = 0

    /// 作っている途中か
    var isBuilding: Bool { stateLock.lock(); defer { stateLock.unlock() }; return building }
    var lastBuildMillis: Int { stateLock.lock(); defer { stateLock.unlock() }; return buildMillis }

    init(home: String) {
        self.home = URL(fileURLWithPath: home).resolvingSymlinksInPath().path
    }

    func start() {
        queue.async { [weak self] in
            self?.build()
            self?.watch()
        }
    }

    // MARK: - 作る

    private func build() {
        let t0 = Date()
        roots = findRoots()
        for root in roots { walk(real: root.real, prefix: root.prefix, includeSelf: !root.prefix.isEmpty && !IndexRules.includedUnderLibrary.contains(root.prefix)) }
        let ms = Int(Date().timeIntervalSince(t0) * 1000)
        stateLock.lock(); building = false; buildMillis = ms; stateLock.unlock()
        Log.write("index.built count=\(index.count) ms=\(ms) roots=\(roots.map { $0.prefix.isEmpty ? "~" : $0.prefix })")
    }

    /// ホームと、ホームの直下のシンボリックリンクの先と、`~/Library`の中で対象にするもの（Capitのキャッシュ・iCloud Drive）。
    /// リンク先がないものは飛ばし、実体のパスが同じフォルダは1回だけ歩く
    private func findRoots() -> [Root] {
        var out = [Root(real: home, prefix: "")]
        var seen: Set<String> = [home]
        let fm = FileManager.default
        let top = (try? fm.contentsOfDirectory(at: URL(fileURLWithPath: home, isDirectory: true),
                                               includingPropertiesForKeys: [.isSymbolicLinkKey], options: [.skipsHiddenFiles])) ?? []
        for url in top.sorted(by: { $0.lastPathComponent < $1.lastPathComponent }) {
            guard (try? url.resourceValues(forKeys: [.isSymbolicLinkKey]).isSymbolicLink) == true else { continue }
            let name = url.lastPathComponent
            guard IndexRules.isIncluded(name) else { continue }
            let target = url.resolvingSymlinksInPath().path
            var isDir: ObjCBool = false
            guard fm.fileExists(atPath: target, isDirectory: &isDir), isDir.boolValue, !seen.contains(target) else { continue }
            // リンク先がホームの中の、もともと歩く場所なら、そちらで入るので足さない
            if target.hasPrefix(home + "/"), IndexRules.shouldDescend(String(target.dropFirst(home.count + 1))) { continue }
            seen.insert(target)
            out.append(Root(real: target, prefix: name))
        }
        for prefix in IndexRules.includedUnderLibrary {
            let path = (home as NSString).appendingPathComponent(prefix)
            var isDir: ObjCBool = false
            guard fm.fileExists(atPath: path, isDirectory: &isDir), isDir.boolValue else { continue }
            out.append(Root(real: URL(fileURLWithPath: path).resolvingSymlinksInPath().path, prefix: prefix))
        }
        return out
    }

    private static let keys: [URLResourceKey] = [.isDirectoryKey, .isPackageKey, .isSymbolicLinkKey, .isHiddenKey, .contentModificationDateKey]

    /// `real`の下を歩いて足す。ホームから見たパスは`prefix` + 相対パス
    private func walk(real: String, prefix: String, includeSelf: Bool) {
        var batch: [FileIndex.Item] = []
        batch.reserveCapacity(2048)
        if includeSelf {
            let m = (try? URL(fileURLWithPath: real).resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate) ?? .distantPast
            batch.append(FileIndex.Item(path: prefix, isDirectory: true, modified: m.timeIntervalSince1970))
        }
        let base = URL(fileURLWithPath: real, isDirectory: true)
        guard let en = FileManager.default.enumerator(at: base, includingPropertiesForKeys: Self.keys,
                                                      options: [.skipsPackageDescendants], errorHandler: { _, _ in true }) else { return }
        let drop = real.count + 1
        // 1件ごとにURLと属性の一時オブジェクトができる。まとめて解放しないと、歩き終わるまでメモリに残る
        var done = false
        while !done {
            autoreleasepool {
                for _ in 0..<512 {
                    guard let url = en.nextObject() as? URL else {
                        done = true
                        return
                    }
                    let path = url.path
                    guard path.count > drop else { continue }
                    let relative = String(path.dropFirst(drop))
                    let rel = prefix.isEmpty ? relative : prefix + "/" + relative
                    guard let v = try? url.resourceValues(forKeys: Set(Self.keys)) else { continue }
                    let isLink = v.isSymbolicLink == true
                    // 名前がドットで始まらないのに隠してあるもの（`~/Library`や、フォルダのアイコンのファイル）は入れない
                    if v.isHidden == true, !url.lastPathComponent.hasPrefix(".") {
                        if v.isDirectory == true, !isLink { en.skipDescendants() }
                        continue
                    }
                    // ホームの直下のリンクは、歩く場所として別に入れている
                    if isLink, prefix.isEmpty, !relative.contains("/") { continue }
                    var isDir = (v.isDirectory ?? false) && !(v.isPackage ?? false)
                    if isLink {
                        var d: ObjCBool = false
                        guard FileManager.default.fileExists(atPath: path, isDirectory: &d) else { continue } // リンク先がない
                        isDir = d.boolValue
                    } else if isDir, !IndexRules.shouldDescend(rel) {
                        en.skipDescendants()
                    }
                    guard IndexRules.isIncluded(rel) else { continue }
                    batch.append(FileIndex.Item(path: rel, isDirectory: isDir, modified: (v.contentModificationDate ?? .distantPast).timeIntervalSince1970))
                }
            }
            if batch.count >= 2048 {
                index.add(batch)
                batch.removeAll(keepingCapacity: true)
            }
        }
        index.add(batch)
    }

    // MARK: - 更新

    private func watch() {
        // ホームの中に実体があるもの（Dropbox・iCloud Drive・Capitのキャッシュ）は、ホームの監視で受ける
        let paths = roots.map(\.real).filter { $0 == home || !$0.hasPrefix(home + "/") }
        watcher = DirectoryWatcher(paths: paths, latency: 1.0, fileEvents: true, queue: queue) { [weak self] events in
            self?.apply(events)
        }
        Log.write("index.watching \(paths.count)")
    }

    /// 実体のパスを、ホームから見たパスに直す。いちばん長く一致する場所を使う
    private func relativePath(forReal path: String) -> String? {
        var best: Root?
        for root in roots where path == root.real || path.hasPrefix(root.real + "/") {
            if best == nil || root.real.count > best!.real.count { best = root }
        }
        guard let root = best else { return nil }
        let rest = path == root.real ? "" : String(path.dropFirst(root.real.count + 1))
        if root.prefix.isEmpty { return rest }
        return rest.isEmpty ? root.prefix : root.prefix + "/" + rest
    }

    private func apply(_ events: [DirectoryWatcher.Event]) {
        let lost = UInt32(kFSEventStreamEventFlagMustScanSubDirs | kFSEventStreamEventFlagUserDropped | kFSEventStreamEventFlagKernelDropped)
        var changed = 0
        for (path, flags) in events {
            guard let rel = relativePath(forReal: path) else { continue }
            if rel.isEmpty {
                // ホームそのものについての知らせ。見逃しがあったときだけ、全体を作り直す
                if flags & lost != 0 { rebuild() }
                continue
            }
            // 実体のパスをホームから見たパスに直してから、除外を当てる
            guard IndexRules.isIncluded(rel) else { continue }
            var st = stat()
            guard stat(path, &st) == 0 else {
                changed += index.removeSubtree(rel)
                continue
            }
            let isDir = st.st_mode & S_IFMT == S_IFDIR && !Self.isPackage(path)
            let m = TimeInterval(st.st_mtimespec.tv_sec)
            let structural = flags & UInt32(kFSEventStreamEventFlagItemCreated | kFSEventStreamEventFlagItemRenamed) != 0 || flags & lost != 0
            if isDir, structural {
                // 作られた・名前が変わった・見逃しがあったフォルダは、その下を歩き直す
                index.removeSubtree(rel)
                if IndexRules.shouldDescend(rel) {
                    walk(real: path, prefix: rel, includeSelf: true)
                } else {
                    index.add([FileIndex.Item(path: rel, isDirectory: true, modified: m)])
                }
            } else {
                index.upsert(FileIndex.Item(path: rel, isDirectory: isDir, modified: m))
            }
            changed += 1
        }
        if changed > 0 { Log.write("index.updated events=\(events.count) changed=\(changed) count=\(index.count)") }
    }

    private func rebuild() {
        Log.write("index.rebuild")
        for root in roots where !root.prefix.isEmpty { index.removeSubtree(root.prefix) }
        let top = (try? FileManager.default.contentsOfDirectory(atPath: home)) ?? []
        for name in top { index.removeSubtree(name) }
        for root in roots { walk(real: root.real, prefix: root.prefix, includeSelf: !root.prefix.isEmpty && !IndexRules.includedUnderLibrary.contains(root.prefix)) }
    }

    private static func isPackage(_ path: String) -> Bool {
        (try? URL(fileURLWithPath: path).resourceValues(forKeys: [.isPackageKey]).isPackage) ?? false
    }
}
