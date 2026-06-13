//
//  DocumentInspectorView.swift
//
//  CotEditor
//  https://coteditor.com
//
//  Created by 1024jp on 2016-05-31.
//
//  ---------------------------------------------------------------------------
//
//  © 2016-2026 1024jp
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
import AppKit
import Defaults
import FileEncoding


// MARK: - Models

private enum MessageRole { case user, assistant, thinking, tool, error }

private struct ChatMessage: Identifiable {

    let id: UUID
    var role: MessageRole
    var text: String

    // tool-activity rows (role == .tool)
    var toolID: String?
    var toolName: String?
    var toolSummary: String?
    var toolResult: String?
    var isToolError: Bool = false

    init(id: UUID = UUID(), role: MessageRole, text: String) {
        self.id = id
        self.role = role
        self.text = text
    }

    /// Builds a compact tool-activity row (e.g. `Edit  embedding.swift  +3 −1`).
    static func tool(id: String, name: String, summary: String) -> ChatMessage {

        var message = ChatMessage(role: .tool, text: "")
        message.toolID = id
        message.toolName = name
        message.toolSummary = summary.isEmpty ? nil : summary

        return message
    }
}

private struct ChatSession: Identifiable {

    let id = UUID()
    var index: Int
    var label: String { "Chat \(self.index)" }
    var messages: [ChatMessage]
    /// Best-effort usage snapshot for this session (context fill + accumulated cost), updated
    /// at the end of each turn. `nil` until the first turn completes. (`= nil` keeps it out of
    /// the synthesized memberwise init, so existing `ChatSession(index:messages:)` calls compile.)
    var usage: ClaudeUsage? = nil
    let service = ClaudeService()
}


// MARK: - Main View

struct DocumentInspectorView: View, HostedPaneView {

    var document: DataDocument?
    var isPresented: Bool = false

    @State private var sessions: [ChatSession]
    @State private var selectedID: UUID
    @State private var draft: String = ""
    @State private var isWaiting = false

    @Environment(\.accessibilityReduceMotion) private var reduceMotion


    init(document: DataDocument? = nil, isPresented: Bool = false) {

        self.document = document
        self.isPresented = isPresented
        let first = ChatSession(index: 1, messages: [])
        self._sessions = State(initialValue: [first])
        self._selectedID = State(initialValue: first.id)
    }


    private var currentSession: ChatSession {

        self.sessions.first(where: { $0.id == self.selectedID }) ?? self.sessions[0]
    }


    var body: some View {

        VStack(spacing: 0) {
            SessionTabBar(
                sessions: self.sessions,
                selectedID: self.$selectedID,
                onAdd: self.addSession,
                onClose: self.closeSession
            )

            Divider()

            ScrollViewReader { proxy in
                ScrollView(.vertical) {
                    LazyVStack(alignment: .leading, spacing: 0) {
                        if self.currentSession.messages.isEmpty {
                            EmptyStateView()
                                .transition(.opacity)
                        } else {
                            ForEach(Array(self.currentSession.messages.enumerated()), id: \.element.id) { index, message in
                                let isLast = index == self.currentSession.messages.count - 1
                                MessageRow(
                                    message: message,
                                    isLast: isLast,
                                    isWaiting: self.isWaiting && isLast && message.role == .assistant
                                )
                                .transition(.asymmetric(
                                    // under Reduce Motion new rows cross-fade in place instead of drifting up
                                    insertion: self.reduceMotion ? .opacity : .opacity.combined(with: .offset(y: 6)),
                                    removal: .opacity
                                ))
                            }
                        }
                        Color.clear.frame(height: 12).id("bottom")
                    }
                    .animation(.easeOut(duration: 0.18), value: self.currentSession.messages.count)
                }
                .onChange(of: self.currentSession.messages.count) {
                    withAnimation(.easeOut(duration: 0.15)) { proxy.scrollTo("bottom") }
                }
                .onChange(of: self.currentSession.messages.last?.text) {
                    proxy.scrollTo("bottom")
                }
                .onChange(of: self.selectedID) {
                    proxy.scrollTo("bottom")
                }
            }

            Divider()

            InputArea(draft: self.$draft, onSend: self.send, isWaiting: self.isWaiting, usage: self.currentSession.usage)
        }
        .themeBackground()
        .themeAccentTint()
    }


    @MainActor
    private func send() {

        let text = self.draft.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty, !self.isWaiting else { return }

        guard let sessionIndex = self.sessions.firstIndex(where: { $0.id == self.selectedID }) else { return }
        let sessionID = self.sessions[sessionIndex].id
        let service = self.sessions[sessionIndex].service

        self.draft = ""
        self.isWaiting = true

        self.sessions[sessionIndex].messages.append(
            ChatMessage(role: .user, text: text)
        )

        let assistantID = UUID()
        self.sessions[sessionIndex].messages.append(
            ChatMessage(id: assistantID, role: .assistant, text: "")
        )

        let document = self.document as? Document
        let fileURL = document?.fileURL
        let workingDirectory = fileURL?.deletingLastPathComponent()

        // snapshot the buffer before the turn; Claude's on-disk edits reconcile against it
        let preTurn = document?.textStorage.string

        Task { @MainActor in
            // Flush unsaved editor changes so Claude edits the latest on-disk content.
            if let document, fileURL != nil, document.isDocumentEdited {
                await Self.flush(document)
            }

            // Baseline the gutter change markers at the pre-turn content, so once Claude's edits are
            // reconciled into the buffer exactly its changed lines light up green/blue/red.
            if let preTurn {
                (document?.textView as? EditorTextView)?.changeTracker.setBaseline(preTurn)
            }

            let context = Self.makeContext(document: document, fileURL: fileURL)

            // Prose streams into assistant bubbles that split around tool rows, so the transcript
            // interleaves in stream order. `currentAssistantID` is the open bubble (nil → start fresh).
            var currentAssistantID: UUID? = assistantID

            for await event in await service.send(text, documentContext: context, workingDirectory: workingDirectory) {
                guard let sIdx = self.sessions.firstIndex(where: { $0.id == sessionID }) else { break }

                switch event {
                    case .delta(let fragment):
                        if currentAssistantID == nil {
                            let message = ChatMessage(role: .assistant, text: "")
                            self.sessions[sIdx].messages.append(message)
                            currentAssistantID = message.id
                        }
                        if let id = currentAssistantID,
                           let mIdx = self.sessions[sIdx].messages.firstIndex(where: { $0.id == id })
                        {
                            self.sessions[sIdx].messages[mIdx].text += fragment
                        }

                    case .toolStarted(let id, let name, let summary, _):
                        withAnimation(.easeOut(duration: 0.15)) {
                            self.sessions[sIdx].messages.append(.tool(id: id, name: name, summary: summary))
                        }
                        // prose after a tool begins a fresh bubble below the tool row
                        currentAssistantID = nil

                    case .toolFinished(let id, let resultSummary, let isError):
                        if let mIdx = self.sessions[sIdx].messages.lastIndex(where: { $0.toolID == id }) {
                            self.sessions[sIdx].messages[mIdx].toolResult = resultSummary
                            self.sessions[sIdx].messages[mIdx].isToolError = isError
                        }

                    case .usage(let turnUsage):
                        // Context fill is the latest snapshot; cost accumulates across the session's turns.
                        var merged = turnUsage
                        let priorCost = self.sessions[sIdx].usage?.costUSD ?? 0
                        merged.costUSD = priorCost + (turnUsage.costUSD ?? 0)
                        self.sessions[sIdx].usage = merged

                    case .done:
                        self.isWaiting = false
                        // drop empty placeholder bubbles (e.g. when Claude led with a tool)
                        self.sessions[sIdx].messages.removeAll { $0.role == .assistant && $0.text.isEmpty }
                        // reconcile Claude's on-disk edits into the buffer as one undoable step
                        if let document, let fileURL, let preTurn {
                            Self.reconcile(document: document, fileURL: fileURL, preTurn: preTurn)
                        }

                    case .failed(let errorMsg):
                        if let id = currentAssistantID,
                           let mIdx = self.sessions[sIdx].messages.firstIndex(where: { $0.id == id }),
                           self.sessions[sIdx].messages[mIdx].text.isEmpty
                        {
                            self.sessions[sIdx].messages[mIdx] = ChatMessage(id: id, role: .error, text: errorMsg)
                        } else {
                            self.sessions[sIdx].messages.append(ChatMessage(role: .error, text: errorMsg))
                        }
                        self.isWaiting = false
                }
            }
        }
    }


    /// Applies Claude's on-disk edits to the buffer as a single undoable change — so its edits show in
    /// the gutter change markers and one ⌘Z reverts the whole turn — instead of a blind `revert()` that
    /// wipes undo history and full-reparses. A no-op when Claude only read or answered (disk unchanged).
    @MainActor
    private static func reconcile(document: Document, fileURL: URL, preTurn: String) {

        guard let post = try? String(contentsOf: fileURL, encoding: document.fileEncoding.encoding) else { return }

        let current = document.textStorage.string
        guard post != current else { return }

        if let textView = document.textView as? EditorTextView {
            let fullRange = NSRange(location: 0, length: (current as NSString).length)
            textView.replace(with: post, range: fullRange, selectedRange: nil,
                             actionName: String(localized: "Claude Edit", comment: "undo action name"))
        } else {
            document.revert()
        }
    }


    /// Builds the document context handed to Claude: the open file's path and
    /// current contents, with an instruction to edit it directly when asked.
    @MainActor
    private static func makeContext(document: Document?, fileURL: URL?) -> String? {

        guard let document else { return nil }
        let content = String(document.textStorage.string.prefix(8000))

        if let fileURL {
            return """
            The user is editing this file in the editor: \(fileURL.path)
            Its current contents:
            ```
            \(content)
            ```
            If the user asks you to change the code, edit this file directly with your tools.
            """
        } else {
            return """
            The user is editing an unsaved document. Its current contents:
            ```
            \(content)
            ```
            """
        }
    }


    /// Writes the document's in-memory content to its existing file on disk.
    @MainActor
    private static func flush(_ document: Document) async {

        guard let url = document.fileURL, let type = document.fileType else { return }

        await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
            document.save(to: url, ofType: type, for: .saveOperation) { _ in
                continuation.resume()
            }
        }
    }


    private func addSession() {

        let session = ChatSession(
            index: (self.sessions.map(\.index).max() ?? 0) + 1,
            messages: []
        )
        self.sessions.append(session)
        withAnimation(.easeInOut(duration: 0.15)) {
            self.selectedID = session.id
        }
    }


    private func closeSession(_ id: UUID) {

        guard self.sessions.count > 1,
              let idx = self.sessions.firstIndex(where: { $0.id == id })
        else { return }
        self.sessions.remove(at: idx)
        if self.selectedID == id {
            withAnimation(.easeInOut(duration: 0.15)) {
                self.selectedID = self.sessions[min(idx, self.sessions.count - 1)].id
            }
        }
    }
}


// MARK: - Empty State

private struct EmptyStateView: View {

    @State private var appeared = false

    @Environment(\.accessibilityReduceMotion) private var reduceMotion


    var body: some View {

        VStack(spacing: 10) {
            Image(systemName: "bubble.left.and.bubble.right")
                .font(.system(size: 28, weight: .light))
                .symbolRenderingMode(.hierarchical)
                .foregroundStyle(.tertiary)
            Text("Ask Claude")
                .font(.system(size: 13, weight: .medium))
                .foregroundStyle(.secondary)
            Text("Chat about the file you're editing.")
                .font(.system(size: 11))
                .foregroundStyle(.tertiary)
                .multilineTextAlignment(.center)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .padding(.vertical, 48)
        .opacity(self.appeared ? 1 : 0)
        .offset(y: (self.appeared || self.reduceMotion) ? 0 : 4)  // settle gently into place
        .onAppear {
            withAnimation(self.reduceMotion ? nil : .easeOut(duration: 0.25).delay(0.05)) {
                self.appeared = true
            }
        }
    }
}


// MARK: - Tab Bar

private struct SessionTabBar: View {

    let sessions: [ChatSession]
    @Binding var selectedID: UUID
    let onAdd: () -> Void
    let onClose: (UUID) -> Void


    var body: some View {

        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 5) {
                ForEach(self.sessions) { session in
                    SessionTab(
                        label: session.label,
                        isSelected: session.id == self.selectedID,
                        canClose: self.sessions.count > 1,
                        onSelect: {
                            withAnimation(.easeInOut(duration: 0.15)) {
                                self.selectedID = session.id
                            }
                        },
                        onClose: { self.onClose(session.id) }
                    )
                }

                AddTabButton(action: self.onAdd)

                Spacer(minLength: 0)
            }
            .padding(.horizontal, 8)
            .padding(.vertical, 5)
        }
        .frame(height: 34)
    }
}


private struct AddTabButton: View {

    let action: () -> Void
    @State private var isHovered = false
    @State private var isPressed = false


    var body: some View {

        Button(action: self.action) {
            Image(systemName: "plus")
                .imageScale(.small)
                .frame(width: 24, height: 24)
                .background(
                    RoundedRectangle(cornerRadius: 7, style: .continuous)
                        .fill(self.isHovered ? Color.primary.opacity(0.06) : Color.clear)
                        .animation(.easeInOut(duration: 0.12), value: self.isHovered)
                )
                .scaleEffect(self.isPressed ? 0.88 : 1.0)
                .animation(.easeOut(duration: 0.12), value: self.isPressed)
        }
        .buttonStyle(.plain)
        .foregroundStyle(self.isHovered ? AnyShapeStyle(.secondary) : AnyShapeStyle(.tertiary))  // wake up under the pointer
        .help("New Chat Session")
        .onHover { self.isHovered = $0 }
        .simultaneousGesture(
            DragGesture(minimumDistance: 0)
                .onChanged { _ in self.isPressed = true }
                .onEnded { _ in self.isPressed = false }
        )
    }
}


private struct SessionTab: View {

    let label: String
    let isSelected: Bool
    let canClose: Bool
    let onSelect: () -> Void
    let onClose: () -> Void

    @State private var isHovered = false
    @State private var isPressed = false


    var body: some View {

        HStack(spacing: 4) {
            Text(self.label)
                .font(.system(size: 11))
                .foregroundStyle(self.isSelected ? .primary : .secondary)
                .lineLimit(1)
                .animation(.easeInOut(duration: 0.15), value: self.isSelected)

            if self.canClose && (self.isSelected || self.isHovered) {
                TabCloseButton(action: self.onClose)
                    .transition(.opacity.animation(.easeInOut(duration: 0.15)))
            } else if self.canClose {
                Color.clear.frame(width: 14, height: 14)  // hold the slot — no layout jump on reveal
            }
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 5)
        .background(
            RoundedRectangle(cornerRadius: 7, style: .continuous)
                .fill(.tint.opacity(self.isSelected ? 0.18 : 0))
                .animation(.easeInOut(duration: 0.15), value: self.isSelected)
        )
        .background(
            RoundedRectangle(cornerRadius: 7, style: .continuous)
                .fill(Color.primary.opacity((self.isHovered && !self.isSelected) ? 0.06 : 0))
                .animation(.easeInOut(duration: 0.12), value: self.isHovered)
        )
        .overlay(
            RoundedRectangle(cornerRadius: 7, style: .continuous)
                .strokeBorder(.tint.opacity(self.isSelected ? 0.30 : 0), lineWidth: 1)
                .animation(.easeInOut(duration: 0.15), value: self.isSelected)
        )
        .contentShape(RoundedRectangle(cornerRadius: 7, style: .continuous))
        .scaleEffect(self.isPressed ? 0.97 : 1)  // direct-manipulation press feedback
        .animation(.easeOut(duration: 0.12), value: self.isPressed)
        .onTapGesture(perform: self.onSelect)
        .onHover { self.isHovered = $0 }
        .simultaneousGesture(
            DragGesture(minimumDistance: 0)
                .onChanged { _ in self.isPressed = true }
                .onEnded { _ in self.isPressed = false }
        )
    }
}


/// The little ⨯ in a session tab, with its own hover halo.
private struct TabCloseButton: View {

    let action: () -> Void

    @State private var isHovered = false


    var body: some View {

        Button(action: self.action) {
            Image(systemName: "xmark")
                .font(.system(size: 7.5, weight: .semibold))
                .foregroundStyle(self.isHovered ? AnyShapeStyle(.secondary) : AnyShapeStyle(.tertiary))
                .frame(width: 14, height: 14)
                .background(
                    Circle()
                        .fill(Color.primary.opacity(self.isHovered ? 0.12 : 0))
                        .animation(.easeInOut(duration: 0.12), value: self.isHovered)
                )
                .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .help("Close Chat Session")
        .onHover { self.isHovered = $0 }
    }
}


// MARK: - Message Row

private struct ThinkingIndicator: View {

    @State private var phase: Int = 0
    private let timer = Timer.publish(every: 0.35, on: .main, in: .common).autoconnect()

    @Environment(\.accessibilityReduceMotion) private var reduceMotion


    var body: some View {

        HStack(spacing: 4) {
            ForEach(0..<3, id: \.self) { i in
                Circle()
                    .fill(Color.secondary)
                    .frame(width: 5, height: 5)
                    .opacity(self.reduceMotion ? 0.45 : (self.phase == i ? 0.85 : 0.25))
                    .scaleEffect((self.reduceMotion || self.phase != i) ? 1 : 1.15)  // a whisper of lift on the active dot
                    .animation(.easeInOut(duration: 0.3), value: self.phase)
            }
        }
        .onReceive(self.timer) { _ in
            guard !self.reduceMotion else { return }  // steady dots when motion is reduced
            self.phase = (self.phase + 1) % 3
        }
    }
}


private struct MessageRow: View {

    let message: ChatMessage
    let isLast: Bool
    var isWaiting: Bool = false

    @State private var isHovered = false


    var body: some View {

        switch self.message.role {
            case .user:
                Text(self.message.text)
                    .font(.system(size: 13))
                    .foregroundStyle(.primary)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, 11)
                    .padding(.vertical, 9)
                    .background(
                        RoundedRectangle(cornerRadius: 6, style: .continuous)
                            .fill(Color.primary.opacity(0.06))
                    )
                    .padding(.horizontal, 10)
                    .padding(.vertical, 3)

            case .thinking:
                HStack(spacing: 5) {
                    Image(systemName: "lightbulb")
                        .imageScale(.small)
                    Text(self.message.text)
                        .font(.system(size: 12))
                }
                .foregroundStyle(.tertiary)
                .padding(.horizontal, 10)
                .padding(.vertical, 5)

            case .assistant:
                VStack(alignment: .leading, spacing: 0) {
                    if self.isWaiting && self.message.text.isEmpty {
                        HStack(spacing: 6) {
                            Image(systemName: "lightbulb")
                                .imageScale(.small)
                                .foregroundStyle(.tertiary)
                            ThinkingIndicator()
                        }
                        .padding(.horizontal, 10)
                        .padding(.top, 10)
                        .padding(.bottom, 6)
                    } else {
                        Text(self.message.text)
                            .font(.system(size: 13))
                            .foregroundStyle(.primary)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .padding(.horizontal, 10)
                            .padding(.top, 10)
                            .padding(.bottom, 6)
                    }

                    if self.isLast || self.isHovered {
                        HStack(spacing: 10) {
                            Spacer()
                            Button {} label: { Image(systemName: "doc.text") }
                            Button {} label: { Image(systemName: "arrow.turn.up.right") }
                            Button {} label: { Image(systemName: "arrow.up") }
                        }
                        .buttonStyle(.plain)
                        .imageScale(.small)
                        .foregroundStyle(.tertiary)
                        .padding(.horizontal, 10)
                        .padding(.bottom, 6)
                        .transition(.opacity)
                    }
                }
                .animation(.easeInOut(duration: 0.15), value: self.isHovered)  // drives the action-bar fade
                .onHover { self.isHovered = $0 }

            case .tool:
                ToolActivityRow(message: self.message)

            case .error:
                HStack(alignment: .top, spacing: 6) {
                    Image(systemName: "exclamationmark.triangle")
                        .imageScale(.small)
                        .foregroundStyle(.red.opacity(0.8))
                    Text(self.message.text)
                        .font(.system(size: 12))
                        .foregroundStyle(.red.opacity(0.8))
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
                .padding(.horizontal, 10)
                .padding(.vertical, 7)
        }
    }
}


// MARK: - Tool Activity Row

private struct ToolActivityRow: View {

    let message: ChatMessage

    @State private var appeared = false

    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    /// The tool is still in flight until its result (or an error) arrives.
    private var isRunning: Bool { self.message.toolResult == nil && !self.message.isToolError }


    private var iconName: String {

        switch self.message.toolName {
            case "Read": "doc.text"
            case "Edit", "MultiEdit": "pencil"
            case "Write": "square.and.pencil"
            case "Bash": "terminal"
            case "Grep": "magnifyingglass"
            case "Glob": "folder"
            case "WebFetch", "WebSearch": "globe"
            case "TodoWrite": "checklist"
            default: "wrench.and.screwdriver"
        }
    }


    private var tint: Color { self.message.isToolError ? Color.red.opacity(0.85) : .secondary }


    /// The tool summary with its trailing diff counts (`+N −M`) tinted, so an edit's impact
    /// reads at a glance — the lone presentation flourish on these otherwise quiet rows.
    private var styledSummary: Text? {

        guard var summary = self.message.toolSummary else { return nil }

        var counts: [Text] = []
        while let range = summary.range(of: #"\s[+−]\d+$"#, options: .regularExpression) {
            let token = summary[range].trimmingCharacters(in: .whitespaces)
            let color: Color = token.hasPrefix("+") ? .green : .red
            counts.insert(Text(" " + token).foregroundStyle(color.opacity(0.85)), at: 0)
            summary.removeSubrange(range)
        }

        return counts.reduce(Text(summary)) { $0 + $1 }
    }


    var body: some View {

        HStack(spacing: 6) {
            Image(systemName: self.iconName)
                .imageScale(.small)
                .foregroundStyle(self.tint)
                .frame(width: 15)
                .symbolEffect(.pulse, options: .repeating, isActive: self.isRunning && !self.reduceMotion)

            if let name = self.message.toolName {
                Text(name)
                    .font(.system(size: 11, weight: .medium))
                    .foregroundStyle(self.tint)
            }
            if let summary = self.styledSummary {
                summary
                    .font(.system(size: 11, design: .monospaced))
                    .foregroundStyle(.tertiary)
                    .lineLimit(1)
                    .truncationMode(.middle)
            }
            if let result = self.message.toolResult, !result.isEmpty {
                Text("·")
                    .font(.system(size: 11))
                    .foregroundStyle(.quaternary)
                Text(result)
                    .font(.system(size: 11))
                    .foregroundStyle(.tertiary)
                    .lineLimit(1)
            }

            Spacer(minLength: 0)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 3)
        .opacity(self.appeared ? 1 : 0)
        .offset(y: (self.appeared || self.reduceMotion) ? 0 : 4)
        .onAppear {
            withAnimation(self.reduceMotion ? nil : .easeOut(duration: 0.18)) { self.appeared = true }
        }
        .animation(.easeInOut(duration: 0.2), value: self.message.toolResult)  // run → done cross-fade
    }
}


// MARK: - Input Area

private struct PressScaleButtonStyle: ButtonStyle {

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .scaleEffect(configuration.isPressed ? 0.92 : 1.0)
            .animation(.easeOut(duration: 0.12), value: configuration.isPressed)
    }
}


private struct InputArea: View {

    @Binding var draft: String
    let onSend: () -> Void
    var isWaiting: Bool = false
    var usage: ClaudeUsage? = nil

    @FocusState private var isFocused: Bool
    @State private var isExpanded = false
    @State private var isExpandHovered = false
    @AppStorage(.theme) private var themeName: String

    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var isEmpty: Bool { self.draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
    private var canSend: Bool { !self.isEmpty && !self.isWaiting }

    /// The active theme's accent color, so the focus ring and send button match the app (not the
    /// system blue).
    private var accentNSColor: NSColor {
        ((try? ThemeManager.shared.setting(name: self.themeName)) ?? Theme()).effectiveAccentColor
    }
    private var accent: Color { Color(nsColor: self.accentNSColor) }

    /// A glyph color that stays legible on the accent fill, whatever its brightness.
    private var onAccent: Color {
        guard let rgb = self.accentNSColor.usingColorSpace(.sRGB) else { return .white }
        let luminance = 0.299 * rgb.redComponent + 0.587 * rgb.greenComponent + 0.114 * rgb.blueComponent
        return luminance > 0.6 ? Color.black.opacity(0.85) : Color.white
    }


    var body: some View {

        VStack(spacing: 0) {
            HStack(alignment: .top, spacing: 6) {
                TextField(
                    "Message Claude Agent — @ to include context, / for commands",
                    text: self.$draft,
                    axis: .vertical
                )
                .font(.system(size: 11, design: .monospaced))
                .textFieldStyle(.plain)
                .lineLimit(self.isExpanded ? 6...40 : 1...8)
                .frame(minHeight: self.isExpanded ? 200 : nil, alignment: .top)
                .focused(self.$isFocused)
                .onSubmit {
                    self.onSend()
                }

                Button {
                    withAnimation(self.reduceMotion ? nil : .easeInOut(duration: 0.18)) { self.isExpanded.toggle() }
                } label: {
                    Image(systemName: self.isExpanded
                          ? "arrow.down.right.and.arrow.up.left"
                          : "arrow.up.left.and.arrow.down.right")
                        .imageScale(.small)
                        .foregroundStyle(self.isExpandHovered ? AnyShapeStyle(.secondary) : AnyShapeStyle(.tertiary))
                        .frame(width: 18, height: 18)
                        .background(
                            RoundedRectangle(cornerRadius: 5, style: .continuous)
                                .fill(Color.primary.opacity(self.isExpandHovered ? 0.06 : 0))
                                .animation(.easeInOut(duration: 0.12), value: self.isExpandHovered)
                        )
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .onHover { self.isExpandHovered = $0 }
                .help(self.isExpanded ? "Collapse input" : "Expand input")
            }
            .padding(.horizontal, 10)
            .padding(.top, 8)
            .padding(.bottom, 6)
            .background(
                // a faint resting field so the input reads as a control even before focus
                RoundedRectangle(cornerRadius: 7, style: .continuous)
                    .fill(Color.primary.opacity(self.isFocused ? 0.04 : 0.025))
                    .animation(.easeInOut(duration: 0.15), value: self.isFocused)
            )
            .overlay(
                RoundedRectangle(cornerRadius: 7, style: .continuous)
                    .strokeBorder(
                        self.isFocused ? self.accent.opacity(0.55) : Color.primary.opacity(0.08),
                        lineWidth: 1
                    )
                    .animation(.easeInOut(duration: 0.15), value: self.isFocused)
            )
            .padding(.horizontal, 6)
            .padding(.top, 2)

            HStack(spacing: 8) {
                Button {} label: { Image(systemName: "plus") }
                    .help("Attach")
                Button {} label: { Image(systemName: "scope") }
                    .help("Add context (@)")

                Spacer()

                Text("Sonnet")
                    .font(.system(size: 11))
                    .foregroundStyle(.tertiary)

                Button(action: self.onSend) {
                    ZStack {
                        if self.isWaiting {
                            ProgressView()
                                .controlSize(.mini)
                                .transition(.opacity.animation(.easeInOut(duration: 0.15)))
                        } else {
                            Image(systemName: "arrow.up")
                                .font(.system(size: 11, weight: .semibold))
                                .foregroundStyle(self.canSend ? self.onAccent : Color.secondary)
                                .transition(.opacity.animation(.easeInOut(duration: 0.15)))
                        }
                    }
                    .frame(width: 20, height: 20)
                    .background(
                        Circle()
                            .fill(self.canSend ? AnyShapeStyle(self.accent) : AnyShapeStyle(Color.primary.opacity(0.08)))
                            .animation(.easeInOut(duration: 0.15), value: self.canSend)
                    )
                }
                .buttonStyle(PressScaleButtonStyle())
                .disabled(!self.canSend)
                .animation(.easeInOut(duration: 0.15), value: self.isWaiting)
            }
            .buttonStyle(.plain)
            .imageScale(.small)
            .foregroundStyle(.secondary)
            .padding(.horizontal, 10)
            .padding(.top, 6)  // let the field border breathe above the toolbar row
            .padding(.bottom, self.showsStatusLine ? 2 : 8)

            // A glanceable, best-effort readout of context-window fill + session cost, sitting
            // quietly beneath the input. Hidden until there's something to show.
            if self.showsStatusLine {
                ContextStatusLine(usage: self.usage, isWaiting: self.isWaiting)
            }
        }
    }


    /// Show the status line once a turn is (or has been) underway — i.e. while waiting, or after
    /// the first usage snapshot lands. Keeps the resting, never-used panel uncluttered.
    private var showsStatusLine: Bool { self.isWaiting || self.usage != nil }
}


// MARK: - Context Status Line

/// A compact, muted one-line readout under the chat input: a mini context-fill gauge, the
/// `ctx 48k / 200k · 24%` figure, and the accumulated session cost. Best-effort and lazy — it
/// refreshes at the end of each turn and shows a small spinner while a turn is in flight.
private struct ContextStatusLine: View {

    let usage: ClaudeUsage?
    var isWaiting: Bool = false

    @AppStorage(.theme) private var themeName: String
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    @State private var pulse = false

    private var accent: Color {
        Color(nsColor: ((try? ThemeManager.shared.setting(name: self.themeName)) ?? Theme()).effectiveAccentColor)
    }


    var body: some View {

        HStack(spacing: 7) {
            self.gauge

            Text(self.label)
                .font(.system(size: 10, design: .monospaced))
                .foregroundStyle(.tertiary)
                .lineLimit(1)
                .contentTransition(.numericText())
                .animation(.easeOut(duration: 0.25), value: self.usage?.contextTokens)

            Spacer(minLength: 4)

            if let cost = self.usage?.costUSD, cost > 0 {
                Text(self.costLabel(cost))
                    .font(.system(size: 10, design: .monospaced))
                    .foregroundStyle(.tertiary)
                    .contentTransition(.numericText())
                    .animation(.easeOut(duration: 0.25), value: cost)
            }

            if self.isWaiting {
                ProgressView()
                    .controlSize(.mini)
                    .scaleEffect(0.66)
                    .frame(width: 12, height: 12)
                    .transition(.opacity)
            }
        }
        .padding(.horizontal, 12)
        .padding(.bottom, 7)
        .opacity(self.isWaiting ? 0.6 : 1)
        .animation(.easeInOut(duration: 0.2), value: self.isWaiting)
        .help(self.tooltip)
    }


    /// A 34pt fill bar; while waiting it gently pulses to read as "updating".
    private var gauge: some View {

        let fraction = self.usage?.fraction ?? 0

        return ZStack(alignment: .leading) {
            Capsule()
                .fill(Color.primary.opacity(0.1))
                .frame(width: 34, height: 4)
            Capsule()
                .fill(self.accent.opacity(self.isWaiting ? (self.pulse ? 0.4 : 0.85) : 0.85))
                .frame(width: max(2, 34 * fraction), height: 4)
                .animation(.easeOut(duration: 0.4), value: fraction)
        }
        .onChange(of: self.isWaiting) { _, waiting in
            guard !self.reduceMotion else { return }
            if waiting {
                withAnimation(.easeInOut(duration: 0.7).repeatForever(autoreverses: true)) { self.pulse = true }
            } else {
                withAnimation(.easeOut(duration: 0.2)) { self.pulse = false }
            }
        }
        .accessibilityHidden(true)
    }


    private var label: String {

        guard let usage = self.usage else { return "updating context…" }
        let percent = Int((usage.fraction * 100).rounded())
        return "ctx \(Self.tokens(usage.contextTokens)) / \(Self.tokens(usage.contextWindow)) · \(percent)%"
    }


    private var tooltip: String {

        guard let usage = self.usage else { return "Measuring context usage…" }
        var lines = [
            "Context: \(usage.contextTokens.formatted()) / \(usage.contextWindow.formatted()) tokens (\(Int((usage.fraction * 100).rounded()))%)"
        ]
        if let model = usage.model { lines.append("Model: \(model)") }
        if let cost = usage.costUSD, cost > 0 { lines.append("Session cost: \(self.costLabel(cost))") }
        lines.append("Best-effort, updated after each turn.")
        return lines.joined(separator: "\n")
    }


    private func costLabel(_ cost: Double) -> String {
        cost >= 1 ? String(format: "$%.2f", cost) : String(format: "$%.3f", cost)
    }


    /// Compact token count: `512`, `48k`, `1.0M`.
    private static func tokens(_ count: Int) -> String {
        if count >= 1_000_000 { return String(format: "%.1fM", Double(count) / 1_000_000) }
        if count >= 1_000 { return "\(Int((Double(count) / 1_000).rounded()))k" }
        return "\(count)"
    }
}


// MARK: - Preview

#Preview(traits: .fixedLayout(width: 240, height: 480)) {
    DocumentInspectorView(isPresented: true)
}
