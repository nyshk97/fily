import CoreServices
import Foundation

/// FSEventsでフォルダの変更を受ける。`handler`には、変わったパスとフラグが届く
final class DirectoryWatcher {
    typealias Event = (path: String, flags: FSEventStreamEventFlags)

    private var stream: FSEventStreamRef?
    private let handler: ([Event]) -> Void

    /// `fileEvents`がtrueならファイルごと、falseならフォルダごとに知らせる
    init?(paths: [String], latency: TimeInterval, fileEvents: Bool, queue: DispatchQueue, handler: @escaping ([Event]) -> Void) {
        self.handler = handler
        guard !paths.isEmpty else { return nil }
        var context = FSEventStreamContext(version: 0, info: Unmanaged.passUnretained(self).toOpaque(), retain: nil, release: nil, copyDescription: nil)
        var flags = UInt32(kFSEventStreamCreateFlagUseCFTypes | kFSEventStreamCreateFlagNoDefer)
        if fileEvents { flags |= UInt32(kFSEventStreamCreateFlagFileEvents) }
        let callback: FSEventStreamCallback = { _, info, count, paths, flags, _ in
            guard let info else { return }
            let me = Unmanaged<DirectoryWatcher>.fromOpaque(info).takeUnretainedValue()
            let list = unsafeBitCast(paths, to: NSArray.self) as? [String] ?? []
            var events: [Event] = []
            events.reserveCapacity(count)
            for i in 0..<min(count, list.count) { events.append((list[i], flags[i])) }
            me.handler(events)
        }
        guard let s = FSEventStreamCreate(kCFAllocatorDefault, callback, &context, paths as CFArray,
                                          FSEventStreamEventId(kFSEventStreamEventIdSinceNow), latency, flags) else { return nil }
        stream = s
        FSEventStreamSetDispatchQueue(s, queue)
        FSEventStreamStart(s)
    }

    func stop() {
        guard let s = stream else { return }
        FSEventStreamStop(s)
        FSEventStreamInvalidate(s)
        FSEventStreamRelease(s)
        stream = nil
    }

    deinit { stop() }
}
