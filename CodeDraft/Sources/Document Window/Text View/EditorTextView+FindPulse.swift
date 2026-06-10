//
//  EditorTextView+FindPulse.swift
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

import AppKit

/// A transient, event-transparent overlay used to flash the current find match.
private final class FindPulseView: NSView {

    override func hitTest(_ point: NSPoint) -> NSView? { nil }  // never intercept editing
}


extension EditorTextView {

    /// Plays a subtle, theme-tinted bounce-pulse over the given range to draw the eye to the
    /// current find match. Called on find / next / previous.
    ///
    /// - Parameter range: The character range of the match to emphasize.
    func pulseFindMatch(in range: NSRange) {

        guard let matchRect = self.boundingRect(for: range) else { return }

        // Inflate slightly so the pulse reads as a soft block hugging the text.
        let rect = matchRect.insetBy(dx: -3, dy: -1)
        guard rect.width > 0, rect.height > 0 else { return }

        let accent = self.theme?.effectiveAccentColor ?? .controlAccentColor

        let host = FindPulseView(frame: rect)
        host.wantsLayer = true

        // Animate a manually-managed sublayer (anchorPoint 0.5 → scales from its center),
        // which sidesteps the flipped backing-layer geometry of the text view.
        let shape = CALayer()
        shape.frame = CGRect(origin: .zero, size: rect.size)
        shape.backgroundColor = accent.withAlphaComponent(0.55).cgColor
        shape.cornerRadius = min(rect.height / 2, 6)
        shape.opacity = 0
        host.layer?.addSublayer(shape)

        self.addSubview(host)

        // Muted bounce: a quick scale overshoot that settles, with a soft fade in and out.
        let scale = CAKeyframeAnimation(keyPath: "transform.scale")
        scale.values = [0.85, 1.14, 0.97, 1.0]
        scale.keyTimes = [0, 0.40, 0.72, 1.0]
        scale.timingFunctions = [
            CAMediaTimingFunction(name: .easeOut),
            CAMediaTimingFunction(name: .easeInEaseOut),
            CAMediaTimingFunction(name: .easeInEaseOut),
        ]

        let fade = CAKeyframeAnimation(keyPath: "opacity")
        fade.values = [0.0, 0.55, 0.50, 0.0]
        fade.keyTimes = [0, 0.18, 0.66, 1.0]

        let group = CAAnimationGroup()
        group.animations = [scale, fade]
        group.duration = 0.45

        shape.add(group, forKey: "findPulse")

        // Tear down the overlay once the animation has played.
        Task { @MainActor [weak host] in
            try? await Task.sleep(for: .milliseconds(480))
            host?.removeFromSuperview()
        }
    }
}
