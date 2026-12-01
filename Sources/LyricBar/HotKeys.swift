import AppKit
import Carbon.HIToolbox

/// Global hotkeys through Carbon's RegisterEventHotKey, which works without
/// any Accessibility permission.
@MainActor
final class HotKeyCenter {
    static let shared = HotKeyCenter()

    var onAction: ((HotKeyAction) -> Void)?

    private var registered: [EventHotKeyRef] = []
    private var actions: [UInt32: HotKeyAction] = [:]
    private var handlerRef: EventHandlerRef?

    private init() {}

    func apply(enabled: Bool, bindings: [String: HotKeyBinding]) {
        unregisterAll()
        guard enabled else { return }
        installHandlerIfNeeded()

        var nextID: UInt32 = 1
        for action in HotKeyAction.allCases {
            let binding = bindings[action.rawValue] ?? action.defaultBinding
            let hotKeyID = EventHotKeyID(signature: OSType(0x4C59_4252), id: nextID)
            var ref: EventHotKeyRef?
            let status = RegisterEventHotKey(binding.keyCode, binding.modifiers, hotKeyID, GetApplicationEventTarget(), 0, &ref)
            if status == noErr, let ref {
                registered.append(ref)
                actions[nextID] = action
            }
            nextID += 1
        }
    }

    fileprivate func fire(id: UInt32) {
        if let action = actions[id] {
            onAction?(action)
        }
    }

    private func unregisterAll() {
        for ref in registered {
            UnregisterEventHotKey(ref)
        }
        registered.removeAll()
        actions.removeAll()
    }

    private func installHandlerIfNeeded() {
        guard handlerRef == nil else { return }
        var spec = EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed))
        InstallEventHandler(GetApplicationEventTarget(), carbonHotKeyHandler, 1, &spec, nil, &handlerRef)
    }
}

private func carbonHotKeyHandler(
    _ nextHandler: EventHandlerCallRef?,
    _ event: EventRef?,
    _ userData: UnsafeMutableRawPointer?
) -> OSStatus {
    var hotKeyID = EventHotKeyID()
    let status = GetEventParameter(
        event,
        EventParamName(kEventParamDirectObject),
        EventParamType(typeEventHotKeyID),
        nil,
        MemoryLayout<EventHotKeyID>.size,
        nil,
        &hotKeyID
    )
    guard status == noErr else { return status }
    let id = hotKeyID.id
    Task { @MainActor in
        HotKeyCenter.shared.fire(id: id)
    }
    return noErr
}
