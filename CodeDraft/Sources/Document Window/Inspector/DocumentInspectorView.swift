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
    var usage: ClaudeUsage?
    /// The unsent draft, kept per-tab so switching chats never loses a half-written message.
    var draft: String = ""
    /// Previously-sent prompts, newest last — drives ↑/↓ shell-style history recall in the input.
    var history: [String] = []
    /// Whether this tab has a turn in flight (per-session so tabs stream independently).
    var isWaiting: Bool = false
    /// When the CLI reported a usage/quota limit, the time it resets — drives the countdown banner
    /// and the scheduled auto-resume. `nil` whenever the session is clear.
    var quotaResetAt: Date?
    /// The prompt to automatically re-send once the quota resets.
    var pendingResumePrompt: String?
    /// Consecutive auto-resumes that hit the limit again — bounds retries so a persistent
    /// limit can't loop forever. Reset to 0 on any successful turn or manual action.
    var quotaRetries: Int = 0
    let service = ClaudeService()
}


// MARK: - Main View

struct DocumentInspectorView: View, HostedPaneView {

    var document: DataDocument?
    var isPresented: Bool = false

    @State private var sessions: [ChatSession]
    @State private var selectedID: UUID
    /// The in-flight turn task per session, kept so Stop / Esc can cancel it.
    @State private var turnTasks: [UUID: Task<Void, Never>] = [:]
    /// Scheduled auto-resume task per session (fires when a quota limit resets); cancellable.
    @State private var resumeTasks: [UUID: Task<Void, Never>] = [:]
    /// Bound auto-resume so a persistent quota limit fails cleanly instead of looping forever.
    private static let maxQuotaRetries = 2
    /// Never schedule a resume further out than this — guards against a misparsed reset time.
    private static let maxResumeWait: TimeInterval = 6 * 3600
    /// Sessions whose turn the user explicitly stopped, so the terminal "exited" error is suppressed.
    @State private var cancelledSessions: Set<UUID> = []

    @Environment(\.accessibilityReduceMotion) private var reduceMotion


    init(document: DataDocument? = nil, isPresented: Bool = false) {

        self.document = document
        self.isPresented = isPresented
        let first = ChatSession(index: 1, messages: [], history: ChatHistoryStore.load())
        self._sessions = State(initialValue: [first])
        self._selectedID = State(initialValue: first.id)
    }


    private var currentSession: ChatSession {

        self.sessions.first(where: { $0.id == self.selectedID }) ?? self.sessions[0]
    }


    /// A write-through binding to the selected session's draft, so each tab edits its own message.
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
                            EmptyStateView()
                                .transition(.opacity)
                        } else {
                            ForEach(Array(self.currentSession.messages.enumerated()), id: \.element.id) { index, message in
                                let isLast = index == self.currentSession.messages.count - 1
                                MessageRow(
                                    message: message,
                                    isLast: isLast,
                                    isWaiting: self.currentSession.isWaiting && isLast && message.role == .assistant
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

            if let resetAt = self.currentSession.quotaResetAt {
                QuotaBanner(
                    resetAt: resetAt,
                    onResumeNow: { self.resumeNow(sessionID: self.selectedID) },
                    onCancel: { self.cancelResume(sessionID: self.selectedID) }
                )
                .transition(self.reduceMotion ? .opacity : .move(edge: .bottom).combined(with: .opacity))
            }

            InputArea(
                draft: self.currentDraftBinding,
                history: self.currentSession.history,
                onSend: { self.send() },
                onStop: { self.stop(sessionID: self.selectedID) },
                isWaiting: self.currentSession.isWaiting,
                usage: self.currentSession.usage
            )
            // per-session identity so the input's local state (history cursor, draft height, expand,
            // focus) resets cleanly on every tab switch instead of bleeding between chats
            .id(self.selectedID)
        }
        .themeBackground()
        .themeAccentTint()
        .animation(self.reduceMotion ? nil : .easeOut(duration: 0.22), value: self.currentSession.quotaResetAt)
    }


    @MainActor
    private func send(sessionID targetID: UUID? = nil) {

        let resolvedID = targetID ?? self.selectedID
        guard let sessionIndex = self.sessions.firstIndex(where: { $0.id == resolvedID }) else { return }
        let text = self.sessions[sessionIndex].draft.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty, !self.sessions[sessionIndex].isWaiting else { return }

        let sessionID = self.sessions[sessionIndex].id
        let service = self.sessions[sessionIndex].service

        // sending supersedes any pending quota auto-resume for this session
        self.cancelResume(sessionID: sessionID)

        self.sessions[sessionIndex].draft = ""
        self.sessions[sessionIndex].isWaiting = true
        // record the prompt for ↑/↓ history recall (drop consecutive duplicates)
        if self.sessions[sessionIndex].history.last != text {
            self.sessions[sessionIndex].history.append(text)
        }
        // persist to the shared on-disk history so recall survives relaunches/rebuilds
        ChatHistoryStore.append(text)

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

        let task = Task { @MainActor in
            defer { self.turnTasks[sessionID] = nil }
            // Flush unsaved editor changes so Claude edits the latest on-disk content.
            if let document, fileURL != nil, document.isDocumentEdited {
                await Self.flush(document)
            }

            // The change markers are baked from `preTurn` after the turn reconciles (see `reconcile`),
            // so only Claude's lines light up — the live baseline stays at the last save.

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
                        self.sessions[sIdx].isWaiting = false
                        self.sessions[sIdx].quotaRetries = 0   // a clean turn ends the quota episode
                        self.cancelledSessions.remove(sessionID)
                        // drop empty placeholder bubbles (e.g. when Claude led with a tool)
                        self.sessions[sIdx].messages.removeAll { $0.role == .assistant && $0.text.isEmpty }
                        // reconcile Claude's on-disk edits into the buffer as one undoable step
                        if let document, let fileURL, let preTurn {
                            Self.reconcile(document: document, fileURL: fileURL, preTurn: preTurn)
                        }

                    case .failed(let errorMsg):
                        self.sessions[sIdx].isWaiting = false
                        // a user-initiated Stop kills the subprocess, which surfaces as a non-zero exit
                        // "error" — swallow it and tidy the empty placeholder instead of showing a scary row
                        if self.cancelledSessions.remove(sessionID) != nil {
                            self.sessions[sIdx].messages.removeAll { $0.role == .assistant && $0.text.isEmpty }
                            break
                        }
                        if let id = currentAssistantID,
                           let mIdx = self.sessions[sIdx].messages.firstIndex(where: { $0.id == id }),
                           self.sessions[sIdx].messages[mIdx].text.isEmpty
                        {
                            self.sessions[sIdx].messages[mIdx] = ChatMessage(id: id, role: .error, text: errorMsg)
                        } else {
                            self.sessions[sIdx].messages.append(ChatMessage(role: .error, text: errorMsg))
                        }

                    case .quotaExceeded(let resetAt):
                        self.sessions[sIdx].isWaiting = false
                        // a user Stop that happens to surface as a quota-ish error: just tidy up
                        if self.cancelledSessions.remove(sessionID) != nil {
                            self.sessions[sIdx].messages.removeAll { $0.role == .assistant && $0.text.isEmpty }
                            break
                        }
                        // drop the empty placeholder bubble — the banner carries the state
                        self.sessions[sIdx].messages.removeAll { $0.role == .assistant && $0.text.isEmpty }
                        // a persistent limit must fail cleanly, not loop: stop after a bounded number of tries
                        guard self.sessions[sIdx].quotaRetries < Self.maxQuotaRetries else {
                            self.cancelResume(sessionID: sessionID)
                            self.sessions[sIdx].messages.append(ChatMessage(
                                role: .error,
                                text: "Usage limit still in effect after \(Self.maxQuotaRetries) attempts. Send again when you're ready to retry."
                            ))
                            break
                        }
                        self.sessions[sIdx].quotaRetries += 1
                        // no parsed time → retry in 5 minutes rather than guess wildly
                        let reset = resetAt ?? Date().addingTimeInterval(5 * 60)
                        self.sessions[sIdx].quotaResetAt = reset
                        self.sessions[sIdx].pendingResumePrompt = text
                        self.scheduleResume(sessionID: sessionID, at: reset, prompt: text)
                }
            }
        }
        self.turnTasks[sessionID] = task
    }

    /// Schedules an automatic re-send of `prompt` for `sessionID` once the quota resets.
    /// Cancellable (Stop, manual send, tab close); fires at most once.
    @MainActor
    private func scheduleResume(sessionID: UUID, at date: Date, prompt: String) {

        self.resumeTasks[sessionID]?.cancel()
        // clamp: at least 1s (so the banner shows), never beyond the cap (guards a misparsed time)
        let delay = min(Self.maxResumeWait, max(1, date.timeIntervalSinceNow))
        self.resumeTasks[sessionID] = Task { @MainActor in
            try? await Task.sleep(for: .seconds(delay))
            guard !Task.isCancelled else { return }
            guard let idx = self.sessions.firstIndex(where: { $0.id == sessionID }),
                  self.sessions[idx].pendingResumePrompt != nil,   // still pending (not cancelled)
                  !self.sessions[idx].isWaiting
            else { return }
            self.resumeTasks[sessionID] = nil
            self.sessions[idx].quotaResetAt = nil
            self.sessions[idx].pendingResumePrompt = nil
            self.sessions[idx].draft = prompt
            self.send(sessionID: sessionID)
        }
    }

    /// Cancels a scheduled auto-resume and clears the quota state for a session.
    @MainActor
    private func cancelResume(sessionID: UUID) {

        self.resumeTasks[sessionID]?.cancel()
        self.resumeTasks[sessionID] = nil
        if let idx = self.sessions.firstIndex(where: { $0.id == sessionID }) {
            self.sessions[idx].quotaResetAt = nil
            self.sessions[idx].pendingResumePrompt = nil
            self.sessions[idx].quotaRetries = 0   // explicit user action ends the quota episode
        }
    }

    /// Resumes the paused task immediately, without waiting for the quota reset.
    @MainActor
    private func resumeNow(sessionID: UUID) {

        guard let idx = self.sessions.firstIndex(where: { $0.id == sessionID }),
              let prompt = self.sessions[idx].pendingResumePrompt,
              !self.sessions[idx].isWaiting
        else { return }
        self.sessions[idx].draft = prompt
        self.send(sessionID: sessionID)   // send() cancels the pending resume + clears the quota state
    }


    /// Stops the in-flight turn for a session: kills the CLI subprocess and tears down the turn task.
    /// The terminal exit surfaces as a `.failed` event, which `send` swallows for cancelled sessions.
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
            messages: [],
            history: ChatHistoryStore.load()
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
        // a closed tab must not fire a scheduled auto-resume
        self.resumeTasks[id]?.cancel()
        self.resumeTasks[id] = nil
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


// MARK: - Quota Banner

/// Shown when the CLI hit its usage/quota limit: a live countdown to the reset, with the
/// task scheduled to auto-resume. The user can resume immediately or cancel the auto-resume.
private struct QuotaBanner: View {

    let resetAt: Date
    let onResumeNow: () -> Void
    let onCancel: () -> Void

    @Environment(\.accessibilityReduceMotion) private var reduceMotion


    var body: some View {

        // tick every second so the countdown stays live
        TimelineView(.periodic(from: .now, by: 1)) { context in
            let remaining = max(0, self.resetAt.timeIntervalSince(context.date))

            HStack(spacing: 11) {
                Image(systemName: "hourglass")
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(.orange)
                    .symbolEffect(.pulse, isActive: remaining > 0 && !self.reduceMotion)

                VStack(alignment: .leading, spacing: 2) {
                    Text("Usage limit reached")
                        .font(.system(size: 11.5, weight: .semibold))
                    Text(self.subtitle(remaining: remaining))
                        .font(.system(size: 10))
                        .foregroundStyle(.secondary)
                        .monospacedDigit()
                }

                Spacer(minLength: 8)

                Button(action: self.onResumeNow) {
                    Text("Resume now")
                        .font(.system(size: 10.5, weight: .semibold))
                        .padding(.horizontal, 10)
                        .padding(.vertical, 5)
                        .background(Capsule().fill(Color.orange.opacity(0.18)))
                        .foregroundStyle(.orange)
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Resume the paused task now")

                Button(action: self.onCancel) {
                    Image(systemName: "xmark")
                        .font(.system(size: 10, weight: .bold))
                        .foregroundStyle(.secondary)
                        .padding(5)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Cancel the automatic resume")
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 9)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(alignment: .leading) {
                ZStack(alignment: .leading) {
                    Color.orange.opacity(0.10)
                    Rectangle().fill(Color.orange).frame(width: 2.5)   // leading accent bar
                }
            }
            .accessibilityElement(children: .combine)
        }
    }

    /// "Auto-resuming at 3:45 PM · in 2:13" — both the clock target and the live countdown.
    private func subtitle(remaining: TimeInterval) -> String {

        guard remaining > 0 else { return "Resuming…" }
        let clock = self.resetAt.formatted(date: .omitted, time: .shortened)
        return "Auto-resuming at \(clock) · in \(Self.format(remaining))"
    }

    /// Formats a duration as `m:ss` (or `h:mm:ss` past an hour).
    private static func format(_ seconds: TimeInterval) -> String {

        let total = Int(seconds.rounded())
        let h = total / 3600, m = (total % 3600) / 60, s = total % 60
        return h > 0
            ? String(format: "%d:%02d:%02d", h, m, s)
            : String(format: "%d:%02d", m, s)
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
    /// Momentarily true after a successful copy — swaps button icon to checkmark (~1.2 s).
    @State private var justCopiedMessage = false

    @Environment(\.accessibilityReduceMotion) private var reduceMotion


    var body: some View {

        switch self.message.role {
            case .user:
                VStack(alignment: .leading, spacing: 0) {
                    MessageContentView(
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

                    // Hover copy affordance for user messages — keeps the action bar
                    // in its own HStack below the bubble so it never overlays the text,
                    // preserving drag-select through the entire message body.
                    if self.isHovered || self.justCopiedMessage {
                        HStack(spacing: 10) {
                            Spacer()
                            Button {
                                self.copyMessage()
                            } label: {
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
                // Key local @State to message.id so LazyVStack row reuse never leaks
                // hover/justCopied state from one message into another.
                .id(self.message.id)

            case .thinking:
                HStack(spacing: 5) {
                    Image(systemName: "lightbulb")
                        .imageScale(.small)
                    Text(self.message.text)
                        .font(.system(size: 12))
                        .textSelection(.enabled)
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
                        // Action bar kept in its own HStack BELOW the content — not as an overlay —
                        // so drag-select works through the entire message body unobstructed.
                        MessageContentView(
                            text: self.message.text,
                            font: .system(size: 13),
                            foregroundStyle: AnyShapeStyle(.primary)
                        )
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(.horizontal, 10)
                        .padding(.top, 10)
                        .padding(.bottom, 6)
                    }

                    if self.isLast || self.isHovered {
                        HStack(spacing: 10) {
                            Spacer()
                            // Copy whole message — wired stub (was empty body)
                            Button {
                                self.copyMessage()
                            } label: {
                                Image(systemName: self.justCopiedMessage ? "checkmark" : "doc.on.doc")
                            }
                            .help("Copy message")
                            .accessibilityLabel("Copy message")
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
                // Key local @State to message.id so LazyVStack row reuse never leaks state.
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


    /// Copies the raw message string to the system pasteboard and briefly shows
    /// a checkmark on the copy button. Newlines and indentation are preserved
    /// because we copy the String directly (not re-extracted from a rendered Text).
    private func copyMessage() {

        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(self.message.text, forType: .string)

        withAnimation(self.reduceMotion ? nil : .easeInOut(duration: 0.12)) {
            self.justCopiedMessage = true
        }

        Task {
            try? await Task.sleep(for: .seconds(1.2))
            await MainActor.run {
                withAnimation(self.reduceMotion ? nil : .easeInOut(duration: 0.12)) {
                    self.justCopiedMessage = false
                }
            }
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
    var history: [String] = []
    let onSend: () -> Void
    var onStop: () -> Void = {}
    var isWaiting: Bool = false
    var usage: ClaudeUsage?

    @State private var isFocused = false
    @State private var isExpanded = false
    @State private var isExpandHovered = false
    /// Where ↑/↓ history recall currently sits (`nil` = editing the live draft, not in history).
    @State private var historyCursor: Int?
    /// The live draft stashed when history recall begins, restored on ↓ past the newest entry.
    @State private var stashedDraft: String = ""
    @State private var inputHeight: CGFloat = 0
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

    /// The active theme's editor text color, so the input matches the editor (not the system label).
    private var textNSColor: NSColor {
        ((try? ThemeManager.shared.setting(name: self.themeName)) ?? Theme()).text.color
    }

    private var minInputHeight: CGFloat { self.isExpanded ? 200 : 22 }
    private var maxInputHeight: CGFloat { self.isExpanded ? 420 : 132 }

    /// Whether to show the keyboard hint — only until the user has sent their first message.
    private var showsHint: Bool { self.history.isEmpty && !self.isWaiting }


    // MARK: History recall (↑ / ↓)

    /// ↑ at the first line: recall the previous prompt. Returns whether it was consumed.
    private func recallPreviousHistory() -> Bool {

        guard !self.history.isEmpty else { return false }

        if self.historyCursor == nil {
            self.stashedDraft = self.draft           // remember the live draft to restore later
            self.historyCursor = self.history.count - 1
        } else {
            self.historyCursor = max(0, (self.historyCursor ?? 0) - 1)
        }
        if let cursor = self.historyCursor {
            self.draft = self.history[cursor]
        }
        return true
    }


    /// ↓ at the last line: walk back down the history, restoring the live draft past the newest entry.
    private func recallNextHistory() -> Bool {

        guard let cursor = self.historyCursor else { return false }

        if cursor < self.history.count - 1 {
            self.historyCursor = cursor + 1
            self.draft = self.history[cursor + 1]
        } else {
            self.historyCursor = nil
            self.draft = self.stashedDraft           // back to what was being typed
        }
        return true
    }


    /// Esc: stop a streaming turn, else clear a non-empty draft, else let it pass (resign focus).
    private func handleEscape() -> Bool {

        if self.isWaiting {
            self.onStop()
            return true
        }
        if !self.draft.isEmpty {
            self.draft = ""
            self.historyCursor = nil
            return true
        }
        return false
    }


    var body: some View {

        VStack(spacing: 0) {
            HStack(alignment: .top, spacing: 6) {
                // NSTextView-backed input: Enter sends, ⇧/⌥+Enter inserts a newline (caret on the new
                // line), ⌘↩ sends, ↑/↓ recall prompt history at the first/last line, Esc stops/clears.
                ChatInputTextView(
                    text: self.$draft,
                    height: self.$inputHeight,
                    isFocused: self.$isFocused,
                    placeholder: "Message Claude Agent — @ to include context, / for commands",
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
                    // leaving a recalled entry by editing it drops out of history-navigation mode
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
                // a quiet keyboard hint, retired once the user has sent their first message
                if self.showsHint {
                    Text("⏎ send · ⇧⏎ newline")
                        .font(.system(size: 10))
                        .foregroundStyle(.tertiary)
                        .transition(.opacity)
                        .allowsHitTesting(false)
                }

                Spacer()

                Text("Sonnet")
                    .font(.system(size: 11))
                    .foregroundStyle(.tertiary)

                Button(action: self.isWaiting ? self.onStop : self.onSend) {
                    ZStack {
                        if self.isWaiting {
                            // a Stop control while streaming — square glyph reads as "halt", matches Messages/Slack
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
            .padding(.top, 6)  // let the field border breathe above the toolbar row
            .padding(.bottom, self.showsStatusLine ? 2 : 8)
            .animation(self.reduceMotion ? nil : .easeInOut(duration: 0.2), value: self.showsHint)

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
