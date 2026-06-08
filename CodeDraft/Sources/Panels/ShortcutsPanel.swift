//
//  ShortcutsPanel.swift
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


// MARK: - Data Model

private struct ShortcutItem: Identifiable {

    let id = UUID()
    let key: String
    let label: String
}


private struct ShortcutSection: Identifiable {

    let id = UUID()
    let title: String
    let icon: String
    let items: [ShortcutItem]
}


private let shortcutSections: [ShortcutSection] = [
    ShortcutSection(title: "File", icon: "doc", items: [
        ShortcutItem(key: "⌘N", label: "New Document"),
        ShortcutItem(key: "⇧⌘N", label: "New File"),
        ShortcutItem(key: "⌘T", label: "New Tab"),
        ShortcutItem(key: "⇧⌘T", label: "Reopen Closed Tab"),
        ShortcutItem(key: "⇧⌘]", label: "Next Tab"),
        ShortcutItem(key: "⇧⌘[", label: "Previous Tab"),
        ShortcutItem(key: "⌘W", label: "Close"),
        ShortcutItem(key: "⌥⌘W", label: "Close All"),
        ShortcutItem(key: "⇧⌘R", label: "Reveal in Finder"),
        ShortcutItem(key: "⌥⌘C", label: "Copy File Path"),
        ShortcutItem(key: "⇧⌘B", label: "Add to Favorites"),
    ]),
    ShortcutSection(title: "Edit", icon: "pencil", items: [
        ShortcutItem(key: "⌘Z", label: "Undo"),
        ShortcutItem(key: "⇧⌘Z", label: "Redo"),
        ShortcutItem(key: "⌘A", label: "Select All"),
        ShortcutItem(key: "⇧⌘A", label: "Select Line"),
        ShortcutItem(key: "⌘D", label: "Duplicate Line"),
        ShortcutItem(key: "⌘J", label: "Join Lines"),
    ]),
    ShortcutSection(title: "Find", icon: "magnifyingglass", items: [
        ShortcutItem(key: "⌘F", label: "Find"),
        ShortcutItem(key: "⌘R", label: "Inline Find & Replace"),
        ShortcutItem(key: "⌘G", label: "Find Next"),
        ShortcutItem(key: "⇧⌘G", label: "Find Previous"),
        ShortcutItem(key: "⇧⌘F", label: "Find All"),
        ShortcutItem(key: "⌘E", label: "Use Selection for Find"),
    ]),
    ShortcutSection(title: "View & Navigation", icon: "eye", items: [
        ShortcutItem(key: "⌘L", label: "Focus Editor"),
        ShortcutItem(key: "⌥⌘L", label: "Go to Line"),
        ShortcutItem(key: "⌘K", label: "Quick Actions"),
        ShortcutItem(key: "⇧⌘K", label: "Search Drafts"),
        ShortcutItem(key: "⌘+", label: "Bigger Font"),
        ShortcutItem(key: "⌘-", label: "Smaller Font"),
        ShortcutItem(key: "⌘0", label: "Reset Font"),
        ShortcutItem(key: "⇧⌘O", label: "Go to Symbol"),
        ShortcutItem(key: "⌘\\", label: "Split Editor"),
        ShortcutItem(key: "⌥⌘\\", label: "Close Split"),
    ]),
    ShortcutSection(title: "Text", icon: "text.alignleft", items: [
        ShortcutItem(key: "⌘/", label: "Toggle Comment"),
        ShortcutItem(key: "⌥⌘/", label: "Block Comment"),
        ShortcutItem(key: "⌘]", label: "Shift Right"),
        ShortcutItem(key: "⌘[", label: "Shift Left"),
        ShortcutItem(key: "⌃⇧K", label: "Delete Line"),
        ShortcutItem(key: "⇧⌘/", label: "Keyboard Shortcuts"),
    ]),
]


// MARK: - Key Chip

private struct KeyChip: View {

    let text: String

    var body: some View {

        Text(text)
            .font(.system(.caption, design: .monospaced).weight(.medium))
            .foregroundStyle(.primary)
            .padding(.horizontal, 6)
            .padding(.vertical, 3)
            .background(
                RoundedRectangle(cornerRadius: 5, style: .continuous)
                    .fill(.ultraThinMaterial)
                    .overlay(
                        RoundedRectangle(cornerRadius: 5, style: .continuous)
                            .strokeBorder(.white.opacity(0.12), lineWidth: 0.5)
                    )
                    .shadow(color: .black.opacity(0.3), radius: 2, x: 0, y: 1)
            )
    }
}


// MARK: - Section Card

private struct SectionCard: View {

    let section: ShortcutSection

    var body: some View {

        VStack(alignment: .leading, spacing: 0) {
            // header
            HStack(spacing: 6) {
                Image(systemName: section.icon)
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.secondary)
                Text(section.title)
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.secondary)
                    .textCase(.uppercase)
                    .tracking(0.5)
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 8)

            Divider()
                .overlay(.white.opacity(0.08))

            // rows
            VStack(spacing: 0) {
                ForEach(Array(section.items.enumerated()), id: \.element.id) { index, item in
                    HStack {
                        Text(item.label)
                            .font(.system(.body))
                            .foregroundStyle(.primary)
                        Spacer()
                        KeyChip(text: item.key)
                    }
                    .padding(.horizontal, 12)
                    .padding(.vertical, 7)

                    if index < section.items.count - 1 {
                        Divider()
                            .padding(.leading, 12)
                            .overlay(.white.opacity(0.05))
                    }
                }
            }
        }
        .background(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .fill(.white.opacity(0.06))
                .overlay(
                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                        .strokeBorder(.white.opacity(0.1), lineWidth: 0.5)
                )
        )
        .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
    }
}


// MARK: - Main View

struct ShortcutsPanelView: View {

    @State private var appeared = false

    private let gridColumns = [
        GridItem(.flexible(), spacing: 12),
        GridItem(.flexible(), spacing: 12),
    ]

    var body: some View {

        VStack(alignment: .leading, spacing: 0) {
            // title bar
            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Keyboard Shortcuts")
                        .font(.title2.weight(.semibold))
                        .foregroundStyle(.primary)
                    Text("⇧⌘/ to toggle  ·  Esc to close")
                        .font(.caption)
                        .foregroundStyle(.tertiary)
                }
                Spacer()
            }
            .padding(.horizontal, 20)
            .padding(.top, 20)
            .padding(.bottom, 16)

            Divider()
                .overlay(.white.opacity(0.08))

            // grid of section cards
            ScrollView(.vertical, showsIndicators: false) {
                LazyVGrid(columns: gridColumns, spacing: 12) {
                    ForEach(Array(shortcutSections.enumerated()), id: \.element.id) { index, section in
                        SectionCard(section: section)
                            .opacity(appeared ? 1 : 0)
                            .offset(y: appeared ? 0 : 16)
                            .animation(
                                .spring(response: 0.45, dampingFraction: 0.78)
                                .delay(Double(index) * 0.055),
                                value: appeared
                            )
                    }
                }
                .padding(16)
            }
        }
        .frame(width: 580, height: 520)
        .background(.ultraThinMaterial)
        .preferredColorScheme(.dark)
        .onAppear {
            appeared = true
        }
        // Escape closes the panel
        .background(
            Button("") { NSApp.keyWindow?.close() }
                .keyboardShortcut(.escape, modifiers: [])
                .hidden()
        )
    }
}


// MARK: - Panel Controller

@MainActor final class ShortcutsPanelController {

    static let shared = ShortcutsPanelController()

    private weak var panel: NSPanel?

    private init() {}


    func toggle(_ sender: Any?) {

        if let panel, panel.isVisible {
            panel.close()
            return
        }
        show(sender)
    }


    private func show(_ sender: Any?) {

        let view = ShortcutsPanelView()
        let hosting = NSHostingController(rootView: view)
        hosting.safeAreaRegions = []

        let newPanel = NSPanel(contentViewController: hosting)
        newPanel.styleMask = [.titled, .closable, .fullSizeContentView, .nonactivatingPanel]
        newPanel.titleVisibility = .hidden
        newPanel.titlebarAppearsTransparent = true
        newPanel.hidesOnDeactivate = false
        newPanel.isFloatingPanel = true
        newPanel.hasShadow = true
        newPanel.backgroundColor = .clear
        newPanel.isOpaque = false
        newPanel.setContentSize(CGSize(width: 580, height: 520))
        newPanel.center()

        newPanel.standardWindowButton(.closeButton)?.isHidden = true
        newPanel.standardWindowButton(.miniaturizeButton)?.isHidden = true
        newPanel.standardWindowButton(.zoomButton)?.isHidden = true

        newPanel.makeKeyAndOrderFront(sender)
        self.panel = newPanel
    }
}
