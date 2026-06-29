//
//  StatusBar.swift
//
//  CotEditor
//  https://coteditor.com
//
//  Created by 1024jp on 2014-07-11.
//
//  ---------------------------------------------------------------------------
//
//  © 2014-2026 1024jp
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
import Combine
import ControlUI
import Defaults
import DocumentFile
import TextEditing

struct StatusBar: View {
    
    @MainActor @Observable final class Model {
        
        var document: DataDocument?  { willSet { self.invalidateObservation(document: newValue) } }
        
        private var isActive: Bool = false
        private var defaultsObserver: AnyCancellable?
        
        
        init(document: DataDocument? = nil) {
            
            self.document = document
        }
    }
    
    
    @State var model: Model
    
    @AppStorage(.showStatusBar) private var showsStatusBar
    
    
    var body: some View {
        
        HStack {
            if let document = self.model.document as? Document {
                if !document.isEditable {
                    NotEditableBadge()
                        .transition(.opacity.animation(.linear))
                }
                EditorCountView(result: document.counter.result)
                    .layoutPriority(-1)
            }
            
            Spacer()

            LaunchBadge()

            IndentationPicker(document: self.model.document as? Document)
        }
        .onAppear {
            if self.showsStatusBar {
                self.model.onAppear()
            } else {
                self.model.onDisappear()
            }
        }
        .onDisappear {
            self.model.onDisappear()
        }
        .onChange(of: self.showsStatusBar) { _, newValue in
            if newValue {
                self.model.onAppear()
            } else {
                self.model.onDisappear()
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel(String(localized: "Status Bar", table: "Document", comment: "accessibility label"))
        .buttonStyle(.borderless)
        .controlSize(.small)
        .lineLimit(1)
        .padding(.leading)
        .frame(height: 16)
        .padding(.vertical, 8)
        .containerCornerOffset(.horizontal, sizeToFit: true)
        .background(.windowBackground)
    }
}


// MARK: Private APIs

private extension StatusBar.Model {
    
    /// Called when the view is fully transitioned onto the screen.
    func onAppear() {
        
        self.isActive = true
        
        self.invalidateObservation(document: self.document)
        
        // observe changes in defaults
        let editorDefaultKeys: [DefaultKey<Bool>] = [
            .showStatusBarLines,
            .showStatusBarChars,
            .showStatusBarWords,
            .showStatusBarLocation,
            .showStatusBarLine,
            .showStatusBarColumn,
        ]
        let publishers = editorDefaultKeys.map { UserDefaults.standard.publisher(for: $0) }
        self.defaultsObserver = Publishers.MergeMany(publishers)
            .map { _ in UserDefaults.standard.statusBarEditorInfo }
            .sink { [weak self] in (self?.document as? Document)?.counter.statusBarRequirements = $0 }
    }
    
    
    /// Called after the view is removed from the view hierarchy in a window.
    func onDisappear() {
        
        self.isActive = false
        
        self.defaultsObserver = nil
        (self.document as? Document)?.counter.statusBarRequirements = []
    }
    
    
    /// Updates observations.
    ///
    /// - Parameter document: The document to observe.
    private func invalidateObservation(document: DataDocument?) {
        
        (self.document as? Document)?.counter.statusBarRequirements = []
        
        if let document = document as? Document, self.isActive {
            document.counter.statusBarRequirements = UserDefaults.standard.statusBarEditorInfo
        }
    }
}


private struct NotEditableBadge: View {
    
    var body: some View {
        
        Label(String(localized: "Not editable", table: "Document"), systemImage: "pencil.slash")
            .help(String(localized: "The document is not editable.", table: "Document", comment: "tooltip"))
            .labelStyle(.iconOnly)
    }
}


private struct LaunchBadge: View {

    var body: some View {

        if let ms = Metrics.coldLaunchMS {
            Label("\(Int(ms.rounded())) ms", systemImage: "bolt.fill")
                .symbolRenderingMode(.hierarchical)
                .foregroundStyle(.tertiary)
                .monospacedDigit()
                .help(String(localized: "Cold-launch time (process start → ready).", table: "Document", comment: "tooltip"))
                .accessibilityLabel(String(localized: "Launched in \(Int(ms.rounded())) milliseconds", table: "Document", comment: "accessibility label"))
        }
    }
}


private struct IndentationPicker: View {

    var document: Document?

    /// `autoExpandTab == true` means indents are made of spaces; `false` means real tabs.
    @AppStorage(.autoExpandTab) private var usesSpaces: Bool
    @AppStorage(.tabWidth) private var tabWidth: Int

    private static let widths = [2, 4, 8]


    var body: some View {

        Menu {
            Picker(String(localized: "Indent Using", table: "Document", comment: "label for the indent-style picker"), selection: self.styleSelection) {
                Text("Spaces", tableName: "Document", comment: "indent style").tag(true)
                Text("Tabs", tableName: "Document", comment: "indent style").tag(false)
            }
            .pickerStyle(.inline)

            Picker(String(localized: "Indent Width", table: "Document", comment: "label for the indent-width picker"), selection: self.widthSelection) {
                ForEach(Self.widths, id: \.self) { width in
                    Text(width.formatted()).tag(width)
                }
            }
            .pickerStyle(.inline)
        } label: {
            Text("\(self.usesSpaces ? String(localized: "Spaces", table: "Document", comment: "indent style") : String(localized: "Tabs", table: "Document", comment: "indent style")) \(self.tabWidth.formatted())")
                .monospacedDigit()
        }
        .menuStyle(.borderlessButton)
        .fixedSize()
        .help(String(localized: "Indentation — choose tabs or spaces and the indent width; the document reflows to match.", table: "Document", comment: "tooltip"))
        .accessibilityLabel(String(localized: "Indentation", table: "Document", comment: "accessibility label"))
    }


    /// A binding that reflows the document before persisting a style change.
    private var styleSelection: Binding<Bool> {

        Binding(get: { self.usesSpaces },
                set: { self.apply(usesSpaces: $0, width: self.tabWidth) })
    }


    /// A binding that reflows the document before persisting a width change.
    private var widthSelection: Binding<Int> {

        Binding(get: { self.tabWidth },
                set: { self.apply(usesSpaces: self.usesSpaces, width: $0) })
    }


    /// Reflows the current document's indentation, then persists the new preference.
    ///
    /// The reflow must run *before* the defaults change, because the text view reads its
    /// current `tabWidth` as the source unit to measure existing indentation levels.
    @MainActor private func apply(usesSpaces: Bool, width: Int) {

        if let textView = self.document?.textView as? EditorTextView {
            textView.reindentWholeDocument(to: usesSpaces ? .space : .tab, width: width)
        }

        self.usesSpaces = usesSpaces
        self.tabWidth = width
    }
}


private struct EditorCountView: View {
    
    var result: EditorCounter.Result
    
    @AppStorage(.showStatusBarLines) private var showsLines
    @AppStorage(.showStatusBarChars) private var showsCharacters
    @AppStorage(.showStatusBarWords) private var showsWords
    @AppStorage(.showStatusBarLocation) private var showsLocation
    @AppStorage(.showStatusBarLine) private var showsLine
    @AppStorage(.showStatusBarColumn) private var showsColumn
    
    
    var body: some View {
        
        TruncatingHStack {
            ForEach(CountType.allCases, id: \.self) { type in
                if self.shows(type: type) {
                    let valueText = self.result.formattedValue(type: type).map { Text($0).foregroundStyle(.primary) } ?? Text.none
                    Text("\(type.label): \(valueText)")
                        .accessibilityLabel("\(type.label): \(self.result.formattedValue(type: type, forAccessibility: true) ?? String(localized: "None"))")
                }
            }
        }
        .foregroundStyle(.secondary)
        .monospacedDigit()
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(.updatesFrequently)
    }
    
    
    private func shows(type: CountType) -> Bool {
        
        switch type {
            case .characters: self.showsCharacters
            case .lines: self.showsLines
            case .words: self.showsWords
            case .location: self.showsLocation
            case .line: self.showsLine
            case .column: self.showsColumn
        }
    }
}


private extension UserDefaults {
    
    /// The info types needed to be calculated.
    var statusBarEditorInfo: EditorCounter.Types {
        
        EditorCounter.Types()
            .union(self[.showStatusBarChars] ? .characters : [])
            .union(self[.showStatusBarLines] ? .lines : [])
            .union(self[.showStatusBarWords] ? .words : [])
            .union(self[.showStatusBarLocation] ? .location : [])
            .union(self[.showStatusBarLine] ? .line : [])
            .union(self[.showStatusBarColumn] ? .column : [])
    }
}


// MARK: - Preview

#Preview {
    let document = Document()
    document.isEditable = false
    document.counter.result.lines = .init(entire: 1024, selected: 64)
    
    return StatusBar(model: StatusBar.Model(document: document))
}
