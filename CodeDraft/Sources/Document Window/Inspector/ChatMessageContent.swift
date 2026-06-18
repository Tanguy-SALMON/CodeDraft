//
//  ChatMessageContent.swift
//
//  CotEditor
//  https://coteditor.com
//
//  Created for CodeDraft — PRP 36 (AI Chat: Selectable & Copyable Transcript).
//
//  ---------------------------------------------------------------------------
//
//  © 2026 1024jp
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


// MARK: - Segment Model

/// A parsed segment of a chat message — either prose or a fenced code block.
///
/// Only triple-backtick fences produce `.code` segments; inline `backticks` remain prose.
enum ChatSegment {
    case prose(String)
    case code(language: String?, body: String)
}


// MARK: - Parser

/// Splits `text` into prose and fenced-code segments.
///
/// Rules:
/// - A line that starts with ` ``` ` (with an optional language tag on the same line)
///   opens a code block. The next bare ` ``` ` line closes it.
/// - A trailing unterminated fence (common during streaming) is emitted as an open `.code`
///   segment so the UI renders it as a code box while the stream continues.
/// - Inline backtick runs are NOT parsed — they stay in the prose segment verbatim.
func parseSegments(_ text: String) -> [ChatSegment] {

    var segments: [ChatSegment] = []
    var proseLine: [String] = []
    var codeLines: [String] = []
    var inCode = false
    var codeLang: String?

    func flushProse() {
        let joined = proseLine.joined(separator: "\n")
        if !joined.isEmpty {
            segments.append(.prose(joined))
        }
        proseLine = []
    }

    func flushCode() {
        let body = codeLines.joined(separator: "\n")
        // Emit even if body is empty (an open fence during streaming)
        segments.append(.code(language: codeLang, body: body))
        codeLines = []
        codeLang = nil
    }

    let lines = text.components(separatedBy: "\n")
    for line in lines {
        let trimmed = line.trimmingCharacters(in: .init(charactersIn: " \t"))

        if !inCode {
            // Detect opening fence: ``` or ```lang
            if trimmed.hasPrefix("```") {
                flushProse()
                inCode = true
                let tag = trimmed.dropFirst(3).trimmingCharacters(in: .whitespaces)
                codeLang = tag.isEmpty ? nil : tag
            } else {
                proseLine.append(line)
            }
        } else {
            // Detect closing fence: exactly ```
            if trimmed == "```" {
                flushCode()
                inCode = false
            } else {
                codeLines.append(line)
            }
        }
    }

    // Flush any remaining content
    if inCode {
        // Unterminated fence — still streaming; emit what we have as an open code block
        flushCode()
    } else {
        flushProse()
    }

    return segments
}


// MARK: - CodeBlockView

/// Renders a fenced code block as a monospaced box with a hover Copy button.
struct CodeBlockView: View {

    let language: String?
    let code: String

    @State private var isHovered = false
    @State private var justCopied = false

    @Environment(\.accessibilityReduceMotion) private var reduceMotion


    var body: some View {
        ZStack(alignment: .topTrailing) {
            // ── Code text ──────────────────────────────────────────────────
            ScrollView(.horizontal, showsIndicators: false) {
                VStack(alignment: .leading, spacing: 0) {
                    if let lang = self.language {
                        Text(lang)
                            .font(.system(size: 10, weight: .medium, design: .monospaced))
                            .foregroundStyle(.tertiary)
                            .padding(.bottom, 2)
                    }
                    Text(self.code.isEmpty ? " " : self.code)
                        .font(.system(size: 12, design: .monospaced))
                        .foregroundStyle(.primary)
                        .textSelection(.enabled)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
                .padding(10)
            }
            .background(
                RoundedRectangle(cornerRadius: 6, style: .continuous)
                    .fill(Color.primary.opacity(0.06))
            )

            // ── Hover copy button ──────────────────────────────────────────
            if self.isHovered || self.justCopied {
                Button {
                    self.copyCode()
                } label: {
                    Image(systemName: self.justCopied ? "checkmark" : "doc.on.doc")
                        .imageScale(.small)
                        .foregroundStyle(.secondary)
                }
                .buttonStyle(.plain)
                .padding(6)
                .help("Copy code")
                .accessibilityLabel("Copy code")
                .transition(.opacity)
            }
        }
        .onHover { hovered in
            withAnimation(.easeInOut(duration: 0.12)) {
                self.isHovered = hovered
            }
        }
    }


    private func copyCode() {

        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(self.code, forType: .string)

        withAnimation(self.reduceMotion ? nil : .easeInOut(duration: 0.12)) {
            self.justCopied = true
        }

        Task {
            try? await Task.sleep(for: .seconds(1.2))
            await MainActor.run {
                withAnimation(self.reduceMotion ? nil : .easeInOut(duration: 0.12)) {
                    self.justCopied = false
                }
            }
        }
    }
}


// MARK: - MessageContentView

/// Renders a message's text as parsed prose + code segments.
///
/// Streaming note: `text` changes on every delta, causing re-parse on each append.
/// This is intentional and cheap for typical message lengths. The active streaming
/// message's selection resets on each delta — this is acceptable per PRP 36 §3.2;
/// all completed messages select fine.
struct MessageContentView: View {

    let text: String
    let font: Font
    let foregroundStyle: AnyShapeStyle

    var body: some View {
        let segments = parseSegments(self.text)

        VStack(alignment: .leading, spacing: 6) {
            ForEach(Array(segments.enumerated()), id: \.offset) { _, segment in
                switch segment {
                    case .prose(let prose):
                        Text(prose)
                            .font(self.font)
                            .foregroundStyle(self.foregroundStyle)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .textSelection(.enabled)

                    case .code(let lang, let code):
                        CodeBlockView(language: lang, code: code)
                }
            }
        }
    }
}
