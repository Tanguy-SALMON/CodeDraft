//
//  GlobalHotKey.swift
//
//  CodeDraft
//  A fork of CotEditor — https://coteditor.com
//
//  Created by Tanguy Salmon in 2026.
//
//  ---------------------------------------------------------------------------
//
//  © 2026 Tanguy Salmon
//
//  Licensed under the Apache License, Version 2.0 (the "License");
//  you may not use this file except in compliance with the License.
//  You may obtain a copy of the License at
//
//  https://www.apache.org/licenses/LICENSE-2.0
//
//  Unless required by applicable law or agreed to in writing, software
//  distributed under the License is distributed on an "AS IS" BASIS,
//  WITHOUT WARRANTIES OR CONDITIONS OF ANY KIND, either express or implied.
//  See the License for the specific language governing permissions and
//  limitations under the License.
//

import AppKit
import Carbon

// MARK: - C-level event handler callback
//
// `InstallEventHandler` expects a `EventHandlerUPP` which maps to an
// `@convention(c)` function pointer — a closure that captures Swift objects
// is NOT valid here.  Instead we pass `self` via the `userData` void pointer
// and reach back into the Swift object from a static C-compatible function.

private func hotKeyEventHandler(
    _ callRef: EventHandlerCallRef?,
    _ event: EventRef?,
    _ userData: UnsafeMutableRawPointer?
) -> OSStatus {

    guard let userData, let event else { return OSStatus(eventNotHandledErr) }

    // Recover the Swift object from the void pointer.
    let hotKey = Unmanaged<GlobalHotKey>.fromOpaque(userData).takeUnretainedValue()

    // Verify the event carries the expected hot-key ID.
    var receivedID = EventHotKeyID()
    let status = GetEventParameter(
        event,
        EventParamName(kEventParamDirectObject),
        EventParamType(typeEventHotKeyID),
        nil,
        MemoryLayout<EventHotKeyID>.size,
        nil,
        &receivedID
    )

    guard status == noErr, receivedID.signature == GlobalHotKey.carbonSignature else {
        return OSStatus(eventNotHandledErr)
    }
    let firedID = receivedID.id

    // Fire on the main thread. Carbon delivers app-target hot-key events on the
    // main run loop; hop explicitly and assert main-actor isolation so the stale-ID
    // check and the @MainActor handler are touched only from the main actor.
    DispatchQueue.main.async {
        MainActor.assumeIsolated {
            guard firedID == hotKey.currentHotKeyID else { return }
            hotKey.fireHandler()
        }
    }

    return noErr
}


// MARK: - GlobalHotKey

/// Wraps the Carbon `RegisterEventHotKey` API so a global hot-key fires even when
/// the app is not frontmost.
///
/// `NSEvent.addGlobalMonitorForEvents` cannot intercept modifier+key combos that are
/// grabbed at the driver level; Carbon `RegisterEventHotKey` can.
///
/// Lifecycle:
///   1. `register(keyCode:modifiers:handler:)` — activate.
///   2. `unregister()` — deactivate (also called from `deinit`).
///   3. Call `register` again with new parameters to rebind live.
///
/// Thread-safety: all methods **must** be called on the main thread (`@MainActor`).
@MainActor
final class GlobalHotKey {

    // MARK: Internal — accessed by the C callback

    /// Carbon four-char signature shared by all hot keys registered by this process.
    /// Defined as `'CDft'` — "CodeDraft".
    static let carbonSignature: FourCharCode = {
        let chars: [UInt8] = [0x43, 0x44, 0x66, 0x74]  // 'C', 'D', 'f', 't'
        return chars.reduce(0) { FourCharCode($0) << 8 | FourCharCode($1) }
    }()

    /// The ID of the currently registered hot key.  Incremented on each registration
    /// so stale events from a just-unregistered key are ignored.
    private(set) var currentHotKeyID: UInt32 = 0

    // MARK: Private

    private var hotKeyRef: EventHotKeyRef?
    private var eventHandlerRef: EventHandlerRef?
    private var handler: (() -> Void)?


    // MARK: - Lifecycle

    init() { }

    deinit {
        // Safe to call C APIs directly in deinit (no Swift concurrency isolation needed).
        if let ref = hotKeyRef {
            UnregisterEventHotKey(ref)
        }
        if let ref = eventHandlerRef {
            RemoveEventHandler(ref)
        }
    }


    // MARK: - Public API

    /// Registers a global hot key.
    ///
    /// Any previously registered hot key is silently replaced.
    ///
    /// - Parameters:
    ///   - keyCode: Carbon virtual key code (e.g. `0x2D` / 45 for the N key).
    ///   - modifiers: Cocoa `NSEvent.ModifierFlags`; converted to Carbon masks internally.
    ///   - handler: Called on the main thread when the hot key fires.
    func register(keyCode: UInt32, modifiers: NSEvent.ModifierFlags, handler: @escaping @MainActor () -> Void) {

        // Replace any existing registration.
        unregister()

        guard keyCode > 0, !modifiers.isEmpty else { return }

        self.handler = handler
        currentHotKeyID += 1

        // Install the application-level event handler exactly once.
        // The same handler function handles all hot keys; discrimination is by ID.
        if eventHandlerRef == nil {
            var spec = EventTypeSpec(
                eventClass: OSType(kEventClassKeyboard),
                eventKind: UInt32(kEventHotKeyPressed)
            )
            let selfPtr = Unmanaged.passUnretained(self).toOpaque()
            let status = InstallEventHandler(
                GetApplicationEventTarget(),
                hotKeyEventHandler,   // C-compatible static function — no captures
                1,
                &spec,
                selfPtr,
                &eventHandlerRef
            )
            guard status == noErr else { return }
        }

        // Register the actual key combination.
        var hkID = EventHotKeyID(signature: Self.carbonSignature, id: currentHotKeyID)
        let carbonMods = Self.carbonModifiers(from: modifiers)
        var ref: EventHotKeyRef?
        let regStatus = RegisterEventHotKey(
            keyCode,
            carbonMods,
            hkID,
            GetApplicationEventTarget(),
            0,
            &ref
        )

        if regStatus == noErr {
            hotKeyRef = ref
        }
    }

    /// Unregisters the currently active hot key.
    ///
    /// The event handler installed on the application event target is kept alive
    /// so it can be reused on the next `register` call without reinstalling.
    func unregister() {

        if let ref = hotKeyRef {
            UnregisterEventHotKey(ref)
            hotKeyRef = nil
        }
        handler = nil
    }


    // MARK: - Internal — called by C callback

    func fireHandler() {
        handler?()
    }


    // MARK: - Private helpers

    /// Converts `NSEvent.ModifierFlags` to Carbon modifier bit flags.
    ///
    /// Carbon bit positions (from `<HIToolbox/Events.h>`):
    ///   `cmdKey`     =  1 << 8   = 256
    ///   `shiftKey`   =  1 << 9   = 512
    ///   `optionKey`  =  1 << 11  = 2048
    ///   `controlKey` =  1 << 12  = 4096
    private static func carbonModifiers(from flags: NSEvent.ModifierFlags) -> UInt32 {

        var carbon: UInt32 = 0
        if flags.contains(.command) { carbon |= UInt32(cmdKey) }
        if flags.contains(.shift)   { carbon |= UInt32(shiftKey) }
        if flags.contains(.option)  { carbon |= UInt32(optionKey) }
        if flags.contains(.control) { carbon |= UInt32(controlKey) }
        return carbon
    }
}
