// SPDX-License-Identifier: GPL-3.0-only
// Copyright (C) 2026 Ethanyen-nthu

import AppKit

/// Draws windows above the lock screen.
///
/// A window's level only orders it among the windows of its own space, and macOS keeps the lock
/// screen in a space of its own, above every ordinary one. So a window can have any level and
/// still sit under the lock screen. Apps that draw there make a space of their own, at a level
/// above the lock screen's, and move the window into it. The functions for that are private ones
/// in the window server's framework (SkyLight). They are looked up by name when needed, so a Mac
/// that lacks them only loses this feature instead of failing to start the app. The approach is
/// the one SkyLightWindow (MIT, by Lakr233) uses; none of this changes what the lock screen does,
/// and the password box stays the system's own.
@MainActor
final class LockScreenSpace {
    static let shared = LockScreenSpace()

    private typealias MainConnection = @convention(c) () -> Int32
    private typealias CreateSpace = @convention(c) (Int32, Int32, Int32) -> Int32
    private typealias SetLevel = @convention(c) (Int32, Int32, Int32) -> Int32
    private typealias ShowSpaces = @convention(c) (Int32, CFArray) -> Int32
    private typealias AddWindows = @convention(c) (Int32, Int32, CFArray, Int32) -> Int32

    /// The level of the space: above the lock screen's own (300) and its notification layer.
    private static let level: Int32 = 400

    private var connection: Int32 = 0
    private var space: Int32 = 0
    private var addWindows: AddWindows?
    private var tried = false
    /// The windows that were moved in, by window number.
    private var members: Set<Int> = []
    /// What happened, for "Copy Diagnostics".
    private(set) var status = "not used yet"

    var isReady: Bool { addWindows != nil }

    /// Looks the functions up and makes the space, once.
    @discardableResult
    func prepare() -> Bool {
        if tried { return isReady }
        tried = true
        guard let handle = dlopen("/System/Library/PrivateFrameworks/SkyLight.framework/Versions/A/SkyLight", RTLD_NOW) else {
            status = "SkyLight could not be opened"
            return false
        }
        func symbol<T>(_ name: String, as type: T.Type) -> T? {
            guard let pointer = dlsym(handle, name) else { return nil }
            return unsafeBitCast(pointer, to: type)
        }
        guard let mainConnection = symbol("SLSMainConnectionID", as: MainConnection.self),
              let createSpace = symbol("SLSSpaceCreate", as: CreateSpace.self),
              let setLevel = symbol("SLSSpaceSetAbsoluteLevel", as: SetLevel.self),
              let showSpaces = symbol("SLSShowSpaces", as: ShowSpaces.self),
              let add = symbol("SLSSpaceAddWindowsAndRemoveFromSpaces", as: AddWindows.self)
        else {
            status = "SkyLight is missing one of the functions it needs"
            return false
        }
        connection = mainConnection()
        space = createSpace(connection, 1, 0)
        // The results of these are not trusted: some macOS versions return other numbers than 0 and still do it.
        _ = setLevel(connection, space, Self.level)
        _ = showSpaces(connection, [space] as CFArray)
        addWindows = add
        status = "ready (connection \(connection), space \(space), level \(Self.level))"
        return true
    }

    /// Moves the window into the space above the lock screen. Do it before ordering the window in.
    @discardableResult
    func add(_ window: NSWindow) -> Bool {
        guard prepare(), let addWindows, window.windowNumber > 0 else { return false }
        _ = addWindows(connection, space, [window.windowNumber] as CFArray, 7)
        members.insert(window.windowNumber)
        return true
    }

    /// True for a window that was moved into the space.
    func contains(_ window: NSWindow) -> Bool { members.contains(window.windowNumber) }

    /// Puts a window that belongs in the space back into it, if it was moved in before. Others are left alone.
    func restore(_ window: NSWindow) {
        guard contains(window) else { return }
        add(window)
    }
}

extension NSWindow.Level {
    /// The level the windows in that space use.
    static var inLockScreenSpace: NSWindow.Level { NSWindow.Level(rawValue: Int(Int32.max) - 2) }
}
