import Foundation
import HostKit

// MARK: - Surround Selection (ported from legacy `EditorTextView+SurroundSelection.swift`)
//
// Wraps every active selection (or bare caret) in the front document with a pair of
// delimiters — single/double quotes, parentheses, braces, square brackets, or a custom pair —
// in one multi-range edit and one undo step. Multi-cursor: works across every active selection
// at once, same guarantee as `FindMultiFeature`'s ⌘D/⌘⇧L; the actual wrap happens directly on
// the rich editor's `NSTextView.selectedRanges` via `ctx.surfaces.surroundSelections`
// (see `CodeEditorView.surroundSelections(begin:end:)`). This feature is just the command /
// menu plumbing + the custom-pair prompt; it owns no selection state of its own.
//
// v1 parity note: v1's `Main.storyboard` "Surround Selection With" submenu ships with NO
// keyboard shortcuts on any of its six items (every entry there has an empty
// `keyEquivalentModifierMask`), so none are assigned to these commands either — they're
// reachable from the Command Palette and the "Surround Selection With" Edit-menu submenu
// (`MainMenuBuilder.surroundSelectionMenu`).

#if canImport(AppKit)
import AppKit

@MainActor
public final class SurroundSelectionFeature: AppFeature {

    private var contexts: [(key: ObjectIdentifier, ctx: DocumentContext)] = []

    private static let beginDefaultsKey = "ng.surroundSelection.customBegin"
    private static let endDefaultsKey = "ng.surroundSelection.customEnd"

    public init() {}

    public func registerApp(_ app: AppContext, services: FeatureServices) {
        app.commands.register([
            Command(id: "edit.surround.singleQuotes", title: "Surround with Single Quotes",
                    subtitle: "Wrap every selection in ' '", symbolName: "quote.opening",
                    run: { [weak self] in self?.surround(begin: "'", end: "'") }),
            Command(id: "edit.surround.doubleQuotes", title: "Surround with Double Quotes",
                    subtitle: "Wrap every selection in \" \"", symbolName: "quote.closing",
                    run: { [weak self] in self?.surround(begin: "\"", end: "\"") }),
            Command(id: "edit.surround.parentheses", title: "Surround with Parentheses",
                    subtitle: "Wrap every selection in ( )", symbolName: "parentheses",
                    run: { [weak self] in self?.surround(begin: "(", end: ")") }),
            Command(id: "edit.surround.braces", title: "Surround with Braces",
                    subtitle: "Wrap every selection in { }", symbolName: "curlybraces",
                    run: { [weak self] in self?.surround(begin: "{", end: "}") }),
            Command(id: "edit.surround.squareBrackets", title: "Surround with Square Brackets",
                    subtitle: "Wrap every selection in [ ]", symbolName: "chevron.left.forwardslash.chevron.right",
                    run: { [weak self] in self?.surround(begin: "[", end: "]") }),
            Command(id: "edit.surround.custom", title: "Surround Selection…",
                    subtitle: "Wrap every selection in a custom pair of strings", symbolName: "ellipsis.curlybraces",
                    run: { [weak self] in self?.presentCustomSurroundPrompt() }),
        ])
    }

    public func wireDocument(_ ctx: DocumentContext,
                             info: @escaping @MainActor () -> FeatureDocumentInfo) {
        let key = ObjectIdentifier(ctx.buffer)
        contexts.append((key, ctx))

        Task {
            for await event in ctx.lifecycle.events {
                if case .willClose = event {
                    await MainActor.run { [weak self] in
                        self?.contexts.removeAll { $0.key == key }
                    }
                }
            }
        }
    }

    // MARK: - Action

    private func surround(begin: String, end: String) {
        frontContext()?.surfaces.surroundSelections?(begin, end)
    }

    /// The context whose rich editor lives in the key window; falls back to the newest wired
    /// context so a command fired before any window has become key yet still lands somewhere.
    private func frontContext() -> DocumentContext? {
        let keyWin = NSApp.keyWindow ?? NSApp.mainWindow
        return contexts.last(where: { $0.ctx.surfaces.overlayContainerView?()?.window === keyWin })?.ctx
            ?? contexts.last?.ctx
    }

    /// Prompts for a custom begin/end pair (v1's `CustomSurroundView` sheet, reimplemented as a
    /// lightweight `NSAlert` accessory since CoreNG has no SwiftUI-sheet-on-NSWindow helper yet).
    /// Remembers the last-used pair in `UserDefaults`, exactly like v1's `@AppStorage`-backed
    /// defaults — shared across every window and future launch, not just the current document.
    private func presentCustomSurroundPrompt() {
        guard let window = NSApp.keyWindow else { return }

        let defaults = UserDefaults.standard
        let lastBegin = defaults.string(forKey: Self.beginDefaultsKey) ?? ""
        let lastEnd = defaults.string(forKey: Self.endDefaultsKey) ?? ""

        let alert = NSAlert()
        alert.messageText = "Surround Selection"
        alert.informativeText = "Wraps every selection with the strings below. End defaults to Begin when left empty."
        alert.addButton(withTitle: "Surround")
        alert.addButton(withTitle: "Cancel")

        let beginLabel = NSTextField(labelWithString: "Begin:")
        let endLabel = NSTextField(labelWithString: "End:")
        let beginField = NSTextField(string: lastBegin)
        beginField.placeholderString = "e.g. <"
        let endField = NSTextField(string: lastEnd)
        endField.placeholderString = "e.g. >"

        let row = NSStackView(views: [beginLabel, beginField, endLabel, endField])
        row.orientation = .horizontal
        row.spacing = 8
        row.translatesAutoresizingMaskIntoConstraints = false
        beginField.widthAnchor.constraint(equalToConstant: 90).isActive = true
        endField.widthAnchor.constraint(equalToConstant: 90).isActive = true
        row.setFrameSize(NSSize(width: 320, height: row.fittingSize.height))

        alert.accessoryView = row
        alert.window.initialFirstResponder = beginField

        alert.beginSheetModal(for: window) { [weak self] response in
            guard response == .alertFirstButtonReturn else { return }
            let begin = beginField.stringValue
            guard !begin.isEmpty else { NSSound.beep(); return }
            let end = endField.stringValue.isEmpty ? begin : endField.stringValue

            defaults.set(begin, forKey: Self.beginDefaultsKey)
            defaults.set(end, forKey: Self.endDefaultsKey)
            self?.surround(begin: begin, end: end)
        }
    }
}

#else
@MainActor
public final class SurroundSelectionFeature: AppFeature {
    public init() {}
}
#endif
