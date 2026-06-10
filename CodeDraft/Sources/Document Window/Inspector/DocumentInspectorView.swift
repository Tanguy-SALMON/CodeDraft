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


// MARK: - Models

private enum MessageRole { case user, assistant, thinking }

private struct ChatMessage: Identifiable {

    let id = UUID()
    var role: MessageRole
    var text: String
}

private struct ChatSession: Identifiable {

    let id = UUID()
    var index: Int
    var label: String { "Chat \(self.index)" }
    var messages: [ChatMessage]
}


// MARK: - Main View

struct DocumentInspectorView: View, HostedPaneView {

    var document: DataDocument?
    var isPresented: Bool = false

    @State private var sessions: [ChatSession]
    @State private var selectedID: UUID
    @State private var draft: String = ""


    init(document: DataDocument? = nil, isPresented: Bool = false) {

        self.document = document
        self.isPresented = isPresented
        let first = ChatSession(index: 1, messages: [
            ChatMessage(role: .user,      text: "hello"),
            ChatMessage(role: .assistant, text: "Hello! How can I help you today?"),
            ChatMessage(role: .user,      text: "Cava?"),
            ChatMessage(role: .thinking,  text: "Thinking"),
            ChatMessage(role: .assistant, text: "Ça va bien, merci ! Et toi ?"),
        ])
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
                        ForEach(Array(self.currentSession.messages.enumerated()), id: \.element.id) { index, message in
                            MessageRow(
                                message: message,
                                isLast: index == self.currentSession.messages.count - 1
                            )
                        }
                        Color.clear.frame(height: 12).id("bottom")
                    }
                }
                .onChange(of: self.currentSession.messages.count) {
                    withAnimation(.easeOut(duration: 0.15)) { proxy.scrollTo("bottom") }
                }
            }

            Divider()

            InputArea(draft: self.$draft, onSend: {})
        }
    }


    private func addSession() {

        let session = ChatSession(
            index: (self.sessions.map(\.index).max() ?? 0) + 1,
            messages: []
        )
        self.sessions.append(session)
        self.selectedID = session.id
    }


    private func closeSession(_ id: UUID) {

        guard self.sessions.count > 1,
              let idx = self.sessions.firstIndex(where: { $0.id == id })
        else { return }
        self.sessions.remove(at: idx)
        if self.selectedID == id {
            self.selectedID = self.sessions[min(idx, self.sessions.count - 1)].id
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
            HStack(spacing: 0) {
                ForEach(self.sessions) { session in
                    SessionTab(
                        label: session.label,
                        isSelected: session.id == self.selectedID,
                        canClose: self.sessions.count > 1,
                        onSelect: { self.selectedID = session.id },
                        onClose: { self.onClose(session.id) }
                    )
                }

                Button(action: self.onAdd) {
                    Image(systemName: "plus")
                        .imageScale(.small)
                        .frame(width: 28, height: 28)
                }
                .buttonStyle(.plain)
                .foregroundStyle(.tertiary)
                .help("New Chat Session")

                Spacer(minLength: 0)
            }
        }
        .frame(height: 30)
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

            if self.canClose && (self.isSelected || self.isHovered) {
                Button(action: self.onClose) {
                    Image(systemName: "xmark")
                        .imageScale(.small)
                        .frame(width: 12, height: 12)
                }
                .buttonStyle(.plain)
                .foregroundStyle(.tertiary)
            } else if self.canClose {
                Color.clear.frame(width: 12, height: 12)
            }
        }
        .padding(.horizontal, 8)
        .frame(height: 30)
        .background(self.isSelected ? Color.primary.opacity(0.06) : Color.clear)
        .contentShape(Rectangle())
        .onTapGesture(perform: self.onSelect)
        .onHover { self.isHovered = $0 }
    }
}


// MARK: - Message Row

private struct MessageRow: View {

    let message: ChatMessage
    let isLast: Bool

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
                    Text(self.message.text)
                        .font(.system(size: 13))
                        .foregroundStyle(.primary)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(.horizontal, 10)
                        .padding(.top, 10)
                        .padding(.bottom, 6)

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
                    }
                }
                .onHover { self.isHovered = $0 }
        }
    }
}


// MARK: - Input Area

private struct InputArea: View {

    @Binding var draft: String
    let onSend: () -> Void

    private var isEmpty: Bool { self.draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }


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
                .lineLimit(1...8)

                Button {} label: {
                    Image(systemName: "arrow.up.left.and.arrow.down.right")
                        .imageScale(.small)
                        .foregroundStyle(.tertiary)
                }
                .buttonStyle(.plain)
                .padding(.top, 1)
            }
            .padding(.horizontal, 10)
            .padding(.top, 8)
            .padding(.bottom, 6)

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
                    Image(systemName: "arrow.up")
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(self.isEmpty ? Color.secondary : Color.white)
                        .frame(width: 20, height: 20)
                        .background(
                            Circle()
                                .fill(self.isEmpty ? Color.primary.opacity(0.08) : Color.accentColor)
                        )
                }
                .disabled(self.isEmpty)
            }
            .buttonStyle(.plain)
            .imageScale(.small)
            .foregroundStyle(.secondary)
            .padding(.horizontal, 10)
            .padding(.bottom, 8)
        }
    }
}


// MARK: - Preview

#Preview(traits: .fixedLayout(width: 240, height: 480)) {
    DocumentInspectorView(isPresented: true)
}
