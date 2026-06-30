#if canImport(AppKit)
import SwiftUI
import AppKit

// MARK: - Models

enum ChatRole { case user, assistant, tool, error }

struct ChatMessage: Identifiable {

    let id: UUID
    var role: ChatRole
    var text: String

    // tool-activity rows (role == .tool)
    var toolID: String?
    var toolName: String?
    var toolSummary: String?
    var toolResult: String?
    var isToolError: Bool = false

    init(id: UUID = UUID(), role: ChatRole, text: String) {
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

struct ChatSession: Identifiable {

    let id = UUID()
    var index: Int
    var label: String { "Chat \(self.index)" }
    var messages: [ChatMessage]
    var usage: ClaudeUsage?
    /// The unsent draft, kept per-tab so switching chats never loses a half-written message.
    var draft: String = ""
    /// Previously-sent prompts, newest last — drives ↑/↓ shell-style history recall.
    var history: [String] = []
    /// Whether this tab has a turn in flight (per-session so tabs stream independently).
    var isWaiting: Bool = false
    let service = ClaudeService()
}


// MARK: - ChatView

/// #20/#30 The AI Chat panel — a `claude` CLI chat with keyboard-first input, per-tab draft and
/// history, and live streaming. `documentContext` is an injected async closure that the feature
/// fills by reading `ctx.buffer` (gated so a huge buffer is never read whole).
struct ChatView: View {

    /// Reads the current document context line on demand (path + a capped content snapshot).
    let documentContext: @MainActor () async -> String?
    /// The directory `claude` runs in (the open file's folder), re-read on demand.
    let workingDirectory: @MainActor () -> URL?

    @State private var sessions: [ChatSession]
    @State private var selectedID: UUID
    @State private var turnTasks: [UUID: Task<Void, Never>] = [:]
    /// Sessions whose turn the user explicitly stopped, so the terminal "exited" error is suppressed.
    @State private var cancelledSessions: Set<UUID> = []

    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    init(documentContext: @escaping @MainActor () async -> String? = { nil },
         workingDirectory: @escaping @MainActor () -> URL? = { nil }) {
        self.documentContext = documentContext
        self.workingDirectory = workingDirectory
        let first = ChatSession(index: 1, messages: [], history: ChatHistoryStore.load())
        self._sessions = State(initialValue: [first])
        self._selectedID = State(initialValue: first.id)
    }

    private var currentSession: ChatSession {
        self.sessions.first(where: { $0.id == self.selectedID }) ?? self.sessions[0]
    }

    /// Write-through binding to the selected session's draft, so each tab edits its own message.
    private var currentDraftBinding: Binding<String> {
        Binding(
            get: { self.currentSession.draft },
            set: { newValue in
                guard let index = self.sessions.firstIndex(where: { $0.id == self.selectedID }) else { return }
                self.sessions[index].draft = newValue
            }
        )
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
                            EmptyStateView().transition(.opacity)
                        } else {
                            ForEach(Array(self.currentSession.messages.enumerated()), id: \.element.id) { index, message in
                                let isLast = index == self.currentSession.messages.count - 1
                                MessageRow(
                                    message: message,
                                    isLast: isLast,
                                    isWaiting: self.currentSession.isWaiting && isLast && message.role == .assistant
                                )
                                .transition(.asymmetric(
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

            InputArea(
                draft: self.currentDraftBinding,
                history: self.currentSession.history,
                onSend: { self.send() },
                onStop: { self.stop(sessionID: self.selectedID) },
                isWaiting: self.currentSession.isWaiting,
                usage: self.currentSession.usage
            )
            // Per-session identity so the input's local state (history cursor, draft height, focus)
            // resets cleanly on every tab switch instead of bleeding between chats.
            .id(self.selectedID)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    // MARK: Turn lifecycle

    @MainActor
    private func send() {
        let resolvedID = self.selectedID
        guard let sessionIndex = self.sessions.firstIndex(where: { $0.id == resolvedID }) else { return }
        let text = self.sessions[sessionIndex].draft.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty, !self.sessions[sessionIndex].isWaiting else { return }

        let sessionID = self.sessions[sessionIndex].id
        let service = self.sessions[sessionIndex].service

        self.sessions[sessionIndex].draft = ""
        self.sessions[sessionIndex].isWaiting = true
        if self.sessions[sessionIndex].history.last != text {
            self.sessions[sessionIndex].history.append(text)
        }
        ChatHistoryStore.append(text)

        self.sessions[sessionIndex].messages.append(ChatMessage(role: .user, text: text))
        let assistantID = UUID()
        self.sessions[sessionIndex].messages.append(ChatMessage(id: assistantID, role: .assistant, text: ""))

        let task = Task { @MainActor in
            defer { self.turnTasks[sessionID] = nil }

            let context = await self.documentContext()
            let dir = self.workingDirectory()

            var currentAssistantID: UUID? = assistantID

            for await event in await service.send(text, documentContext: context, workingDirectory: dir) {
                guard let sIdx = self.sessions.firstIndex(where: { $0.id == sessionID }) else { break }

                switch event {
                case .delta(let fragment):
                    if currentAssistantID == nil {
                        let message = ChatMessage(role: .assistant, text: "")
                        self.sessions[sIdx].messages.append(message)
                        currentAssistantID = message.id
                    }
                    if let id = currentAssistantID,
                       let mIdx = self.sessions[sIdx].messages.firstIndex(where: { $0.id == id }) {
                        self.sessions[sIdx].messages[mIdx].text += fragment
                    }

                case .toolStarted(let id, let name, let summary, _):
                    withAnimation(.easeOut(duration: 0.15)) {
                        self.sessions[sIdx].messages.append(.tool(id: id, name: name, summary: summary))
                    }
                    currentAssistantID = nil

                case .toolFinished(let id, let resultSummary, let isError):
                    if let mIdx = self.sessions[sIdx].messages.lastIndex(where: { $0.toolID == id }) {
                        self.sessions[sIdx].messages[mIdx].toolResult = resultSummary
                        self.sessions[sIdx].messages[mIdx].isToolError = isError
                    }

                case .usage(let turnUsage):
                    var merged = turnUsage
                    let priorCost = self.sessions[sIdx].usage?.costUSD ?? 0
                    merged.costUSD = priorCost + (turnUsage.costUSD ?? 0)
                    self.sessions[sIdx].usage = merged

                case .done:
                    self.sessions[sIdx].isWaiting = false
                    self.cancelledSessions.remove(sessionID)
                    self.sessions[sIdx].messages.removeAll { $0.role == .assistant && $0.text.isEmpty }

                case .failed(let errorMsg):
                    self.sessions[sIdx].isWaiting = false
                    // A user-initiated Stop surfaces as a non-zero exit; swallow it and tidy up.
                    if self.cancelledSessions.remove(sessionID) != nil {
                        self.sessions[sIdx].messages.removeAll { $0.role == .assistant && $0.text.isEmpty }
                        break
                    }
                    if let id = currentAssistantID,
                       let mIdx = self.sessions[sIdx].messages.firstIndex(where: { $0.id == id }),
                       self.sessions[sIdx].messages[mIdx].text.isEmpty {
                        self.sessions[sIdx].messages[mIdx] = ChatMessage(id: id, role: .error, text: errorMsg)
                    } else {
                        self.sessions[sIdx].messages.append(ChatMessage(role: .error, text: errorMsg))
                    }

                case .quotaExceeded:
                    self.sessions[sIdx].isWaiting = false
                    if self.cancelledSessions.remove(sessionID) != nil {
                        self.sessions[sIdx].messages.removeAll { $0.role == .assistant && $0.text.isEmpty }
                        break
                    }
                    self.sessions[sIdx].messages.removeAll { $0.role == .assistant && $0.text.isEmpty }
                    self.sessions[sIdx].messages.append(ChatMessage(
                        role: .error,
                        text: "Usage limit reached. Send again when you're ready to retry."
                    ))
                }
            }
        }
        self.turnTasks[sessionID] = task
    }

    /// Stops the in-flight turn for a session: kills the CLI subprocess and tears down the task.
    @MainActor
    private func stop(sessionID: UUID) {
        guard let index = self.sessions.firstIndex(where: { $0.id == sessionID }), self.sessions[index].isWaiting
        else { return }

        self.cancelledSessions.insert(sessionID)
        let service = self.sessions[index].service
        Task { await service.cancel() }
        self.turnTasks[sessionID]?.cancel()
        self.turnTasks[sessionID] = nil
        self.sessions[index].isWaiting = false
    }

    private func addSession() {
        let session = ChatSession(
            index: (self.sessions.map(\.index).max() ?? 0) + 1,
            messages: [],
            history: ChatHistoryStore.load()
        )
        self.sessions.append(session)
        withAnimation(.easeInOut(duration: 0.15)) { self.selectedID = session.id }
    }

    private func closeSession(_ id: UUID) {
        guard self.sessions.count > 1,
              let idx = self.sessions.firstIndex(where: { $0.id == id })
        else { return }
        self.turnTasks[id]?.cancel()
        self.turnTasks[id] = nil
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
        .offset(y: (self.appeared || self.reduceMotion) ? 0 : 4)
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
                            withAnimation(.easeInOut(duration: 0.15)) { self.selectedID = session.id }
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
        }
        .buttonStyle(.plain)
        .foregroundStyle(self.isHovered ? AnyShapeStyle(.secondary) : AnyShapeStyle(.tertiary))
        .help("New Chat Session")
        .accessibilityLabel("New chat session")
        .onHover { self.isHovered = $0 }
    }
}

private struct SessionTab: View {

    let label: String
    let isSelected: Bool
    let canClose: Bool
    let onSelect: () -> Void
    let onClose: () -> Void

    @State private var isHovered = false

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
                Color.clear.frame(width: 14, height: 14)
            }
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 5)
        .background(
            RoundedRectangle(cornerRadius: 7, style: .continuous)
                .fill(.tint.opacity(self.isSelected ? 0.18 : 0))
                .animation(.easeInOut(duration: 0.15), value: self.isSelected)
        )
        .overlay(
            RoundedRectangle(cornerRadius: 7, style: .continuous)
                .strokeBorder(.tint.opacity(self.isSelected ? 0.30 : 0), lineWidth: 1)
                .animation(.easeInOut(duration: 0.15), value: self.isSelected)
        )
        .contentShape(RoundedRectangle(cornerRadius: 7, style: .continuous))
        .onTapGesture(perform: self.onSelect)
        .onHover { self.isHovered = $0 }
    }
}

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
        .accessibilityLabel("Close chat session")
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
                    .scaleEffect((self.reduceMotion || self.phase != i) ? 1 : 1.15)
                    .animation(.easeInOut(duration: 0.3), value: self.phase)
            }
        }
        .onReceive(self.timer) { _ in
            guard !self.reduceMotion else { return }
            self.phase = (self.phase + 1) % 3
        }
        .accessibilityLabel("Claude is thinking")
    }
}

private struct MessageRow: View {

    let message: ChatMessage
    let isLast: Bool
    var isWaiting: Bool = false

    @State private var isHovered = false
    @State private var justCopiedMessage = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        switch self.message.role {
        case .user:
            VStack(alignment: .leading, spacing: 0) {
                ChatMessageContentView(
                    text: self.message.text,
                    font: .system(size: 13),
                    foregroundStyle: AnyShapeStyle(.primary)
                )
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, 11)
                .padding(.vertical, 9)
                .background(
                    RoundedRectangle(cornerRadius: 6, style: .continuous)
                        .fill(Color.primary.opacity(0.06))
                )

                if self.isHovered || self.justCopiedMessage {
                    HStack(spacing: 10) {
                        Spacer()
                        Button { self.copyMessage() } label: {
                            Image(systemName: self.justCopiedMessage ? "checkmark" : "doc.on.doc")
                        }
                        .help("Copy message")
                        .accessibilityLabel("Copy message")
                    }
                    .buttonStyle(.plain)
                    .imageScale(.small)
                    .foregroundStyle(.tertiary)
                    .padding(.horizontal, 10)
                    .padding(.top, 4)
                    .transition(.opacity)
                }
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 3)
            .animation(.easeInOut(duration: 0.12), value: self.isHovered)
            .onHover { self.isHovered = $0 }
            .id(self.message.id)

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
                    ChatMessageContentView(
                        text: self.message.text,
                        font: .system(size: 13),
                        foregroundStyle: AnyShapeStyle(.primary)
                    )
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, 10)
                    .padding(.top, 10)
                    .padding(.bottom, 6)
                }

                if !self.message.text.isEmpty && (self.isLast || self.isHovered) {
                    HStack(spacing: 10) {
                        Spacer()
                        Button { self.copyMessage() } label: {
                            Image(systemName: self.justCopiedMessage ? "checkmark" : "doc.on.doc")
                        }
                        .help("Copy message")
                        .accessibilityLabel("Copy message")
                    }
                    .buttonStyle(.plain)
                    .imageScale(.small)
                    .foregroundStyle(.tertiary)
                    .padding(.horizontal, 10)
                    .padding(.bottom, 6)
                    .transition(.opacity)
                }
            }
            .animation(.easeInOut(duration: 0.15), value: self.isHovered)
            .onHover { self.isHovered = $0 }
            .id(self.message.id)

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
                    .textSelection(.enabled)
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 7)
        }
    }

    private func copyMessage() {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(self.message.text, forType: .string)
        withAnimation(self.reduceMotion ? nil : .easeInOut(duration: 0.12)) { self.justCopiedMessage = true }
        Task {
            try? await Task.sleep(for: .seconds(1.2))
            await MainActor.run {
                withAnimation(self.reduceMotion ? nil : .easeInOut(duration: 0.12)) { self.justCopiedMessage = false }
            }
        }
    }
}


// MARK: - Tool Activity Row

private struct ToolActivityRow: View {

    let message: ChatMessage
    @State private var appeared = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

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

    /// The tool summary with trailing diff counts (`+N −M`) tinted, so an edit's impact reads at a glance.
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
                Text("·").font(.system(size: 11)).foregroundStyle(.quaternary)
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
        .animation(.easeInOut(duration: 0.2), value: self.message.toolResult)
        .accessibilityElement(children: .combine)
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
    var history: [String] = []
    let onSend: () -> Void
    var onStop: () -> Void = {}
    var isWaiting: Bool = false
    var usage: ClaudeUsage?

    @State private var isFocused = false
    @State private var isExpanded = false
    @State private var isExpandHovered = false
    @State private var historyCursor: Int?
    @State private var stashedDraft: String = ""
    @State private var inputHeight: CGFloat = 0

    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var isEmpty: Bool { self.draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
    private var canSend: Bool { !self.isEmpty && !self.isWaiting }

    private let accent = Color.accentColor
    private var onAccent: Color { .white }

    private var textNSColor: NSColor { .labelColor }

    private var minInputHeight: CGFloat { self.isExpanded ? 200 : 22 }
    private var maxInputHeight: CGFloat { self.isExpanded ? 420 : 132 }

    private var showsHint: Bool { self.history.isEmpty && !self.isWaiting }
    private var showsStatusLine: Bool { self.isWaiting || self.usage != nil }

    // MARK: History recall (↑ / ↓)

    private func recallPreviousHistory() -> Bool {
        guard !self.history.isEmpty else { return false }
        if self.historyCursor == nil {
            self.stashedDraft = self.draft
            self.historyCursor = self.history.count - 1
        } else {
            self.historyCursor = max(0, (self.historyCursor ?? 0) - 1)
        }
        if let cursor = self.historyCursor { self.draft = self.history[cursor] }
        return true
    }

    private func recallNextHistory() -> Bool {
        guard let cursor = self.historyCursor else { return false }
        if cursor < self.history.count - 1 {
            self.historyCursor = cursor + 1
            self.draft = self.history[cursor + 1]
        } else {
            self.historyCursor = nil
            self.draft = self.stashedDraft
        }
        return true
    }

    /// Esc: stop a streaming turn, else clear a non-empty draft, else let it pass (resign focus).
    private func handleEscape() -> Bool {
        if self.isWaiting { self.onStop(); return true }
        if !self.draft.isEmpty { self.draft = ""; self.historyCursor = nil; return true }
        return false
    }

    var body: some View {
        VStack(spacing: 0) {
            HStack(alignment: .top, spacing: 6) {
                ChatInputTextView(
                    text: self.$draft,
                    height: self.$inputHeight,
                    isFocused: self.$isFocused,
                    placeholder: "Message Claude — ⏎ send, ⇧⏎ newline",
                    font: .monospacedSystemFont(ofSize: 11, weight: .regular),
                    textColor: self.textNSColor,
                    minHeight: self.minInputHeight,
                    maxHeight: self.maxInputHeight,
                    onSubmit: { if self.canSend { self.onSend() } },
                    onArrowUpAtTop: self.recallPreviousHistory,
                    onArrowDownAtBottom: self.recallNextHistory,
                    onEscape: self.handleEscape
                )
                .frame(height: max(self.inputHeight, self.minInputHeight))
                .animation(self.reduceMotion ? nil : .easeOut(duration: 0.12), value: self.inputHeight)
                .onChange(of: self.draft) { _, newValue in
                    if let cursor = self.historyCursor, cursor >= self.history.count || newValue != self.history[cursor] {
                        self.historyCursor = nil
                    }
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
                .accessibilityLabel(self.isExpanded ? "Collapse input" : "Expand input")
            }
            .padding(.horizontal, 10)
            .padding(.top, 8)
            .padding(.bottom, 6)
            .background(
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
                if self.showsHint {
                    Text("⏎ send · ⇧⏎ newline")
                        .font(.system(size: 10))
                        .foregroundStyle(.tertiary)
                        .transition(.opacity)
                        .allowsHitTesting(false)
                }
                Spacer()

                Button(action: self.isWaiting ? self.onStop : self.onSend) {
                    ZStack {
                        if self.isWaiting {
                            Image(systemName: "stop.fill")
                                .font(.system(size: 9, weight: .bold))
                                .foregroundStyle(self.onAccent)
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
                            .fill((self.canSend || self.isWaiting) ? AnyShapeStyle(self.accent) : AnyShapeStyle(Color.primary.opacity(0.08)))
                            .animation(.easeInOut(duration: 0.15), value: self.canSend)
                    )
                }
                .buttonStyle(PressScaleButtonStyle())
                .disabled(!self.canSend && !self.isWaiting)
                .help(self.isWaiting ? "Stop" : "Send")
                .accessibilityLabel(self.isWaiting ? "Stop generating" : "Send message")
                .animation(self.reduceMotion ? nil : .easeInOut(duration: 0.15), value: self.isWaiting)
            }
            .buttonStyle(.plain)
            .imageScale(.small)
            .foregroundStyle(.secondary)
            .padding(.horizontal, 10)
            .padding(.top, 6)
            .padding(.bottom, self.showsStatusLine ? 2 : 8)
            .animation(self.reduceMotion ? nil : .easeInOut(duration: 0.2), value: self.showsHint)

            if self.showsStatusLine {
                ContextStatusLine(usage: self.usage, isWaiting: self.isWaiting)
            }
        }
    }
}


// MARK: - Context Status Line

/// A compact, muted one-line readout under the chat input: a mini context-fill gauge, the
/// `ctx 48k / 200k · 24%` figure, and the accumulated session cost. Best-effort and lazy.
private struct ContextStatusLine: View {

    let usage: ClaudeUsage?
    var isWaiting: Bool = false

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var pulse = false

    private let accent = Color.accentColor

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

    private var gauge: some View {
        let fraction = self.usage?.fraction ?? 0
        return ZStack(alignment: .leading) {
            Capsule().fill(Color.primary.opacity(0.1)).frame(width: 34, height: 4)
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

    private static func tokens(_ count: Int) -> String {
        if count >= 1_000_000 { return String(format: "%.1fM", Double(count) / 1_000_000) }
        if count >= 1_000 { return "\(Int((Double(count) / 1_000).rounded()))k" }
        return "\(count)"
    }
}
#endif
