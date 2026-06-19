//
//  MarkdownPreviewView.swift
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
import Defaults


// MARK: - Overlay wrapper (used by DocumentViewController as the NSHostingView root)

/// A thin wrapper that ``DocumentViewController`` uses as the ``NSHostingView`` root.
///
/// Being a plain ``View`` struct (not a class) lets ``NSHostingView.rootView`` be
/// replaced cleanly when the theme or text changes without tearing down the host.
struct MarkdownPreviewOverlay: View {

    var text: String
    var theme: Theme


    var body: some View {

        MarkdownPreviewView(text: self.text, theme: self.theme)
    }
}


// MARK: - Helpers

/// An `Equatable` key that encodes both the text content and the theme for use with
/// SwiftUI's `.task(id:)` modifier.  A new value causes the task to be cancelled and
/// relaunched, triggering a fresh render.
private struct RenderKey: Equatable {

    var text: String
    var theme: Theme


    static func == (lhs: Self, rhs: Self) -> Bool {

        lhs.text == rhs.text && lhs.theme == rhs.theme
    }
}


// MARK: - Public entry point

/// A SwiftUI view that renders a Markdown string as a styled, scrollable reading view.
///
/// The view adapts colors and typography to the active ``Theme``.  It is
/// view-only (non-editable) and text-selectable.  Large documents are rendered
/// asynchronously so the UI never blocks.
struct MarkdownPreviewView: View {

    /// The Markdown source text.
    var text: String

    /// The theme to use for colors.
    var theme: Theme

    // MARK: - Private state

    @State private var rendered: AttributedString = AttributedString()
    @State private var isReady = false


    // MARK: - Body

    var body: some View {

        ScrollView(.vertical) {
            if self.isReady {
                Text(self.rendered)
                    .textSelection(.enabled)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, 28)
                    .padding(.vertical, 20)
                    .transition(.opacity)
            } else {
                // Placeholder while the first render is in flight.
                Color.clear
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .background(Color(nsColor: self.theme.background.color))
        .animation(.easeIn(duration: 0.18), value: self.isReady)
        .task(id: RenderKey(text: self.text, theme: self.theme)) {
            // Run the heavy render off the MainActor, then update state on MainActor.
            let text = self.text
            let theme = self.theme
            let result = await Task.detached(priority: .userInitiated) {
                Self.render(text: text, theme: theme)
            }.value
            guard !Task.isCancelled else { return }
            self.rendered = result
            withAnimation { self.isReady = true }
        }
    }


    // MARK: - Render (off main thread)

    /// Builds a fully styled ``AttributedString`` from the Markdown source.
    ///
    /// This is a static, pure function so it can safely run on a background
    /// executor without capturing `self`.
    private static func render(text: String, theme: Theme) -> AttributedString {

        guard !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            return AttributedString()
        }

        // Parse with full block-level Markdown support.
        let options = AttributedString.MarkdownParsingOptions(
            allowsExtendedAttributes: true,
            interpretedSyntax: .full,
            failurePolicy: .returnPartiallyParsedIfPossible
        )

        var parsed: AttributedString
        do {
            parsed = try AttributedString(markdown: text, options: options)
        } catch {
            // Fallback: plain text.
            parsed = AttributedString(text)
        }

        return Self.applyTheme(to: parsed, theme: theme)
    }


    /// Walks the parsed ``AttributedString`` and applies theme-derived styles.
    private static func applyTheme(to source: AttributedString, theme: Theme) -> AttributedString {

        let textColor = Color(nsColor: theme.text.color)
        let accentColor = Color(nsColor: theme.effectiveAccentColor)
        let isDark = theme.isDarkTheme

        var result = source

        // --- Body font and base color ---
        let bodyFont = NSFont.systemFont(ofSize: NSFont.systemFontSize + 1, weight: .regular)
        result[result.startIndex..<result.endIndex].font = Font(bodyFont)
        result[result.startIndex..<result.endIndex].foregroundColor = textColor

        // --- Walk attributes and restyle per intent ---
        for run in result.runs {

            let range = run.range

            if let block = run.presentationIntent {
                Self.applyBlockStyle(
                    to: &result,
                    in: range,
                    block: block,
                    textColor: textColor,
                    accentColor: accentColor,
                    isDark: isDark
                )
            }

            // Links
            if run.link != nil {
                result[range].foregroundColor = accentColor
                result[range].underlineStyle = .single
            }

            // Inline code
            if let intent = run.inlinePresentationIntent, intent.contains(.code) {
                let codeFont = Font(NSFont.monospacedSystemFont(ofSize: NSFont.systemFontSize, weight: .regular))
                result[range].font = codeFont
                // Subtle tinted background via backgroundColor attribute
                let codeBackground = isDark
                    ? Color.white.opacity(0.07)
                    : Color.black.opacity(0.06)
                result[range].backgroundColor = codeBackground
                result[range].foregroundColor = textColor
            }
        }

        return result
    }


    /// Applies block-level presentation styles (headings, blockquote, code block, list items).
    private static func applyBlockStyle(
        to string: inout AttributedString,
        in range: Range<AttributedString.Index>,
        block: PresentationIntent,
        textColor: Color,
        accentColor: Color,
        isDark: Bool
    ) {

        for component in block.components {
            switch component.kind {
                case .header(level: let level):
                    let (size, weight) = Self.headingStyle(level: level)
                    string[range].font = Font.system(size: size, weight: weight, design: .default)
                    string[range].foregroundColor = textColor

                case .blockQuote:
                    string[range].foregroundColor = textColor.opacity(0.65)
                    string[range].font = Font(NSFont.systemFont(ofSize: NSFont.systemFontSize + 0.5, weight: .regular))
                    // Note: SwiftUI AttributedString doesn't expose a left-border stroke, so we
                    // use the accent tint on text as a lightweight visual cue.
                    string[range].foregroundColor = accentColor.opacity(0.85)

                case .codeBlock(languageHint: _):
                    let monoFont = Font(NSFont.monospacedSystemFont(ofSize: NSFont.systemFontSize - 0.5, weight: .regular))
                    string[range].font = monoFont
                    let codeBg = isDark ? Color.white.opacity(0.07) : Color.black.opacity(0.05)
                    string[range].backgroundColor = codeBg
                    string[range].foregroundColor = textColor.opacity(0.9)

                case .paragraph, .listItem, .orderedList, .unorderedList, .table, .tableHeaderRow, .tableRow, .tableCell:
                    // Use defaults already set (body font + text color).
                    break

                @unknown default:
                    break
            }
        }
    }


    /// Returns the (fontSize, fontWeight) pair for heading levels h1–h6.
    private static func headingStyle(level: Int) -> (CGFloat, Font.Weight) {

        switch level {
            case 1: (NSFont.systemFontSize + 12, .bold)
            case 2: (NSFont.systemFontSize + 8,  .semibold)
            case 3: (NSFont.systemFontSize + 5,  .semibold)
            case 4: (NSFont.systemFontSize + 3,  .medium)
            case 5: (NSFont.systemFontSize + 1,  .medium)
            default: (NSFont.systemFontSize,      .regular)
        }
    }
}
