import AppKit
import FileKit
import ProfileKit
import HostKit

final class StatusStripView: NSVisualEffectView {
    private let posLabel = makeLabel()
    private let encLabel = makeLabel()
    private let eolLabel = makeLabel()
    private let langLabel = makeLabel()
    private let tierLabel = TierChipView()
    private let launchLabel = makeLabel()
    private var tierSep: NSTextField?
    private var hostChipViews: [NSView] = []
    private var hostStack: NSStackView?

    override init(frame: NSRect) {
        super.init(frame: frame)
        material = .headerView
        blendingMode = .withinWindow
        state = .active
        setup()
    }
    required init?(coder: NSCoder) { fatalError() }

    private func setup() {
        // Flush docked bar with a hairline top separator (not a floating capsule).
        let sep = NSBox()
        sep.boxType = .separator
        sep.translatesAutoresizingMaskIntoConstraints = false
        addSubview(sep)

        let dot1 = dotLabel(); let dot2 = dotLabel(); let dot3 = dotLabel(); let dot4 = dotLabel(); let dot5 = dotLabel()
        tierSep = dot4
        dot4.isHidden = true  // shown only when a Fast/Scan tier chip is present
        launchLabel.textColor = .tertiaryLabelColor

        // Launch badge icon — SF Symbol (template image, dynamic system tint) so it adapts
        // to light/dark theme automatically, instead of a fixed-color emoji.
        let bolt = NSImageView()
        bolt.image = NSImage(systemSymbolName: "bolt.fill", accessibilityDescription: "launch time")?
            .withSymbolConfiguration(.init(pointSize: 10, weight: .semibold))
        bolt.contentTintColor = .tertiaryLabelColor
        bolt.setContentHuggingPriority(.required, for: .horizontal)

        let stack = NSStackView(views: [posLabel, dot1, encLabel, dot2, eolLabel, dot3, langLabel, dot4, tierLabel, dot5, bolt, launchLabel])
        stack.orientation = .horizontal
        stack.spacing = 5
        stack.translatesAutoresizingMaskIntoConstraints = false
        stack.edgeInsets = NSEdgeInsets(top: 0, left: 12, bottom: 0, right: 12)
        addSubview(stack)
        hostStack = stack

        NSLayoutConstraint.activate([
            sep.topAnchor.constraint(equalTo: topAnchor),
            sep.leadingAnchor.constraint(equalTo: leadingAnchor),
            sep.trailingAnchor.constraint(equalTo: trailingAnchor),
            sep.heightAnchor.constraint(equalToConstant: 1),
            stack.topAnchor.constraint(equalTo: sep.bottomAnchor),
            stack.bottomAnchor.constraint(equalTo: bottomAnchor),
            stack.leadingAnchor.constraint(equalTo: leadingAnchor),
            stack.trailingAnchor.constraint(lessThanOrEqualTo: trailingAnchor),
            heightAnchor.constraint(equalToConstant: 26),
        ])

        posLabel.stringValue = "Ln 1, Col 1"
        encLabel.stringValue = "UTF-8"
        eolLabel.stringValue = "LF"
        langLabel.stringValue = "Plain Text"
    }

    func update(from meta: OpenMetadata, policy: Policy?) {
        encLabel.stringValue = meta.encoding.displayName
        eolLabel.stringValue = meta.lineEnding == .crlf ? "CRLF" : meta.lineEnding == .cr ? "CR" : "LF"
        if let pol = policy {
            tierLabel.setTier(pol.tier)
            tierSep?.isHidden = (pol.tier == .rich)
        }
    }

    func updateSurfaceKind(_ kind: SurfaceKind) {
        switch kind {
        case .rich:
            tierSep?.isHidden = true
            tierLabel.setSurfaceKind(.rich)
        case .viewport:
            tierSep?.isHidden = false
            tierLabel.setSurfaceKind(.viewport)
        }
    }

    func updateCaret(line: Int, col: Int, selLen: Int) {
        if selLen > 0 {
            posLabel.stringValue = "Ln \(line), Col \(col) (\(selLen) selected)"
        } else {
            posLabel.stringValue = "Ln \(line), Col \(col)"
        }
    }

    func updateLanguage(_ name: String) { langLabel.stringValue = name }

    func setLaunch(ms: Double) {
        launchLabel.stringValue = String(format: "launch %.0f ms", ms)
        launchLabel.toolTip = "Time from process start to editor ready"
    }

    private var timingFade: DispatchWorkItem?

    /// Show the most recent per-document timing metric (e.g. "Saved in 12 ms"), replacing the
    /// launch badge, then fade back after 4 s. Sub-5ms ops are suppressed as noise.
    func showTiming(label: String, duration: TimeInterval) {
        let ms = duration * 1000
        guard ms >= 5 else { return }
        let text = ms < 1000 ? String(format: "%@ in %.0f ms", label, ms)
                             : String(format: "%@ in %.2f s", label, duration)
        timingFade?.cancel()
        launchLabel.stringValue = text
        launchLabel.toolTip = "Most recent operation timing"
        launchLabel.alphaValue = 1

        let fade = DispatchWorkItem { [weak self] in
            guard let self else { return }
            NSAnimationContext.runAnimationGroup { ctx in
                ctx.duration = 0.3
                self.launchLabel.animator().alphaValue = 0.35
            }
        }
        timingFade = fade
        DispatchQueue.main.asyncAfter(deadline: .now() + 4, execute: fade)
    }

    func updateHostChips(_ chips: [StatusStripChip]) {
        // Remove previous host chip views
        hostChipViews.forEach { $0.removeFromSuperview() }
        hostChipViews = []
        guard let stack = hostStack else { return }
        for chip in chips {
            let btn = HostChipButton(chip: chip)
            stack.addArrangedSubview(btn)
            hostChipViews.append(btn)
        }
    }

    private static func makeLabel() -> NSTextField {
        let f = NSTextField(labelWithString: "")
        f.font = NSFont.monospacedDigitSystemFont(ofSize: NSFont.smallSystemFontSize, weight: .regular)
        f.textColor = .secondaryLabelColor
        return f
    }

    private func dotLabel() -> NSTextField {
        let f = NSTextField(labelWithString: "·")
        f.font = NSFont.systemFont(ofSize: NSFont.smallSystemFontSize)
        f.textColor = .tertiaryLabelColor
        return f
    }

    override var intrinsicContentSize: NSSize { NSSize(width: NSView.noIntrinsicMetric, height: 26) }
}

private final class TierChipView: NSView {
    private let label = NSTextField(labelWithString: "")

    override init(frame: NSRect) {
        super.init(frame: frame)
        label.font = NSFont.monospacedDigitSystemFont(ofSize: NSFont.smallSystemFontSize - 1, weight: .medium)
        label.translatesAutoresizingMaskIntoConstraints = false
        addSubview(label)
        NSLayoutConstraint.activate([
            label.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 5),
            label.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -5),
            label.centerYAnchor.constraint(equalTo: centerYAnchor),
        ])
        wantsLayer = true
        layer?.cornerRadius = 4
        isHidden = true
    }
    required init?(coder: NSCoder) { fatalError() }

    func setTier(_ t: EngineTier) {
        switch t {
        case .rich:
            isHidden = true
        case .fast:
            label.stringValue = "Fast"
            label.textColor = .controlAccentColor
            layer?.backgroundColor = NSColor.controlAccentColor.withAlphaComponent(0.15).cgColor
            isHidden = false
        case .scan:
            label.stringValue = "Scan"
            label.textColor = .secondaryLabelColor
            layer?.backgroundColor = NSColor.secondaryLabelColor.withAlphaComponent(0.1).cgColor
            isHidden = false
        }
    }

    func setSurfaceKind(_ kind: SurfaceKind) {
        switch kind {
        case .rich:
            isHidden = true
        case .viewport:
            label.stringValue = "Viewport"
            label.textColor = .controlAccentColor
            layer?.backgroundColor = NSColor.controlAccentColor.withAlphaComponent(0.15).cgColor
            isHidden = false
        }
    }

    override var intrinsicContentSize: NSSize {
        isHidden ? NSSize(width: 0, height: 0) : NSSize(width: label.intrinsicContentSize.width + 10, height: 18)
    }
}

// Small chip button for HostKit StatusStripChip contributions
private final class HostChipButton: NSButton {
    private let block: (@MainActor () -> Void)?

    @MainActor
    init(chip: StatusStripChip) {
        self.block = chip.action
        super.init(frame: .zero)
        title = chip.label
        if let sym = chip.symbolName {
            image = NSImage(systemSymbolName: sym, accessibilityDescription: nil)
            imagePosition = .imageLeft
        }
        bezelStyle = .inline
        controlSize = .small
        font = NSFont.monospacedDigitSystemFont(ofSize: NSFont.smallSystemFontSize - 1, weight: .regular)
        contentTintColor = .secondaryLabelColor
        isBordered = false
        target = self
        action = #selector(run)
        isEnabled = block != nil
    }
    required init?(coder: NSCoder) { fatalError() }

    @objc private func run() { block?() }
}
