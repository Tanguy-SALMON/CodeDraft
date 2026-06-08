//
//  StatusMenuView.swift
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

struct StatusMenuView: View {

    // MARK: Data

    var favorites: [FavoriteFile]
    var recentURLs: [URL]

    // MARK: Callbacks

    var onNewDraft: () -> Void
    var onOpen: () -> Void
    var onOpenFavorite: (URL) -> Void
    var onRemoveFavorite: (URL) -> Void
    var onAddCurrentFile: () -> Void
    var canAddCurrentFile: Bool
    var onOpenRecent: (URL) -> Void
    var onSettings: () -> Void
    var onQuit: () -> Void
    var onDismiss: () -> Void

    // MARK: State

    @State private var hoveredItem: String? = nil
    @State private var removalMode: Bool = false


    // MARK: Body

    var body: some View {

        VStack(spacing: 0) {

            // ── Top section ──────────────────────────────────────────────────
            menuRow(id: "new-draft", title: "New Draft") {
                onDismiss()
                onNewDraft()
            }
            menuRow(id: "open", title: "Open…") {
                onDismiss()
                onOpen()
            }

            // ── Favorites section ────────────────────────────────────────────
            menuSeparator()

            // Header
            HStack(spacing: 4) {
                Image(systemName: "star.fill")
                    .foregroundStyle(.yellow)
                    .font(.system(size: 11))
                Text("Favorites")
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
                Spacer()
                Button(removalMode ? "Done" : "Remove…") {
                    removalMode.toggle()
                }
                .font(.system(size: 11))
                .foregroundStyle(Color.accentColor)
                .buttonStyle(.plain)
            }
            .padding(.horizontal, 12)
            .padding(.top, 6)
            .padding(.bottom, 2)
            .frame(maxWidth: .infinity, alignment: .leading)

            if favorites.isEmpty && !removalMode {
                HStack {
                    Text("No Favorites Yet")
                        .foregroundStyle(.tertiary)
                    Spacer()
                }
                .padding(.horizontal, 12)
                .padding(.vertical, 5)
            } else if removalMode {
                ForEach(favorites) { favorite in
                    let id = "remove-\(favorite.url.absoluteString)"
                    Button {
                        onRemoveFavorite(favorite.url)
                        if favorites.count <= 1 { removalMode = false }
                        onDismiss()
                    } label: {
                        HStack {
                            Text("Remove \"\(favorite.displayName)\"")
                                .foregroundStyle(Color.red)
                            Spacer()
                        }
                        .padding(.horizontal, 12)
                        .padding(.vertical, 5)
                        .background(
                            RoundedRectangle(cornerRadius: 4)
                                .fill(hoveredItem == id ? Color.primary.opacity(0.1) : Color.clear)
                        )
                    }
                    .buttonStyle(.plain)
                    .onHover { inside in hoveredItem = inside ? id : nil }
                }
            } else {
                ForEach(favorites) { favorite in
                    let id = "fav-\(favorite.url.absoluteString)"
                    menuRow(id: id, title: favorite.displayName) {
                        onDismiss()
                        onOpenFavorite(favorite.url)
                    }
                }
            }

            // "Add Current File" row
            let addId = "add-current"
            Button {
                onDismiss()
                onAddCurrentFile()
            } label: {
                HStack {
                    Text("Add Current File")
                        .foregroundStyle(canAddCurrentFile ? Color.primary : Color.secondary)
                    Spacer()
                    Text("⇧⌘B")
                        .font(.system(size: 10))
                        .foregroundStyle(.secondary)
                }
                .padding(.horizontal, 12)
                .padding(.vertical, 5)
                .background(
                    RoundedRectangle(cornerRadius: 4)
                        .fill(canAddCurrentFile && hoveredItem == addId ? Color.primary.opacity(0.1) : Color.clear)
                )
            }
            .buttonStyle(.plain)
            .disabled(!canAddCurrentFile)
            .onHover { inside in hoveredItem = inside ? addId : nil }

            // ── Previous Files section ───────────────────────────────────────
            menuSeparator()

            sectionHeader("Previous Files")

            if recentURLs.isEmpty {
                HStack {
                    Text("No Previous Files")
                        .foregroundStyle(.tertiary)
                    Spacer()
                }
                .padding(.horizontal, 12)
                .padding(.vertical, 5)
            } else {
                ForEach(Array(recentURLs.prefix(10)), id: \.absoluteString) { url in
                    let id = "recent-\(url.absoluteString)"
                    menuRow(id: id, title: url.lastPathComponent) {
                        onDismiss()
                        onOpenRecent(url)
                    }
                }
            }

            // ── Bottom section ───────────────────────────────────────────────
            menuSeparator()

            menuRow(id: "settings", title: "Settings…") {
                onDismiss()
                onSettings()
            }

            menuSeparator()

            menuRow(id: "quit", title: "Quit CodeDraft") {
                onQuit()
            }
        }
        .frame(width: 240)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 8))
        .themeAccentTint()
    }


    // MARK: Private Helpers

    @ViewBuilder
    private func menuRow(id: String, title: String, action: @escaping () -> Void) -> some View {

        Button(action: action) {
            HStack {
                Text(title)
                    .foregroundStyle(Color.primary)
                Spacer()
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 5)
            .background(
                RoundedRectangle(cornerRadius: 4)
                    .fill(hoveredItem == id ? Color.primary.opacity(0.1) : Color.clear)
            )
        }
        .buttonStyle(.plain)
        .onHover { inside in hoveredItem = inside ? id : nil }
    }

    @ViewBuilder
    private func sectionHeader(_ title: String) -> some View {

        Text(title)
            .font(.system(size: 11))
            .foregroundStyle(.secondary)
            .padding(.horizontal, 12)
            .padding(.top, 6)
            .padding(.bottom, 2)
            .frame(maxWidth: .infinity, alignment: .leading)
    }

    @ViewBuilder
    private func menuSeparator() -> some View {

        Divider()
            .padding(.vertical, 3)
    }
}
