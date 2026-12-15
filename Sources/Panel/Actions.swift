import AppKit
import ApplicationServices
import Carbon

/// 前面のアプリに貼る。パネルは前面のアプリを切り替えないので、閉じたあとにペーストボードへ書いて⌘Vを送るだけでよい。
/// アクセシビリティの許可がないときは、コピーだけにして知らせる
enum Paster {
    private static var prompted = false

    /// ペーストボードへの書き方は、mycastがクリップボード履歴のファイルを貼るときと同じ
    static func writeFile(_ path: String) {
        let pb = NSPasteboard.general
        pb.clearContents()
        pb.writeObjects([URL(fileURLWithPath: path) as NSURL])
    }

    /// 書いてから⌘Vを送る。送れたらtrue
    @discardableResult
    static func pasteFile(_ path: String) -> Bool {
        writeFile(path)
        guard AXIsProcessTrusted() else {
            Log.write("paste.fallback_copy reason=no_accessibility")
            if !prompted {
                prompted = true
                let options = [kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String: true] as CFDictionary
                _ = AXIsProcessTrustedWithOptions(options)
            }
            Toast.show("コピーしました（アクセシビリティの許可がないので、貼り付けはできません）")
            return false
        }
        // パネルを閉じた直後は、前面のアプリのウィンドウがキー入力を受ける状態に戻りきっていないことがあるので、少し置く
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.05) {
            postCommandV()
            Log.write("paste.posted front=\(NSWorkspace.shared.frontmostApplication?.bundleIdentifier ?? "-") secure_input=\(IsSecureEventInputEnabled() ? 1 : 0)")
        }
        return true
    }

    /// 押している修飾キーが混ざらないように、独立したイベントソースで⌘Vを送る。
    /// 修飾キーはflagsChangedで上げ下げする（keyDownにflagsを付けるだけだと、素のvが漏れるアプリがある）
    static func postCommandV() {
        let src = CGEventSource(stateID: .privateState)
        let cmd = CGKeyCode(kVK_Command)
        let v = CGKeyCode(kVK_ANSI_V)
        guard let cmdDown = CGEvent(keyboardEventSource: src, virtualKey: cmd, keyDown: true),
              let vDown = CGEvent(keyboardEventSource: src, virtualKey: v, keyDown: true),
              let vUp = CGEvent(keyboardEventSource: src, virtualKey: v, keyDown: false),
              let cmdUp = CGEvent(keyboardEventSource: src, virtualKey: cmd, keyDown: false) else { return }
        cmdDown.type = .flagsChanged
        cmdDown.flags = .maskCommand
        vDown.flags = .maskCommand
        vUp.flags = .maskCommand
        cmdUp.type = .flagsChanged
        cmdUp.flags = []
        for e in [cmdDown, vDown, vUp, cmdUp] {
            e.post(tap: .cgSessionEventTap)
        }
    }
}

/// カーソルのある画面の下に、数秒だけ出す知らせ。パネルを閉じたあとに使う。全画面のSpaceにも出る
enum Toast {
    private static var window: NSPanel?
    private static var hideWork: DispatchWorkItem?
    private(set) static var lastMessage = ""

    static func show(_ message: String) {
        lastMessage = message
        Log.write("toast \(message)")
        let label = NSTextField(labelWithString: message)
        label.font = .systemFont(ofSize: 13, weight: .medium)
        label.textColor = .white
        label.lineBreakMode = .byTruncatingMiddle
        label.sizeToFit()
        let screen = NSScreen.containing(NSEvent.mouseLocation) ?? NSScreen.main
        let maxWidth = (screen?.visibleFrame.width ?? 800) - 80
        let size = NSSize(width: min(label.frame.width + 32, maxWidth), height: 36)
        label.frame.size.width = size.width - 32
        let panel = window ?? {
            let p = NSPanel(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
            p.level = .statusBar
            p.isOpaque = false
            p.backgroundColor = .clear
            p.hasShadow = true
            p.ignoresMouseEvents = true
            p.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
            p.appearance = NSAppearance(named: .darkAqua)
            return p
        }()
        window = panel
        let bg = NSVisualEffectView(frame: NSRect(origin: .zero, size: size))
        bg.material = .hudWindow
        bg.state = .active
        bg.wantsLayer = true
        bg.layer?.cornerRadius = 10
        bg.layer?.masksToBounds = true
        label.frame.origin = NSPoint(x: 16, y: (size.height - label.frame.height) / 2)
        bg.addSubview(label)
        panel.contentView = bg
        if let f = screen?.visibleFrame {
            panel.setFrame(NSRect(x: f.midX - size.width / 2, y: f.minY + 80, width: size.width, height: size.height), display: true)
        }
        panel.orderFrontRegardless()
        hideWork?.cancel()
        let work = DispatchWorkItem { panel.orderOut(nil) }
        hideWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 2.5, execute: work)
    }
}

/// 権限の確認
enum Permissions {
    /// フルディスクアクセスがあるか。許可がないと開けないファイルを開いてみる（許可のダイアログは出ない）。
    /// ホームの下の`com.apple.TCC`はないMacがあるので、システムの側のファイルで確認する
    static var hasFullDiskAccess: Bool {
        let probe = "/Library/Application Support/com.apple.TCC/TCC.db"
        let fd = Darwin.open(probe, O_RDONLY)
        guard fd >= 0 else { return false }
        Darwin.close(fd)
        return true
    }

    static var hasAccessibility: Bool { AXIsProcessTrusted() }

    static func openFullDiskAccessSettings() {
        openSettings("x-apple.systempreferences:com.apple.preference.security?Privacy_AllFiles")
    }

    static func openAccessibilitySettings() {
        openSettings("x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility")
    }

    private static func openSettings(_ s: String) {
        if let url = URL(string: s) { NSWorkspace.shared.open(url) }
    }
}
