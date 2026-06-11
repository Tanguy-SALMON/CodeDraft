//
//  RunnerHUD.swift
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
import Defaults

/// A transient frosted toast shown over the editor to report what the play button did.
///
/// Premium feel: springs in (scale + fade), the symbol gives a subtle bounce, it
/// dwells briefly, then eases out and removes its own hosting view. Tinted to the
/// active theme accent so it matches the find-bar aesthetic.
enum RunnerHUD {

    /// Presents a HUD inside `host`, anchored bottom-center, that self-dismisses.
    ///
    /// - Parameters:
    ///   - host: The view to overlay (typically the window's content view).
    ///   - symbol: An SF Symbol name for the leading glyph.
    ///   - message: The one-line status message.
    ///   - isError: When `true`, the HUD reads red and dwells a little longer.
    @MainActor
    static func show(in host: NSView, symbol: String, message: String, isError: Bool = false) {

        weak var weakHosting: NSHostingView<RunnerHUDView>?

        let content = RunnerHUDView(symbol: symbol, message: message, isError: isError) {
            guard let hosting = weakHosting else { return }
            NSAnimationContext.runAnimationGroup { context in
                context.duration = 0.01
                hosting.removeFromSuperview()
            }
        }

        let hosting = NSHostingView(rootView: content)
        hosting.translatesAutoresizingMaskIntoConstraints = false
        weakHosting = hosting

        host.addSubview(hosting)
        NSLayoutConstraint.activate([
            hosting.centerXAnchor.constraint(equalTo: host.centerXAnchor),
            hosting.bottomAnchor.constraint(equalTo: host.bottomAnchor, constant: -44),
        ])
    }
}


/// The SwiftUI body of the runner HUD.
struct RunnerHUDView: View {

    let symbol: String
    let message: String
    var isError: Bool = false
    let onDismiss: () -> Void

    @State private var shown = false
    @AppStorage(.theme) private var themeName: String


    private var accent: Color {
        let theme = (try? ThemeManager.shared.setting(name: self.themeName)) ?? Theme()
        return Color(nsColor: theme.effectiveAccentColor)
    }

    private var tint: Color { self.isError ? .red : self.accent }


    var body: some View {

        HStack(spacing: 9) {
            Image(systemName: self.symbol)
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(self.tint)
                .symbolEffect(.bounce, value: self.shown)

            Text(self.message)
                .font(.system(size: 12, weight: .medium))
                .foregroundStyle(.primary)
                .lineLimit(1)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 9)
        .background {
            Capsule(style: .continuous).fill(.ultraThinMaterial)
        }
        .overlay {
            Capsule(style: .continuous).stroke(self.tint.opacity(0.35), lineWidth: 0.5)
        }
        .shadow(color: .black.opacity(0.22), radius: 10, y: 4)
        .scaleEffect(self.shown ? 1 : 0.92)
        .opacity(self.shown ? 1 : 0)
        .fixedSize()
        .onAppear {
            withAnimation(.spring(response: 0.32, dampingFraction: 0.72)) {
                self.shown = true
            }
            Task { @MainActor in
                try? await Task.sleep(for: .seconds(self.isError ? 2.6 : 1.7))
                withAnimation(.easeInOut(duration: 0.28)) {
                    self.shown = false
                }
                try? await Task.sleep(for: .seconds(0.32))
                self.onDismiss()
            }
        }
    }
}
