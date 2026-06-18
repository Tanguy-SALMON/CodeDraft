//
//  PluginConsentView.swift
//  CodeDraft — Plugin system (PRP 32)
//
//  The install/first-run consent sheet. Lists, in plain language, exactly what a
//  plugin is allowed to do, and records the decision. Premium, restrained
//  motion: a soft entrance, capability rows that stagger in, and muted hover
//  micro-interactions on the buttons.
//

import SwiftUI
import AppKit

// MARK: - Presenter

@MainActor
enum PluginConsentPresenter {

    /// Presents the consent sheet for `manifest` and returns the user's decision.
    static func present(_ manifest: PluginManifest) async -> Bool {
        await withCheckedContinuation { continuation in
            guard let parent = NSApp.keyWindow ?? NSApp.mainWindow ?? NSApp.windows.first(where: { $0.isVisible }) else {
                continuation.resume(returning: false)
                return
            }

            var didResume = false
            var sheetRef: NSWindow?

            let view = PluginConsentView(manifest: manifest) { decision in
                guard !didResume else { return }
                didResume = true
                if let sheet = sheetRef { parent.endSheet(sheet) }
                continuation.resume(returning: decision)
            }

            let hosting = NSHostingController(rootView: view)
            hosting.preferredContentSize = NSSize(width: 440, height: 360)
            let sheet = NSWindow(contentViewController: hosting)
            sheet.styleMask = [.titled, .fullSizeContentView]
            sheet.titlebarAppearsTransparent = true
            sheet.titleVisibility = .hidden
            sheetRef = sheet

            parent.beginSheet(sheet) { _ in
                // Safety net: if the sheet is dismissed by other means, deny.
                if !didResume {
                    didResume = true
                    continuation.resume(returning: false)
                }
            }
        }
    }
}

// MARK: - View

struct PluginConsentView: View {

    let manifest: PluginManifest
    let onDecision: (Bool) -> Void

    @State private var appeared = false
    @State private var hovering: Hover?

    private enum Hover { case approve, deny }

    var body: some View {
        VStack(spacing: 0) {
            self.header
                .padding(.horizontal, 28)
                .padding(.top, 28)
                .padding(.bottom, 18)

            Divider().opacity(0.5)

            ScrollView {
                VStack(alignment: .leading, spacing: 12) {
                    Text("This plugin requests:")
                        .font(.callout.weight(.semibold))
                        .foregroundStyle(.secondary)

                    ForEach(Array(self.capabilities.enumerated()), id: \.offset) { index, capability in
                        self.capabilityRow(capability)
                            .opacity(self.appeared ? 1 : 0)
                            .offset(y: self.appeared ? 0 : 6)
                            .animation(.smooth(duration: 0.35).delay(0.05 * Double(index) + 0.1), value: self.appeared)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, 28)
                .padding(.vertical, 18)
            }

            Divider().opacity(0.5)

            self.footer
                .padding(.horizontal, 28)
                .padding(.vertical, 18)
        }
        .frame(width: 440)
        .opacity(self.appeared ? 1 : 0)
        .scaleEffect(self.appeared ? 1 : 0.98)
        .animation(.smooth(duration: 0.4), value: self.appeared)
        .onAppear { self.appeared = true }
    }

    // MARK: Sections

    private var header: some View {
        HStack(spacing: 16) {
            ZStack {
                RoundedRectangle(cornerRadius: 16, style: .continuous)
                    .fill(Color.accentColor.opacity(0.16))
                Image(systemName: "puzzlepiece.extension.fill")
                    .font(.system(size: 26, weight: .medium))
                    .foregroundStyle(Color.accentColor)
                    .symbolEffect(.bounce, value: self.appeared)
            }
            .frame(width: 60, height: 60)

            VStack(alignment: .leading, spacing: 3) {
                Text(self.manifest.name)
                    .font(.title3.weight(.semibold))
                if let author = self.manifest.author {
                    Text("by \(author)")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                }
                if let description = self.manifest.description {
                    Text(description)
                        .font(.caption)
                        .foregroundStyle(.tertiary)
                        .lineLimit(2)
                        .padding(.top, 1)
                }
            }
            Spacer(minLength: 0)
        }
    }

    private func capabilityRow(_ capability: Capability) -> some View {
        HStack(spacing: 12) {
            Image(systemName: capability.symbol)
                .font(.system(size: 15, weight: .medium))
                .foregroundStyle(capability.isSensitive ? Color.orange : Color.accentColor)
                .frame(width: 22)
            Text(capability.label)
                .font(.callout)
            Spacer(minLength: 0)
        }
    }

    private var footer: some View {
        HStack(spacing: 12) {
            Text("Only approve plugins you trust.")
                .font(.caption)
                .foregroundStyle(.tertiary)
            Spacer(minLength: 0)

            Button { self.onDecision(false) } label: {
                Text("Don't Allow").frame(minWidth: 88)
            }
            .controlSize(.large)
            .scaleEffect(self.hovering == .deny ? 1.03 : 1)
            .animation(.smooth(duration: 0.18), value: self.hovering)
            .onHover { self.hovering = $0 ? .deny : nil }

            Button { self.onDecision(true) } label: {
                Text("Allow").frame(minWidth: 88)
            }
            .controlSize(.large)
            .keyboardShortcut(.defaultAction)
            .buttonStyle(.borderedProminent)
            .scaleEffect(self.hovering == .approve ? 1.04 : 1)
            .animation(.smooth(duration: 0.18), value: self.hovering)
            .onHover { self.hovering = $0 ? .approve : nil }
        }
    }

    // MARK: Capability mapping

    private struct Capability {
        let symbol: String
        let label: String
        let isSensitive: Bool
    }

    private var capabilities: [Capability] {
        guard let capabilities = self.manifest.capabilities else {
            return [Capability(symbol: "checkmark.shield", label: "Run with no special access", isSensitive: false)]
        }
        var rows: [Capability] = []
        if capabilities.readBuffer {
            rows.append(Capability(symbol: "doc.text.magnifyingglass", label: "Read the current document", isSensitive: false))
        }
        if capabilities.modifyBuffer {
            rows.append(Capability(symbol: "pencil.line", label: "Modify the current document", isSensitive: true))
        }
        if capabilities.panel {
            rows.append(Capability(symbol: "sidebar.right", label: "Show its own panel", isSensitive: false))
        }
        if capabilities.process {
            rows.append(Capability(symbol: "terminal", label: "Run other processes", isSensitive: true))
        }
        if capabilities.filesystem != .none {
            rows.append(Capability(symbol: "folder", label: "Access files (\(capabilities.filesystem.rawValue))", isSensitive: true))
        }
        if !capabilities.network.isEmpty {
            rows.append(Capability(symbol: "network", label: "Network: \(capabilities.network.joined(separator: ", "))", isSensitive: true))
        }
        if rows.isEmpty {
            rows.append(Capability(symbol: "checkmark.shield", label: "Run with no special access", isSensitive: false))
        }
        return rows
    }
}
