//
//  ChangeMarkerRevertView.swift
//
//  CodeDraft
//  https://coteditor.com
//
//  Created by Tanguy Salmon on 2026-06-12.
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

/// The popover shown when the user clicks a change marker in the gutter: it names the change, shows
/// the saved text it would restore, and offers a one-click, undoable revert of just that hunk.
struct ChangeMarkerRevertView: View {

    enum Kind { case added, modified, deleted }


    let kind: Kind
    /// For `.modified`, the saved line; for `.deleted`, the removed text; `nil` for `.added`.
    let oldText: String?
    let accentColor: Color
    let onRevert: () -> Void

    @State private var appeared = false


    private var title: String {

        switch self.kind {
            case .added: String(localized: "Added line")
            case .modified: String(localized: "Modified line")
            case .deleted: String(localized: "Removed lines")
        }
    }


    private var symbolName: String {

        switch self.kind {
            case .added: "plus.circle.fill"
            case .modified: "pencil.circle.fill"
            case .deleted: "minus.circle.fill"
        }
    }


    private var tint: Color {

        switch self.kind {
            case .added: Color(.sRGB, red: 0.32, green: 0.77, blue: 0.46, opacity: 1)
            case .modified: Color(.sRGB, red: 0.30, green: 0.62, blue: 0.94, opacity: 1)
            case .deleted: Color(.sRGB, red: 0.91, green: 0.35, blue: 0.35, opacity: 1)
        }
    }


    var body: some View {

        VStack(alignment: .leading, spacing: 9) {
            HStack(spacing: 6) {
                Image(systemName: self.symbolName)
                    .foregroundStyle(self.tint)
                    .imageScale(.medium)
                Text(self.title)
                    .font(.system(size: 12, weight: .semibold))
                Spacer(minLength: 16)
            }

            if let oldText, !oldText.isEmpty {
                ScrollView {
                    Text(oldText)
                        .font(.system(size: 11, design: .monospaced))
                        .foregroundStyle(.secondary)
                        .textSelection(.enabled)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
                .frame(maxHeight: 116)
                .padding(7)
                .background(
                    RoundedRectangle(cornerRadius: 5, style: .continuous)
                        .fill(Color.primary.opacity(0.05))
                )
            } else if self.kind == .added {
                Text("Reverting removes this line.")
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
            }

            Button(action: {
                withAnimation(.easeOut(duration: 0.12)) { self.appeared = false }
                self.onRevert()
            }) {
                HStack(spacing: 5) {
                    Image(systemName: "arrow.uturn.backward")
                    Text("Revert this change")
                }
                .font(.system(size: 11, weight: .medium))
                .frame(maxWidth: .infinity)
            }
            .buttonStyle(.borderedProminent)
            .controlSize(.small)
            .tint(self.accentColor)
        }
        .padding(12)
        .frame(width: 248)
        .opacity(self.appeared ? 1 : 0)
        .scaleEffect(self.appeared ? 1 : 0.97, anchor: .leading)
        .onAppear {
            withAnimation(.spring(response: 0.3, dampingFraction: 0.82)) {
                self.appeared = true
            }
        }
    }
}
