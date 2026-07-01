import AppKit
import HostKit

/// Generic keyboard-shortcut dispatcher: every `Command` registered in the `CommandRegistry`
/// with a non-nil `shortcut` becomes a real, working keyboard shortcut.
///
/// Before this, `Command.shortcut` was decorative — only shown in the palette UI. Two features
/// (the palette itself, draft search) hand-rolled their own duplicate `NSEvent` monitor to make
/// their own shortcut actually fire; every other command's `shortcut` (e.g. Runner's ⌘R) was
/// never dispatched by anything. This replaces all of that with one mechanism: read the
/// registry, match the live keyDown against every command's shortcut, run the first match.
@MainActor
final class CommandKeyDispatcher {
    private let registry: CommandRegistry
    private var monitor: Any?

    init(registry: CommandRegistry) {
        self.registry = registry
    }

    func install() {
        monitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
            guard let self, self.handle(event) else { return event }
            return nil
        }
        Log.hotkeys.info("command key dispatcher installed")
    }

    /// Returns `true` (and runs the command) if `event` matches an enabled command's shortcut.
    private func handle(_ event: NSEvent) -> Bool {
        let flags = event.modifierFlags.intersection([.command, .shift, .option, .control])
        guard flags.contains(.command),
              let chars = event.charactersIgnoringModifiers?.lowercased(), !chars.isEmpty
        else { return false }

        for command in registry.all() {
            guard let shortcut = command.shortcut, shortcut.key.lowercased() == chars else { continue }
            let want = NSEvent.ModifierFlags(rawValue: UInt(shortcut.modifiers))
                .intersection([.command, .shift, .option, .control])
            guard want == flags else { continue }
            guard command.isEnabled() else {
                Log.hotkeys.debug("shortcut matched \(command.id, privacy: .public) but isEnabled=false")
                continue
            }
            Log.hotkeys.info("shortcut fired: \(command.id, privacy: .public)")
            command.run()
            return true
        }
        return false
    }
}
