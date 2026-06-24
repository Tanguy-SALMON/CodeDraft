//
//  WindowDraggableTextField.swift
//
//  CotEditor
//  https://coteditor.com
//
//  Created by 1024jp on 2024-11-07.
//
//  ---------------------------------------------------------------------------
//
//  © 2024-2026 1024jp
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

import SwiftUI
import AppKit

struct WindowDraggableTextField: NSViewRepresentable {
    
    typealias NSViewType = NSTextField
    
    @Binding private var text: String
    private var prompt: String

    private var onSubmit: () -> Void = {}
    private var onMoveUp: () -> Bool = { false }
    private var onMoveDown: () -> Bool = { false }

    
    init(_ prompt: String, text: Binding<String>) {
        
        self._text = text
        self.prompt = prompt
    }
    
    
    func makeNSView(context: Context) -> NSTextField {
        
        let textField = DraggableTextField(string: self.text)
        textField.usesSingleLineMode = true
        textField.placeholderString = self.prompt
        textField.delegate = context.coordinator
        textField.isBordered = false
        textField.drawsBackground = false
        textField.focusRingType = .none
        textField.font = .systemFont(ofSize: 20, weight: .light)
        
        return textField
    }
    
    
    func updateNSView(_ nsView: NSTextField, context: Context) {

        if nsView.stringValue != self.text {
            nsView.stringValue = self.text
        }

        // Keep the coordinator's callbacks in sync with the latest view values.
        context.coordinator.onSubmit = self.onSubmit
        context.coordinator.onMoveUp = self.onMoveUp
        context.coordinator.onMoveDown = self.onMoveDown
    }


    func makeCoordinator() -> Coordinator {

        Coordinator(text: $text, onSubmit: self.onSubmit, onMoveUp: self.onMoveUp, onMoveDown: self.onMoveDown)
    }


    final class Coordinator: NSObject, NSTextFieldDelegate {

        @Binding private var text: String
        var onSubmit: () -> Void
        var onMoveUp: () -> Bool
        var onMoveDown: () -> Bool


        init(text: Binding<String>, onSubmit: @escaping () -> Void,
             onMoveUp: @escaping () -> Bool, onMoveDown: @escaping () -> Bool) {

            self._text = text
            self.onSubmit = onSubmit
            self.onMoveUp = onMoveUp
            self.onMoveDown = onMoveDown
        }


        func controlTextDidChange(_ obj: Notification) {

            guard let textField = obj.object as? NSTextField else { return }

            self.text = textField.stringValue
        }


        func control(_ control: NSControl, textView: NSTextView, doCommandBy commandSelector: Selector) -> Bool {

            // Forward navigation commands from the field editor (which owns key events
            // while the field is focused) so list selection can react to arrow keys.
            // NOTE: ↑/↓ are handled more reliably by DraftSearchWindowController's key monitor;
            // this remains for Return (submit) and any host that focuses the field directly.
            switch commandSelector {
                case #selector(NSTextView.insertNewline):
                    self.onSubmit()
                    return true
                case #selector(NSTextView.moveUp):
                    return self.onMoveUp()
                case #selector(NSTextView.moveDown):
                    return self.onMoveDown()
                default:
                    return false
            }
        }
    }
}


extension WindowDraggableTextField {
    
    /// Sets an action to perform when the user submits a value to this view.
    ///
    /// - Parameter action: The action to perform on submission of a value.
    func onSubmit(_ action: @escaping () -> Void) -> Self {

        var view = self
        view.onSubmit = action
        return view
    }


    /// Sets an action to perform when the user presses the up-arrow key in this view.
    ///
    /// - Parameter action: The action to perform; returns whether the key press was handled.
    func onMoveUp(_ action: @escaping () -> Bool) -> Self {

        var view = self
        view.onMoveUp = action
        return view
    }


    /// Sets an action to perform when the user presses the down-arrow key in this view.
    ///
    /// - Parameter action: The action to perform; returns whether the key press was handled.
    func onMoveDown(_ action: @escaping () -> Bool) -> Self {

        var view = self
        view.onMoveDown = action
        return view
    }
}


// MARK: - Private Classes

private final class DraggableTextField: NSTextField {
    
    override static var cellClass: AnyClass? {
        
        get { DraggableTextFieldCell.self }
        set { _ = newValue }
    }
    
    
    override var mouseDownCanMoveWindow: Bool {
        
        true
    }
    
    
    override var stringValue: String {
        
        didSet {
            guard
                stringValue != oldValue,
                let fieldEditor = self.window?.fieldEditor(false, for: self) as? DraggableFieldEditor
            else { return }
            
            fieldEditor.sizeToFitTextWidth()
        }
    }
}


private final class DraggableTextFieldCell: NSTextFieldCell {
    
    private weak var fieldEditor: NSTextView?
    
    
    override func fieldEditor(for controlView: NSView) -> NSTextView? {
        
        guard self.userInterfaceLayoutDirection != .rightToLeft else {
            return super.fieldEditor(for: controlView)
        }
        
        if self.fieldEditor == nil {
            let fieldEditor = DraggableFieldEditor()
            fieldEditor.isFieldEditor = true
            fieldEditor.placeholderString = self.placeholderString
            fieldEditor.parentField = self.controlView
            
            self.fieldEditor = fieldEditor
        }
        
        return self.fieldEditor
    }
}


private final class DraggableFieldEditor: NSTextView {
    
    weak var parentField: NSView?
    var placeholderString: String?
    
    
    override var mouseDownCanMoveWindow: Bool {
        
        self.string.isEmpty
    }
    
    
    override func didChangeText() {

        super.didChangeText()

        self.sizeToFitTextWidth()
    }


    override func menu(for event: NSEvent) -> NSMenu? {

        let menu = super.menu(for: event)
        menu?.removeInjectedSystemItems()
        return menu
    }


    override func willOpenMenu(_ menu: NSMenu, with event: NSEvent) {

        super.willOpenMenu(menu, with: event)

        // AppKit injects AutoFill / Services lazily, so prune again right before display.
        menu.removeInjectedSystemItems()
    }

    
    /// Resizes the receiver's frame width just enough to draw the current text.
    func sizeToFitTextWidth() {
        
        // keep width to draw placeholder text
        let attributedString = if self.string.isEmpty, let placeholderString {
            NSAttributedString(string: placeholderString, attributes: self.typingAttributes)
        } else {
            self.attributedString()
        }
        
        let textWidth = attributedString.size().width
        let padding = self.textContainer?.lineFragmentPadding ?? 0
        
        self.frame.size.width = ceil(textWidth) + 2 * padding
        
        self.parentField?.frame.size.width = self.frame.width
    }
}
