import AppKit
import Carbon

protocol HotKeyRegistrar {
    func register(_ handler: @escaping @MainActor () -> Void)
}

final class CarbonHotKeyRegistrar: HotKeyRegistrar {
    private var eventHotKeyRef: EventHotKeyRef?
    private var eventHandlerRef: EventHandlerRef?
    private static var activeHandler: (@MainActor () -> Void)?

    func register(_ handler: @escaping @MainActor () -> Void) {
        CarbonHotKeyRegistrar.activeHandler = handler
        var hkID = EventHotKeyID(signature: OSType(0x5443_5043), id: 1)
        RegisterEventHotKey(
            UInt32(kVK_Space),
            UInt32(cmdKey | shiftKey),
            hkID,
            GetApplicationEventTarget(),
            0,
            &eventHotKeyRef
        )
        var eventSpec = EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed))
        InstallEventHandler(
            GetApplicationEventTarget(),
            { _, _, _ -> OSStatus in
                Task { @MainActor in CarbonHotKeyRegistrar.activeHandler?() }
                return noErr
            },
            1,
            &eventSpec,
            nil,
            &eventHandlerRef
        )
    }
}
