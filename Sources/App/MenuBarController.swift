import AppKit

/// メニューバーに常駐するUI。設定画面は作らない
final class MenuBarController: NSObject, NSMenuDelegate {
    private unowned let app: AppDelegate
    private let statusItem: NSStatusItem

    init(app: AppDelegate) {
        self.app = app
        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        super.init()
        let menu = NSMenu()
        menu.delegate = self
        menu.autoenablesItems = false
        statusItem.menu = menu
        rebuild(menu)

        if app.failedHotKeys.isEmpty, Permissions.hasFullDiskAccess {
            statusItem.button?.image = StatusIcon.make()
        } else {
            let image = NSImage(systemSymbolName: "exclamationmark.triangle", accessibilityDescription: "Fily")
            image?.isTemplate = true
            statusItem.button?.image = image
        }
        Log.write("menu.installed")
    }

    func menuNeedsUpdate(_ menu: NSMenu) {
        rebuild(menu)
    }

    private func rebuild(_ menu: NSMenu) {
        menu.removeAllItems()
        let open = NSMenuItem(title: "Filyを開く（\(HotKeyBindings.panel.label)）", action: #selector(openPanel(_:)), keyEquivalent: "")
        open.target = self
        menu.addItem(open)
        if !app.failedHotKeys.isEmpty {
            let warn = NSMenuItem(title: "⚠︎ ホットキーを登録できませんでした: \(app.failedHotKeys.joined(separator: " / "))", action: nil, keyEquivalent: "")
            warn.isEnabled = false
            menu.addItem(warn)
        }
        if !Permissions.hasFullDiskAccess {
            let item = NSMenuItem(title: "⚠︎ フルディスクアクセスを許可する…", action: #selector(openFullDiskAccess(_:)), keyEquivalent: "")
            item.target = self
            menu.addItem(item)
        }
        if !Permissions.hasAccessibility {
            let item = NSMenuItem(title: "⚠︎ アクセシビリティを許可する（貼り付けに必要）…", action: #selector(openAccessibility(_:)), keyEquivalent: "")
            item.target = self
            menu.addItem(item)
        }
        menu.addItem(.separator())

        let version = NSMenuItem(title: Env.versionLabel, action: nil, keyEquivalent: "")
        version.isEnabled = false
        menu.addItem(version)
        let about = NSMenuItem(title: "Filyについて", action: #selector(showAbout(_:)), keyEquivalent: "")
        about.target = self
        menu.addItem(about)
        #if !DEBUG
        let update = NSMenuItem(title: "アップデートを確認…", action: #selector(checkForUpdates(_:)), keyEquivalent: "")
        update.target = self
        update.isEnabled = app.canCheckForUpdates
        menu.addItem(update)
        #endif
        menu.addItem(.separator())

        let quit = NSMenuItem(title: "終了", action: #selector(quit(_:)), keyEquivalent: "q")
        quit.target = self
        menu.addItem(quit)
    }

    @objc private func openPanel(_ sender: Any?) { app.openPanel() }
    @objc private func openFullDiskAccess(_ sender: Any?) { Permissions.openFullDiskAccessSettings() }
    @objc private func openAccessibility(_ sender: Any?) { Permissions.openAccessibilitySettings() }
    @objc private func showAbout(_ sender: Any?) { app.showAbout() }
    #if !DEBUG
    @objc private func checkForUpdates(_ sender: Any?) { app.checkForUpdates() }
    #endif
    @objc private func quit(_ sender: Any?) { NSApp.terminate(nil) }
}
