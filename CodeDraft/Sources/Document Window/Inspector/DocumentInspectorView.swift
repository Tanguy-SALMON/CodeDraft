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

private struct ChatSession: Identifiable {

    let id = UUID()
    var index: Int
    var label: String { "Chat \(self.index)" }
}


// MARK: - Main View

struct DocumentInspectorView: View, HostedPaneView {

    var document: DataDocument?
    var isPresented: Bool = false

    @State private var sessions: [ChatSession] = [ChatSession(index: 1)]
    @State private var selectedID: UUID = UUID()

    init(document: DataDocument? = nil, isPresented: Bool = false) {

        self.document = document
        self.isPresented = isPresented
        let first = ChatSession(index: 1)
        self._sessions = State(initialValue: [first])
        self._selectedID = State(initialValue: first.id)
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

            ChatSessionView()
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }


    private func addSession() {

        let session = ChatSession(index: (self.sessions.map(\.index).max() ?? 0) + 1)
        self.sessions.append(session)
        self.selectedID = session.id
    }


    private func closeSession(_ id: UUID) {

        guard self.sessions.count > 1 else { return }
        guard let idx = self.sessions.firstIndex(where: { $0.id == id }) else { return }
        self.sessions.remove(at: idx)
        if self.selectedID == id {
            let newIdx = min(idx, self.sessions.count - 1)
            self.selectedID = self.sessions[newIdx].id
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
                .foregroundStyle(.secondary)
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
                .lineLimit(1)

            if self.canClose && (self.isSelected || self.isHovered) {
                Button(action: self.onClose) {
                    Image(systemName: "xmark")
                        .imageScale(.small)
                        .frame(width: 14, height: 14)
                }
                .buttonStyle(.plain)
                .foregroundStyle(.secondary)
            } else if self.canClose {
                Color.clear.frame(width: 14, height: 14)
            }
        }
        .padding(.horizontal, 8)
        .frame(height: 30)
        .background(self.isSelected ? Color.primary.opacity(0.08) : Color.clear)
        .contentShape(Rectangle())
        .onTapGesture(perform: self.onSelect)
        .onHover { self.isHovered = $0 }
    }
}


// MARK: - Session Content

private struct ChatSessionView: View {

    var body: some View {

        VStack {
            Spacer()

            VStack(spacing: 16) {
                Text("Choose one of the options below\nto use the Agent Panel")
                    .multilineTextAlignment(.center)
                    .foregroundStyle(.secondary)
                    .font(.system(size: 13))

                VStack(spacing: 0) {
                    Button {
                    } label: {
                        HStack {
                            Text("New Conversation")
                            Spacer()
                            Text("⌘ N")
                                .foregroundStyle(.tertiary)
                        }
                        .frame(maxWidth: .infinity)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .font(.system(size: 14, weight: .medium))
                    .padding(.vertical, 8)
                    .padding(.horizontal, 12)

                    Divider()
                        .padding(.horizontal, 12)

                    Text("or")
                        .foregroundStyle(.tertiary)
                        .font(.system(size: 12))
                        .padding(.vertical, 6)

                    Divider()
                        .padding(.horizontal, 12)

                    Button {
                    } label: {
                        Text("Open History")
                            .frame(maxWidth: .infinity)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .font(.system(size: 14, weight: .medium))
                    .padding(.vertical, 8)
                    .padding(.horizontal, 12)
                }
            }
            .padding(.horizontal, 24)

            Spacer()
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}


// MARK: - Preview

#Preview(traits: .fixedLayout(width: 240, height: 400)) {
    DocumentInspectorView(isPresented: true)
}
