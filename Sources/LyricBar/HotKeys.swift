// SPDX-License-Identifier: GPL-3.0-only
// Copyright (C) 2026 Ethanyen-nthu

import AppKit
import Carbon.HIToolbox
import Combine

/// Global hotkeys through Carbon's RegisterEventHotKey, which works without
/// any Accessibility permission.
@MainActor
final class HotKeyCenter: ObservableObject {
    static let shared = HotKeyCenter()

    var onAction: ((HotKeyAction) -> Void)?

    /// Shortcuts that could not be registered, because another app already owns them.
    @Published private(set) var unavailable: Set<HotKeyAction> = []

    private var registered: [EventHotKeyRef] = []
    private var actions: [UInt32: HotKeyAction] = [:]
    private var handlerRef: EventHandlerRef?

    private var enabled = false
    private var bindings: [String: HotKeyBinding] = [:]
    /// When set, the shortcuts work only while this app (or LyricBar) is in front.
    private var onlyWithApp: String?
    private var suspended = false

    private init() {
        // "Only with the music app" has to notice which app is in front.
        NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.didActivateApplicationNotification, object: nil, queue: .main
        ) { [weak self] _ in
            Task { @MainActor in self?.refresh() }
        }
    }

    func apply(enabled: Bool, bindings: [String: HotKeyBinding], onlyWithApp: String?) {
        self.enabled = enabled
        self.bindings = bindings
        self.onlyWithApp = onlyWithApp
        refresh()
    }

    /// Lets the recorder in Settings see a key press that would otherwise trigger its action.
    func setSuspended(_ value: Bool) {
        guard suspended != value else { return }
        suspended = value
        refresh()
    }

    private var frontAppAllowed: Bool {
        guard let onlyWithApp else { return true }
        let front = NSWorkspace.shared.frontmostApplication?.bundleIdentifier
        return front == onlyWithApp || front == Bundle.main.bundleIdentifier
    }

    /// Registers what should be registered right now: everything, or nothing.
    private func refresh() {
        unregisterAll()
        guard enabled, !suspended, frontAppAllowed else {
            if !unavailable.isEmpty { unavailable = [] }
            return
        }
        installHandlerIfNeeded()

        var failed: Set<HotKeyAction> = []
        var nextID: UInt32 = 1
        for action in HotKeyAction.allCases {
            let binding = bindings[action.rawValue] ?? action.defaultBinding
            let hotKeyID = EventHotKeyID(signature: OSType(0x4C59_4252), id: nextID)
            var ref: EventHotKeyRef?
            let status = RegisterEventHotKey(binding.keyCode, binding.modifiers, hotKeyID, GetApplicationEventTarget(), 0, &ref)
            if status == noErr, let ref {
                registered.append(ref)
                actions[nextID] = action
            } else {
                failed.insert(action)
            }
            nextID += 1
        }
        if unavailable != failed { unavailable = failed }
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
