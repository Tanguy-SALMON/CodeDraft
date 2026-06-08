//
//  DraftSearchView.swift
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

import SwiftUI
import AppKit


// MARK: - Main View

struct DraftSearchView: View {

    // MARK: Observable Model

    /// The mutable state for the draft search panel.
    @Observable final class Model {

        var input: String = ""
        var results: [DraftManager.DraftFile] = []
        /// The ID of the currently highlighted result row.
        var selection: DraftManager.DraftFile.ID?
    }


    // MARK: Properties

    @State var model: Model

    weak var parent: NSWindow?

    @State private var position = ScrollPosition(edge: .top)
    @State private var searchTask: Task<Void, Never>?


    // MARK: Body

    var body: some View {

        VStack(spacing: 0) {
            // MARK: Search Row
            HStack(alignment: .firstTextBaseline) {
                Image(systemName: "doc.text.magnifyingglass")
                    .foregroundStyle(.secondary)
                WindowDraggableTextField(
                    String(localized: "Search your drafts…", table: "DraftSearch"),
                    text: $model.input
                )
                .onSubmit(self.perform)
                .fontWeight(.light)
                .textFieldStyle(.plain)
                .accessibilityAddTraits(.isSearchField)
            }
            .font(.system(size: 20))
            .padding(12)

            // MARK: Results Section — only shown when results exist
            if !self.model.results.isEmpty {
                Divider()
                    .transition(.opacity)

                ScrollView(.vertical) {
                    LazyVStack(spacing: 6) {
                        ForEach(self.model.results) { file in
                            DraftResultRow(
                                file: file,
                                isSelected: file.id == self.model.selection
                            )
                            .id(file.id)
                            .transition(.opacity.combined(with: .move(edge: .top)))
                            .onMouseDown {
                                self.model.selection = file.id
                            } onMouseUp: { translation in
                                if translation == .zero {
                                    self.perform()
                                }
                            }
                        }
                    }
                    .padding(.horizontal, 10)
                    .animation(.spring(response: 0.28, dampingFraction: 0.85), value: self.model.results)
                }
                .scrollPosition($position)
                .contentMargins(.vertical, 10, for: .scrollContent)
                .frame(maxHeight: 340)
                .fixedSize(horizontal: false, vertical: true)
                .transition(.opacity.combined(with: .move(edge: .top)))
            }
        }
        // Panel height expands/collapses with a soft spring when results appear or disappear.
        .animation(.spring(response: 0.32, dampingFraction: 0.82), value: self.model.results.isEmpty)
        .onChange(of: self.model.input) { _, newValue in
            self.searchTask?.cancel()
            self.searchTask = Task { @MainActor in
                guard !newValue.isEmpty else {
                    self.model.results = []
                    self.model.selection = nil
                    return
                }
                try? await Task.sleep(for: .milliseconds(150))
                guard !Task.isCancelled else { return }
                let found = await DraftManager.shared.drafts(matching: newValue)
                self.model.results = found
                self.model.selection = found.first?.id
            }
        }
        .onChange(of: self.model.selection) { _, newValue in
            self.position.scrollTo(id: newValue)
        }
        .onKeyPress(.upArrow) {
            self.move(down: false) ? .handled : .ignored
        }
        .onKeyPress(.downArrow) {
            self.move(down: true) ? .handled : .ignored
        }
        .frame(width: 500)
        .glassEffect(in: .rect)
        .themeAccentTint()
    }


    // MARK: Private Methods

    /// Moves the selection to the adjacent result.
    ///
    /// - Parameter down: `true` to move down, `false` to move up.
    /// - Returns: Whether the move was performed.
    private func move(down: Bool) -> Bool {

        guard
            let index = self.model.results.firstIndex(where: { $0.id == self.model.selection }),
            let next = self.model.results[safe: index + (down ? 1 : -1)]
        else { return false }

        self.model.selection = next.id
        return true
    }


    /// Opens the currently selected draft and closes the panel.
    private func perform() {

        guard
            let id = self.model.selection,
            let file = self.model.results[id: id]
        else { return }

        // Close the panel first so the opened document window becomes key correctly.
        self.parent?.close()

        NSDocumentController.shared.openDocument(withContentsOf: file.url, display: true) { _, _, error in
            if let error {
                NSApp.presentError(error)
            }
        }
    }
}


// MARK: - Result Row

/// A two-line row displaying a single draft search result.
private struct DraftResultRow: View {

    let file: DraftManager.DraftFile
    let isSelected: Bool

    @State private var isHovered = false


    var body: some View {

        VStack(alignment: .leading, spacing: 2) {
            HStack(alignment: .firstTextBaseline) {
                Text(self.file.title)
                    .font(.body)
                    .foregroundStyle(.primary)

                Spacer()

                Text(self.file.modifiedAt, format: .relative(presentation: .numeric))
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            Text(self.file.snippet)
                .font(.caption)
                .foregroundStyle(.secondary)
                .lineLimit(1)
        }
        .padding(.vertical, 5)
        .padding(.horizontal, 10)
        .contentShape(.rect)
        .background(
            RoundedRectangle(cornerRadius: 6)
                .fill(self.backgroundStyle)
                .animation(.easeInOut(duration: 0.12), value: self.isSelected)
                .animation(.easeInOut(duration: 0.12), value: self.isHovered)
        )
        .onHover { hovering in
            withAnimation(.easeInOut(duration: 0.12)) {
                self.isHovered = hovering
            }
        }
    }


    /// Background fill: keyboard-selected rows get `.quaternary`; hovered rows get the
    /// slightly lighter `.quinary`; unselected/unhovered rows are clear.
    private var backgroundStyle: AnyShapeStyle {

        if self.isSelected {
            AnyShapeStyle(.quaternary)
        } else if self.isHovered {
            AnyShapeStyle(.quinary)
        } else {
            AnyShapeStyle(.clear)
        }
    }
}


// MARK: - View Extension (mouse events)

private extension View {

    /// Adds simultaneous mouse-down and mouse-up handlers to the view.
    ///
    /// - Parameters:
    ///   - onMouseDown: Called when the drag gesture recognises a press.
    ///   - onMouseUp:   Called when the drag gesture ends, passing the translation.
    func onMouseDown(
        _ onMouseDown: @escaping () -> Void,
        onMouseUp: @escaping (_ translation: CGSize) -> Void = { _ in }
    ) -> some View {

        self.simultaneousGesture(
            DragGesture(minimumDistance: 0)
                .onChanged { _ in onMouseDown() }
                .onEnded { onMouseUp($0.translation) }
        )
    }
}


// MARK: - Previews

#Preview("Draft Search — Empty") {
    DraftSearchView(model: .init())
}

#Preview("Draft Search — Results") {
    let model = DraftSearchView.Model()
    model.input = "hello"
    model.results = [
        .init(url: URL(fileURLWithPath: "/tmp/draft1.txt"),
              title: "untitled",
              snippet: "hello world this is a test draft…",
              modifiedAt: Date(timeIntervalSinceNow: -7_200)),
        .init(url: URL(fileURLWithPath: "/tmp/draft2.txt"),
              title: "meeting notes",
              snippet: "we said hello at the start of the meeting…",
              modifiedAt: Date(timeIntervalSinceNow: -86_400)),
        .init(url: URL(fileURLWithPath: "/tmp/draft3.txt"),
              title: "random thoughts",
              snippet: "Hello — I was thinking about the project…",
              modifiedAt: Date(timeIntervalSinceNow: -259_200)),
    ]
    model.selection = model.results.first?.id
    return DraftSearchView(model: model)
}
