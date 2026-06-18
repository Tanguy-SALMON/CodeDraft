//
//  QuickDraftSettingsView.swift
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
import SwiftUI
import Defaults

// MARK: - QuickDraftSettingsView

struct QuickDraftSettingsView: View {

    @AppStorage(.quickDraftHotKeyEnabled) private var hotKeyEnabled: Bool
    @AppStorage(.quickDraftHotKeyKeyCode) private var hotKeyKeyCode: Int
    @AppStorage(.quickDraftHotKeyModifiers) private var hotKeyModifiers: Int

    @AppStorage(.hotCornerEnabled) private var cornerEnabled: Bool
    @AppStorage(.hotCornerSide) private var cornerSide: Int

    @State private var accessibilityTrusted: Bool = HotCornerWatcher.isTrusted
    @State private var didPromptAccessibility = false


    // MARK: View

    var body: some View {

        Grid(alignment: .leadingFirstTextBaseline, verticalSpacing: 18) {

            // ── Global Hot Key ────────────────────────────────────────────

            GridRow {
                Text("Hot Key:")
                    .gridColumnAlignment(.trailing)

                VStack(alignment: .leading, spacing: 6) {
                    Toggle("Open a new draft from anywhere", isOn: $hotKeyEnabled)

                    if hotKeyEnabled {
                        HStack(spacing: 8) {
                            Text("Shortcut:")
                                .foregroundStyle(.secondary)

                            ShortcutRecorderView(
                                keyCode: $hotKeyKeyCode,
                                modifiers: $hotKeyModifiers
                            )
                        }
                        .padding(.leading, 20)
                        .transition(.opacity.combined(with: .move(edge: .top)))
                    }

                    Text("Works even when CodeDraft is in the background.")
                        .font(.callout)
                        .foregroundStyle(.secondary)
                }
            }

            Divider()
                .gridCellUnsizedAxes(.horizontal)

            // ── Hot Corner ───────────────────────────────────────────────

            GridRow {
                Text("Hot Corner:")
                    .gridColumnAlignment(.trailing)

                VStack(alignment: .leading, spacing: 6) {
                    Toggle("Open a new draft when pointer dwells in a corner", isOn: $cornerEnabled)

                    if cornerEnabled {
                        HStack(spacing: 8) {
                            Text("Corner:")
                                .foregroundStyle(.secondary)

                            Picker("", selection: $cornerSide) {
                                ForEach(ScreenCorner.allCases) { corner in
                                    Text(corner.label).tag(corner.rawValue)
                                }
                            }
                            .pickerStyle(.menu)
                            .labelsVisibility(.hidden)
                            .frame(maxWidth: 160)
                        }
                        .padding(.leading, 20)
                        .transition(.opacity.combined(with: .move(edge: .top)))

                        if !accessibilityTrusted {
                            HStack(alignment: .top, spacing: 6) {
                                Image(systemName: "exclamationmark.triangle.fill")
                                    .foregroundStyle(.yellow)
                                VStack(alignment: .leading, spacing: 3) {
                                    Text("Accessibility permission required.")
                                        .fontWeight(.medium)
                                    Text("Hot corner uses mouse tracking which needs Accessibility access.")
                                        .font(.callout)
                                        .foregroundStyle(.secondary)
                                    Button("Open System Settings…") {
                                        HotCornerWatcher.requestAccessibilityPermission()
                                        didPromptAccessibility = true
                                    }
                                    .buttonStyle(.link)
                                    .font(.callout)
                                }
                            }
                            .padding(.leading, 20)
                            .padding(.top, 2)
                            .transition(.opacity)
                        }
                    }

                    Text("Pointer must dwell ~300 ms in the chosen corner.")
                        .font(.callout)
                        .foregroundStyle(.secondary)
                }
            }
        }
        .padding()
        .animation(.easeInOut(duration: 0.18), value: hotKeyEnabled)
        .animation(.easeInOut(duration: 0.18), value: cornerEnabled)
        .animation(.easeInOut(duration: 0.15), value: accessibilityTrusted)
        .onAppear {
            accessibilityTrusted = HotCornerWatcher.isTrusted
        }
        .onChange(of: cornerEnabled) { _, newValue in
            if newValue {
                accessibilityTrusted = HotCornerWatcher.isTrusted
            }
        }
        .task {
            // Poll accessibility trust only while the pane is visible.
            // This lets the UI update without requiring a restart when the user
            // grants permission in System Settings while this pane is open.
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(2))
                accessibilityTrusted = HotCornerWatcher.isTrusted
            }
        }
    }
}


// MARK: - ShortcutRecorderView

/// A minimal SwiftUI shortcut recorder that intercepts key events via an
/// NSViewRepresentable.  When focused (clicked), it captures the next key
/// combination and writes keyCode + modifiers to bindings.
///
/// Reuses `Shortcut` from MacUI for display formatting.
struct ShortcutRecorderView: NSViewRepresentable {

    @Binding var keyCode: Int
    @Binding var modifiers: Int


    func makeNSView(context: Context) -> ShortcutRecorderNSView {

        let view = ShortcutRecorderNSView()
        view.onChange = { newKeyCode, newModifiers in
            keyCode = newKeyCode
            modifiers = newModifiers
        }
        return view
    }


    func updateNSView(_ view: ShortcutRecorderNSView, context: Context) {

        view.keyCode = keyCode
        view.modifiers = modifiers
        view.updateDisplay()
    }
}


// MARK: - ShortcutRecorderNSView

final class ShortcutRecorderNSView: NSView {

    // MARK: Properties

    var keyCode: Int = 0
    var modifiers: Int = 0
    var onChange: ((Int, Int) -> Void)?

    private(set) var isRecording = false

    private let label = NSTextField(labelWithString: "")
    private let clearButton = NSButton(title: "", target: nil, action: nil)
    private var hovered = false


    // MARK: Lifecycle

    override init(frame: NSRect) {

        super.init(frame: frame)
        setup()
    }

    required init?(coder: NSCoder) {
        fatalError()
    }


    // MARK: Setup

    private func setup() {

        wantsLayer = true
        layer?.cornerRadius = 5

        label.font = .monospacedSystemFont(ofSize: NSFont.systemFontSize, weight: .regular)
        label.isEditable = false
        label.isBezeled = false
        label.drawsBackground = false
        label.alignment = .center
        label.translatesAutoresizingMaskIntoConstraints = false
        addSubview(label)

        clearButton.bezelStyle = .inline
        clearButton.isBordered = false
        clearButton.image = NSImage(systemSymbolName: "xmark.circle.fill", accessibilityDescription: "Clear")
        clearButton.imageScaling = .scaleProportionallyDown
        clearButton.translatesAutoresizingMaskIntoConstraints = false
        clearButton.target = self
        clearButton.action = #selector(clearShortcut)
        clearButton.isHidden = (keyCode == 0)
        addSubview(clearButton)

        NSLayoutConstraint.activate([
            label.centerYAnchor.constraint(equalTo: centerYAnchor),
            label.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 8),
            label.trailingAnchor.constraint(equalTo: clearButton.leadingAnchor, constant: -2),

            clearButton.centerYAnchor.constraint(equalTo: centerYAnchor),
            clearButton.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -6),
            clearButton.widthAnchor.constraint(equalToConstant: 16),
            clearButton.heightAnchor.constraint(equalToConstant: 16),

            widthAnchor.constraint(greaterThanOrEqualToConstant: 120),
            heightAnchor.constraint(equalToConstant: 24),
        ])

        updateDisplay()
        updateLayerStyle()

        // Track mouse-hover for subtle micro-interaction.
        let trackingArea = NSTrackingArea(
            rect: .zero,
            options: [.mouseEnteredAndExited, .activeAlways, .inVisibleRect],
            owner: self
        )
        addTrackingArea(trackingArea)
    }


    // MARK: Display

    func updateDisplay() {

        if isRecording {
            label.stringValue = "Type shortcut…"
            label.textColor = .tertiaryLabelColor
            clearButton.isHidden = true
        } else if keyCode > 0 {
            let flags = NSEvent.ModifierFlags(rawValue: UInt(bitPattern: modifiers))
            let shortcutLabel = formattedShortcut(keyCode: keyCode, modifiers: flags)
            label.stringValue = shortcutLabel
            label.textColor = .labelColor
            clearButton.isHidden = false
        } else {
            label.stringValue = "None"
            label.textColor = .placeholderTextColor
            clearButton.isHidden = true
        }
        updateLayerStyle()
    }

    private func updateLayerStyle() {

        let focused = isRecording
        let hov = hovered && !focused

        if focused {
            layer?.borderWidth = 2
            layer?.borderColor = NSColor.controlAccentColor.cgColor
            layer?.backgroundColor = NSColor.controlAccentColor.withAlphaComponent(0.08).cgColor
        } else if hov {
            layer?.borderWidth = 1
            layer?.borderColor = NSColor.separatorColor.cgColor
            layer?.backgroundColor = NSColor.controlBackgroundColor.withAlphaComponent(0.6).cgColor
        } else {
            layer?.borderWidth = 1
            layer?.borderColor = NSColor.separatorColor.cgColor
            layer?.backgroundColor = NSColor.controlBackgroundColor.cgColor
        }
    }


    // MARK: Event Handling

    override var acceptsFirstResponder: Bool { true }

    override func mouseDown(with event: NSEvent) {

        if !isRecording {
            startRecording()
        }
    }

    override func mouseEntered(with event: NSEvent) {
        hovered = true
        NSAnimationContext.runAnimationGroup { ctx in
            ctx.duration = 0.12
            updateLayerStyle()
        }
    }

    override func mouseExited(with event: NSEvent) {
        hovered = false
        NSAnimationContext.runAnimationGroup { ctx in
            ctx.duration = 0.12
            updateLayerStyle()
        }
    }

    override func keyDown(with event: NSEvent) {

        guard isRecording else {
            super.keyDown(with: event)
            return
        }

        // Esc cancels recording without changing the shortcut.
        if event.keyCode == 53 /* kVK_Escape */ {
            stopRecording(commit: false)
            return
        }

        // Delete/Backspace in recording mode clears the shortcut.
        if event.keyCode == 51 /* kVK_Delete */ {
            clearShortcut()
            return
        }

        guard let chars = event.charactersIgnoringModifiers, chars.count == 1 else { return }

        // Require at least one non-shift modifier for a valid shortcut.
        let mods = event.modifierFlags.intersection([.command, .option, .control])
        guard !mods.isEmpty else { return }

        let newKeyCode = Int(event.keyCode)
        let newModifiers = Int(bitPattern: event.modifierFlags.intersection([.command, .option, .control, .shift]).rawValue)

        keyCode = newKeyCode
        modifiers = newModifiers
        onChange?(newKeyCode, newModifiers)
        stopRecording(commit: true)
    }

    override func flagsChanged(with event: NSEvent) {

        // No-op in recording mode — we capture on keyDown.
        super.flagsChanged(with: event)
    }

    override func resignFirstResponder() -> Bool {

        if isRecording {
            stopRecording(commit: false)
        }
        return super.resignFirstResponder()
    }


    // MARK: Actions

    @objc private func clearShortcut() {

        keyCode = 0
        modifiers = 0
        onChange?(0, 0)
        stopRecording(commit: true)
        updateDisplay()
    }

    private func startRecording() {

        isRecording = true
        window?.makeFirstResponder(self)
        updateDisplay()
    }

    private func stopRecording(commit: Bool) {

        isRecording = false
        updateDisplay()
    }


    // MARK: Shortcut formatting

    /// Formats a (keyCode, modifiers) pair into a human-readable shortcut string.
    ///
    /// Uses Carbon `UCKeyTranslate` to get the character for the key code and
    /// standard modifier symbols for the modifiers.
    private func formattedShortcut(keyCode: Int, modifiers: NSEvent.ModifierFlags) -> String {

        var result = ""

        if modifiers.contains(.control) { result += "^" }
        if modifiers.contains(.option)  { result += "⌥" }
        if modifiers.contains(.shift)   { result += "⇧" }
        if modifiers.contains(.command) { result += "⌘" }

        let keyChar = Self.keyCharacter(for: UInt16(keyCode)) ?? "?"
        result += keyChar.uppercased()

        return result
    }

    /// Resolves the printable character for a Carbon virtual key code.
    static func keyCharacter(for keyCode: UInt16) -> String? {

        guard let source = TISCopyCurrentASCIICapableKeyboardLayoutInputSource()?.takeRetainedValue(),
              let layoutDataPtr = TISGetInputSourceProperty(source, kTISPropertyUnicodeKeyLayoutData) else {
            return nil
        }

        let cfData = Unmanaged<CFData>.fromOpaque(layoutDataPtr).takeUnretainedValue()
        let layoutData = cfData as Data

        return layoutData.withUnsafeBytes { (ptr: UnsafeRawBufferPointer) -> String? in
            guard let layout = ptr.baseAddress?.assumingMemoryBound(to: UCKeyboardLayout.self) else { return nil }

            var deadKeyState: UInt32 = 0
            var length = 0
            var chars = [UniChar](repeating: 0, count: 4)

            let status = UCKeyTranslate(
                layout,
                keyCode,
                UInt16(kUCKeyActionDisplay),
                0,
                UInt32(LMGetKbdType()),
                OptionBits(kUCKeyTranslateNoDeadKeysBit),
                &deadKeyState,
                chars.count,
                &length,
                &chars
            )

            guard status == noErr, length > 0 else { return nil }
            return String(chars[0..<length].map { Character(UnicodeScalar($0)!) })
        }
    }
}
