//
//  ExtractionHUD.swift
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

import AppKit

/// A floating "Extracting…" HUD shown only while a genuinely slow operation runs
/// (archive / Office extraction). Unlike a delayed indicator, it appears immediately
/// and animates because the extraction itself runs off the main thread.
@MainActor final class ExtractionHUD {

    static let shared = ExtractionHUD()

    private var panel: NSPanel?
    private weak var spinner: NSProgressIndicator?
    private weak var label: NSTextField?

    private init() { }


    /// Shows (or updates) the HUD, centered on the active screen, with a spring fade-in.
    func show(filename: String) {

        let panel = self.panel ?? self.makePanel()
        self.panel = panel

        self.label?.stringValue = String(localized: "Extracting \(filename)…",
                                         comment: "busy HUD while extracting an archive/document")
        self.spinner?.startAnimation(nil)

        // Center on the screen under the pointer, falling back to the main screen.
        let screen = NSScreen.screens.first { NSMouseInRect(NSEvent.mouseLocation, $0.frame, false) } ?? NSScreen.main
        if let screen {
            panel.setFrameOrigin(NSPoint(x: screen.frame.midX - panel.frame.width / 2,
                                         y: screen.frame.midY - panel.frame.height / 2))
        }

        guard let contentView = panel.contentView else { return }
        panel.alphaValue = 0
        contentView.wantsLayer = true
        contentView.layer?.transform = CATransform3DMakeScale(0.92, 0.92, 1)
        panel.orderFrontRegardless()

        NSAnimationContext.runAnimationGroup { context in
            context.duration = 0.28
            context.timingFunction = CAMediaTimingFunction(controlPoints: 0.2, 0.9, 0.2, 1)  // gentle spring-out
            panel.animator().alphaValue = 1
            contentView.layer?.transform = CATransform3DIdentity
        }
    }


    /// Hides the HUD with a quick fade-out.
    func hide() {

        guard let panel = self.panel else { return }

        NSAnimationContext.runAnimationGroup { context in
            context.duration = 0.18
            context.timingFunction = CAMediaTimingFunction(name: .easeIn)
            panel.animator().alphaValue = 0
        } completionHandler: { [weak self] in
            self?.spinner?.stopAnimation(nil)
            panel.orderOut(nil)
        }
    }


    // MARK: Private Methods

    private func makePanel() -> NSPanel {

        let panel = NSPanel(contentRect: NSRect(x: 0, y: 0, width: 220, height: 116),
                            styleMask: [.borderless, .nonactivatingPanel],
                            backing: .buffered, defer: true)
        panel.level = .floating
        panel.isFloatingPanel = true
        panel.hidesOnDeactivate = false
        panel.isReleasedWhenClosed = false
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = true
        panel.ignoresMouseEvents = true

        let effect = NSVisualEffectView(frame: NSRect(x: 0, y: 0, width: 220, height: 116))
        effect.autoresizingMask = [.width, .height]
        effect.material = .hudWindow
        effect.state = .active
        effect.wantsLayer = true
        effect.layer?.cornerRadius = 16
        effect.layer?.cornerCurve = .continuous
        effect.layer?.masksToBounds = true
        panel.contentView = effect

        let spinner = NSProgressIndicator()
        spinner.style = .spinning
        spinner.controlSize = .regular
        spinner.translatesAutoresizingMaskIntoConstraints = false
        self.spinner = spinner

        let label = NSTextField(labelWithString: "")
        label.alignment = .center
        label.lineBreakMode = .byTruncatingMiddle
        label.maximumNumberOfLines = 2
        label.textColor = .secondaryLabelColor
        label.font = .systemFont(ofSize: NSFont.smallSystemFontSize, weight: .medium)
        label.translatesAutoresizingMaskIntoConstraints = false
        self.label = label

        let stack = NSStackView(views: [spinner, label])
        stack.orientation = .vertical
        stack.alignment = .centerX
        stack.spacing = 12
        stack.translatesAutoresizingMaskIntoConstraints = false
        effect.addSubview(stack)
        NSLayoutConstraint.activate([
            stack.centerXAnchor.constraint(equalTo: effect.centerXAnchor),
            stack.centerYAnchor.constraint(equalTo: effect.centerYAnchor),
            stack.leadingAnchor.constraint(greaterThanOrEqualTo: effect.leadingAnchor, constant: 16),
            stack.trailingAnchor.constraint(lessThanOrEqualTo: effect.trailingAnchor, constant: -16),
        ])

        return panel
    }
}
