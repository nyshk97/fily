import Carbon
import Foundation

/// CarbonのRegisterEventHotKeyによるグローバルホットキー。アクセシビリティの許可は不要
final class HotKeyCenter {
    static let shared = HotKeyCenter()

    private var handlers: [UInt32: () -> Void] = [:]
    private var refs: [UInt32: EventHotKeyRef] = [:]
    private var installed = false
    private var nextID: UInt32 = 1
    private let signature: OSType = 0x4649_4C59 // 'FILY'

    private func installHandlerIfNeeded() {
        guard !installed else { return }
        installed = true
        var spec = EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed))
        InstallEventHandler(GetApplicationEventTarget(), { _, event, _ in
            var hotKeyID = EventHotKeyID()
            let status = GetEventParameter(
                event, EventParamName(kEventParamDirectObject), EventParamType(typeEventHotKeyID),
                nil, MemoryLayout<EventHotKeyID>.size, nil, &hotKeyID)
            guard status == noErr else { return status }
            DispatchQueue.main.async {
                HotKeyCenter.shared.handlers[hotKeyID.id]?()
            }
            return noErr
        }, 1, &spec, nil, nil)
    }

    /// 登録に失敗したらOSStatusを返す（ほかのアプリが同じ組み合わせを使っている等）
    @discardableResult
    func register(keyCode: Int, modifiers: Int, handler: @escaping () -> Void) -> OSStatus {
        installHandlerIfNeeded()
        let id = nextID
        nextID += 1
        var ref: EventHotKeyRef?
        let status = RegisterEventHotKey(
            UInt32(keyCode), UInt32(modifiers), EventHotKeyID(signature: signature, id: id),
            GetApplicationEventTarget(), 0, &ref)
        if status == noErr, let ref {
            refs[id] = ref
            handlers[id] = handler
        }
        return status
    }
}

/// Filyが使うホットキー（固定）。dev版は常用版と同時に動かせるように、別のキーにする
enum HotKeyBindings {
    struct Binding {
        let keyCode: Int
        let modifiers: Int
        let label: String
    }

    #if DEBUG
    static let panel = Binding(keyCode: kVK_Space, modifiers: optionKey | shiftKey, label: "⌥⇧Space")
    #else
    static let panel = Binding(keyCode: kVK_Space, modifiers: optionKey, label: "⌥Space")
    #endif
}
