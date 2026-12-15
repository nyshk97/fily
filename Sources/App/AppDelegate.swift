import AppKit
import ServiceManagement
#if !DEBUG
import Sparkle
#endif

final class AppDelegate: NSObject, NSApplicationDelegate {
    private var panel: PanelController!
    private var index: HomeIndex!
    private var menuBar: MenuBarController!
    /// 登録に失敗したホットキーの表示名（メニューバーに出す）
    private(set) var failedHotKeys: [String] = []

    #if !DEBUG
    private var updaterController: SPUStandardUpdaterController?
    #endif

    /// dev版の検証フック（`--open`等）を、動いているインスタンスへ渡す通知の名前
    static let commandNotification = Notification.Name((Bundle.main.bundleIdentifier ?? "fily") + ".command")

    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.setActivationPolicy(.accessory)
        let args = Array(CommandLine.arguments.dropFirst()).filter { !$0.hasPrefix("-NS") && !$0.hasPrefix("-Apple") }
        if forwardToRunningInstance(args) { return }
        Log.write("launch pid=\(ProcessInfo.processInfo.processIdentifier) version=\(Env.version) dev=\(Env.isDev)")

        index = HomeIndex(home: Env.home)
        index.start()
        panel = PanelController(model: PanelModel(index: index))
        registerHotKeys()
        menuBar = MenuBarController(app: self)

        #if !DEBUG
        startUpdater()
        registerLoginItem()
        #endif

        #if DEBUG
        DistributedNotificationCenter.default().addObserver(
            forName: Self.commandNotification, object: nil, queue: .main
        ) { [weak self] note in
            let args = (note.object as? String).flatMap { $0.isEmpty ? nil : $0.components(separatedBy: "\u{1F}") } ?? []
            self?.panel.runHookCommands(args)
        }
        if !args.isEmpty { panel.runHookCommands(args) }
        #endif
    }

    // MARK: - 単一インスタンス

    /// すでに動いているインスタンスがあれば、引数を渡して自分は終了する。渡したらtrue
    private func forwardToRunningInstance(_ args: [String]) -> Bool {
        guard let bundleID = Bundle.main.bundleIdentifier else { return false }
        let me = ProcessInfo.processInfo.processIdentifier
        let others = NSRunningApplication.runningApplications(withBundleIdentifier: bundleID).filter { $0.processIdentifier != me }
        guard !others.isEmpty else { return false }
        Log.write("launch.forward_to_running pid=\(others.map(\.processIdentifier)) args=\(args)")
        #if DEBUG
        if !args.isEmpty {
            DistributedNotificationCenter.default().postNotificationName(
                Self.commandNotification, object: args.joined(separator: "\u{1F}"), userInfo: nil, deliverImmediately: true)
        }
        #endif
        DispatchQueue.main.async { NSApp.terminate(nil) }
        return true
    }

    // MARK: - ホットキー

    private func registerHotKeys() {
        let binding = HotKeyBindings.panel
        let status = HotKeyCenter.shared.register(keyCode: binding.keyCode, modifiers: binding.modifiers) { [weak self] in
            self?.panel.toggle()
        }
        if status == noErr {
            Log.write("hotkey.registered \(binding.label)")
        } else {
            failedHotKeys.append(binding.label)
            Log.write("hotkey.register_failed \(binding.label) status=\(status)")
        }
    }

    // MARK: - メニューから呼ぶ

    func openPanel() {
        panel.open(anchor: NSEvent.mouseLocation)
    }

    #if !DEBUG
    var canCheckForUpdates: Bool { updaterController != nil }

    func checkForUpdates() {
        updaterController?.checkForUpdates(nil)
    }

    /// SUPublicEDKeyを入れていないままSparkleを起動すると、起動時にエラーのダイアログが出るので、そのときは起動しない
    private func startUpdater() {
        let key = Bundle.main.infoDictionary?["SUPublicEDKey"] as? String ?? ""
        guard !key.isEmpty, !key.hasPrefix("__") else {
            Log.write("update.disabled reason=no_public_key")
            return
        }
        updaterController = SPUStandardUpdaterController(startingUpdater: true, updaterDelegate: nil, userDriverDelegate: nil)
        Log.write("update.started")
    }

    /// 常用版は、最初の起動でログイン項目に登録する
    private func registerLoginItem() {
        switch SMAppService.mainApp.status {
        case .enabled:
            break
        case .requiresApproval:
            Log.write("login_item.requires_approval")
        default:
            do {
                try SMAppService.mainApp.register()
                Log.write("login_item.registered")
            } catch {
                Log.write("login_item.register_failed \(error)")
            }
        }
    }
    #endif

    func showAbout() {
        NSApp.activate(ignoringOtherApps: true)
        NSApp.orderFrontStandardAboutPanel(options: [
            .applicationVersion: "Version \(Env.version)",
            .version: "",
        ])
    }
}
