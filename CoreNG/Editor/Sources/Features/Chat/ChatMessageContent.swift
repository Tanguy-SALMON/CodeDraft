#if canImport(AppKit)
import SwiftUI
import AppKit

// MARK: - Segment model

/// A parsed segment of a chat message — either prose or a fenced code block.
/// Only triple-backtick fences produce `.code`; inline `backticks` remain prose.
public enum ChatSegment: Equatable {
    case prose(String)
    case code(language: String?, body: String)
}

/// Splits `text` into prose and fenced-code segments.
///
/// - A line starting with ` ``` ` (optional language tag) opens a code block; the next bare
///   ` ``` ` closes it.
/// - A trailing unterminated fence (common during streaming) is emitted as an open `.code` so
///   the UI renders it as a code box while the stream continues.
public func chatParseSegments(_ text: String) -> [ChatSegment] {
    var segments: [ChatSegment] = []
    var proseLine: [String] = []
    var codeLines: [String] = []
    var inCode = false
    var codeLang: String?

    func flushProse() {
        let joined = proseLine.joined(separator: "\n")
        if !joined.isEmpty { segments.append(.prose(joined)) }
        proseLine = []
    }
    func flushCode() {
        segments.append(.code(language: codeLang, body: codeLines.joined(separator: "\n")))
        codeLines = []
        codeLang = nil
    }

    for line in text.components(separatedBy: "\n") {
        let trimmed = line.trimmingCharacters(in: .init(charactersIn: " \t"))
        if !inCode {
            if trimmed.hasPrefix("```") {
                flushProse()
                inCode = true
                let tag = trimmed.dropFirst(3).trimmingCharacters(in: .whitespaces)
                codeLang = tag.isEmpty ? nil : tag
            } else {
                proseLine.append(line)
            }
        } else {
            if trimmed == "```" {
                flushCode()
                inCode = false
            } else {
                codeLines.append(line)
            }
        }
    }
    if inCode { flushCode() } else { flushProse() }
    return segments
}


// MARK: - ChatCodeBlockView

/// Renders a fenced code block as a monospaced box with a hover Copy button.
struct ChatCodeBlockView: View {

    let language: String?
    let code: String

    @State private var isHovered = false
    @State private var justCopied = false

    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        ZStack(alignment: .topTrailing) {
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

            if self.isHovered || self.justCopied {
                Button { self.copyCode() } label: {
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
            withAnimation(.easeInOut(duration: 0.12)) { self.isHovered = hovered }
        }
    }

    private func copyCode() {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(self.code, forType: .string)
        withAnimation(self.reduceMotion ? nil : .easeInOut(duration: 0.12)) { self.justCopied = true }
        Task {
            try? await Task.sleep(for: .seconds(1.2))
            await MainActor.run {
                withAnimation(self.reduceMotion ? nil : .easeInOut(duration: 0.12)) { self.justCopied = false }
            }
        }
    }
}


// MARK: - ChatMessageContentView

/// Renders a message's text as parsed prose + code segments. Re-parses on every streaming delta;
/// cheap for typical message lengths.
struct ChatMessageContentView: View {

    let text: String
    let font: Font
    let foregroundStyle: AnyShapeStyle

    var body: some View {
        let segments = chatParseSegments(self.text)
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
                    ChatCodeBlockView(language: lang, code: code)
                }
            }
        }
    }
}
#endif
