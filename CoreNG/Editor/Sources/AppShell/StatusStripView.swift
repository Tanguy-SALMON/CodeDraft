import AppKit
import FileKit
import ProfileKit
import HostKit

/// The bottom status **island** (îlot): a rounded, inset, floating capsule rather than an
/// edge-to-edge bar. It tracks the window width and, when space runs short, progressively
/// hides its least-useful segments — line-ending → version → tier → timing → language —
/// always keeping the character/word count. Progressive hiding is native `NSStackView`
/// visibility-priority; no manual measuring.
final class StatusStripView: NSView {

    private let island = NSVisualEffectView()
    private let stack = NSStackView()

    private let posLabel = makeLabel()
    private let searchLabel = makeLabel()
    private let searchIcon = NSImageView()
    private var searchSegment = NSStackView()
    private let eolLabel = makeLabel()
    private let langLabel = makeLabel()
    private let tierLabel = TierChipView()
    private let launchLabel = makeLabel()
    private let versionLabel = makeLabel()
    private let bolt = NSImageView()
    private var timingSegment = NSStackView()
    private var hostChipViews: [NSView] = []

    // Hide order — lower value detaches first as the island narrows. Character info (encoding,
    // line ending) is the least useful at a glance, so it drops before the version — which is
    // worth keeping on screen longer to answer "which build is this?" while resizing/debugging.
    private enum P {
        static let eol: Float = 400, version: Float = 500, tier: Float = 600
        static let timing: Float = 650, lang: Float = 900
        static let chipBase: Float = 780   // host chips (Runner, Themes …), descending by index
    }

    override init(frame: NSRect) {
        super.init(frame: frame)
        setup()
    }
    required init?(coder: NSCoder) { fatalError() }

    private func setup() {
        // Rounded, floating island backdrop with a hairline border + soft shadow.
        island.material = .headerView
        island.blendingMode = .withinWindow
        island.state = .active
        island.wantsLayer = true
        island.layer?.cornerRadius = 13
        island.layer?.cornerCurve = .continuous
        // Without this, NSVisualEffectView's own material/vibrancy fill is not clipped by
        // cornerRadius alone — the translucent backing shows square corners poking out past
        // the rounded edge while the separately-drawn border stroke correctly follows it.
        island.layer?.masksToBounds = true
        island.layer?.borderWidth = 0.5
        island.layer?.borderColor = NSColor.separatorColor.withAlphaComponent(0.6).cgColor
        island.translatesAutoresizingMaskIntoConstraints = false
        let shadow = NSShadow()
        shadow.shadowColor = NSColor.black.withAlphaComponent(0.18)
        shadow.shadowBlurRadius = 6
        shadow.shadowOffset = NSSize(width: 0, height: -1)
        island.shadow = shadow
        addSubview(island)

        // Timing segment (bolt + label) grouped so they show/hide as one unit.
        bolt.image = NSImage(systemSymbolName: "bolt.fill", accessibilityDescription: "timing")?
            .withSymbolConfiguration(.init(pointSize: 10, weight: .semibold))
        bolt.contentTintColor = .tertiaryLabelColor
        bolt.setContentHuggingPriority(.required, for: .horizontal)
        launchLabel.textColor = .tertiaryLabelColor
        timingSegment = NSStackView(views: [bolt, launchLabel])
        timingSegment.orientation = .horizontal
        timingSegment.spacing = 4

        // Search-metrics segment (magnifier + label, accent-tinted) — leads the island while a
        // search is live; hidden otherwise. controlAccentColor is swizzled to the theme accent.
        searchIcon.image = NSImage(systemSymbolName: "magnifyingglass", accessibilityDescription: "search")?
            .withSymbolConfiguration(.init(pointSize: 9, weight: .semibold))
        searchIcon.contentTintColor = .controlAccentColor
        searchIcon.setContentHuggingPriority(.required, for: .horizontal)
        searchLabel.textColor = .controlAccentColor
        searchSegment = NSStackView(views: [searchIcon, searchLabel])
        searchSegment.orientation = .horizontal
        searchSegment.spacing = 4
        searchSegment.isHidden = true

        stack.orientation = .horizontal
        stack.spacing = 12
        stack.alignment = .centerY
        stack.detachesHiddenViews = true
        stack.translatesAutoresizingMaskIntoConstraints = false
        [searchSegment, posLabel, eolLabel, langLabel, tierLabel, timingSegment, versionLabel].forEach {
            stack.addArrangedSubview($0)
        }
        island.addSubview(stack)

        // Position is pinned; everything else detaches by priority as the island shrinks.
        stack.setVisibilityPriority(.mustHold, for: posLabel)
        stack.setVisibilityPriority(.mustHold, for: searchSegment)
        stack.setVisibilityPriority(.init(rawValue: P.lang),    for: langLabel)
        stack.setVisibilityPriority(.init(rawValue: P.timing),  for: timingSegment)
        stack.setVisibilityPriority(.init(rawValue: P.tier),    for: tierLabel)
        stack.setVisibilityPriority(.init(rawValue: P.eol),     for: eolLabel)
        stack.setVisibilityPriority(.init(rawValue: P.version), for: versionLabel)

        // The island hugs its own content and caps to the window width, staying centered as a
        // pill that shrinks and drops segments when squeezed — never pinned to either edge.
        let cap = island.widthAnchor.constraint(lessThanOrEqualTo: widthAnchor, constant: -20)
        cap.priority = .required
        let leadingFloor = island.leadingAnchor.constraint(greaterThanOrEqualTo: leadingAnchor, constant: 10)
        leadingFloor.priority = .required
        NSLayoutConstraint.activate([
            island.centerXAnchor.constraint(equalTo: centerXAnchor),
            island.centerYAnchor.constraint(equalTo: centerYAnchor),
            island.heightAnchor.constraint(equalToConstant: 26),
            cap,
            leadingFloor,
            stack.leadingAnchor.constraint(equalTo: island.leadingAnchor, constant: 12),
            island.trailingAnchor.constraint(equalTo: stack.trailingAnchor, constant: 12),
            stack.centerYAnchor.constraint(equalTo: island.centerYAnchor),
        ])
        island.setContentHuggingPriority(.required, for: .horizontal)

        posLabel.stringValue = "0 chars, 0 words"
        eolLabel.stringValue = "LF"
        langLabel.stringValue = "Plain Text"

        // Which exact build is running — read straight from the bundle so it can never drift
        // from what's actually installed (no hand-maintained string to go stale). Answers
        // "did my rebuild actually take?" without dropping to a shell.
        let info = Bundle.main.infoDictionary
        let version = info?["CFBundleShortVersionString"] as? String ?? "?"
        let build = info?["CFBundleVersion"] as? String ?? "?"
        versionLabel.stringValue = "v\(version)"
        versionLabel.textColor = .tertiaryLabelColor
        versionLabel.toolTip = "CodeDraft \(version) (build \(build))"
    }

    // MARK: - Updates

    func update(from meta: OpenMetadata, policy: Policy?) {
        eolLabel.stringValue = meta.lineEnding == .crlf ? "CRLF" : meta.lineEnding == .cr ? "CR" : "LF"
        if let pol = policy { tierLabel.setTier(pol.tier) }
    }

    func updateSurfaceKind(_ kind: SurfaceKind) {
        tierLabel.setSurfaceKind(kind)
    }

    /// Character + word counts for the document. `nil` means "not available" (the streaming
    /// huge-file viewport surface never holds its full text in memory — computing this would
    /// mean reading a multi-GB buffer whole, which the architecture forbids — see `liveText`).
    /// `selectedChars`/`selectedWords`: non-nil (and > 0) when there's an active, non-empty
    /// selection — shown as a "(N selected)" suffix on each count, same shape as v1's
    /// `EditorCounter` display.
    func updateCounts(chars: Int?, words: Int?, selectedChars: Int? = nil, selectedWords: Int? = nil) {
        guard let chars, let words else {
            posLabel.stringValue = "— chars, — words"
            posLabel.toolTip = "Not available for large files"
            return
        }
        var charsPart = Self.formatCount(chars)
        if let sc = selectedChars, sc > 0 { charsPart += " (\(Self.formatCount(sc)) selected)" }
        var wordsPart = Self.formatCount(words)
        if let sw = selectedWords, sw > 0 { wordsPart += " (\(Self.formatCount(sw)) selected)" }
        posLabel.stringValue = "\(charsPart) chars, \(wordsPart) words"
        posLabel.toolTip = nil
    }

    private static let countFormatter: NumberFormatter = {
        let f = NumberFormatter()
        f.numberStyle = .decimal
        return f
    }()

    private static func formatCount(_ n: Int) -> String {
        countFormatter.string(from: NSNumber(value: n)) ?? String(n)
    }

    func updateLanguage(_ name: String) { langLabel.stringValue = name }

    /// Live search metrics from the find bar ("12 of 288 · Ln 907 · 4 ms"); nil hides the segment.
    func setSearchInfo(_ text: String?) {
        if let text, !text.isEmpty {
            searchLabel.stringValue = text
            // Re-read each update: the swizzled controlAccentColor changes with the theme.
            searchLabel.textColor = .controlAccentColor
            searchIcon.contentTintColor = .controlAccentColor
            searchSegment.isHidden = false
        } else {
            searchSegment.isHidden = true
        }
    }

    func setLaunch(ms: Double) {
        launchLabel.stringValue = String(format: "launch %.0f ms", ms)
        launchLabel.toolTip = "Time from process start to editor ready"
    }

    private var timingFade: DispatchWorkItem?

    /// Show the most recent per-document timing metric, then fade after 4 s. <5ms suppressed.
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
        hostChipViews.forEach { stack.removeArrangedSubview($0); $0.removeFromSuperview() }
        hostChipViews = []
        for (i, chip) in chips.enumerated() {
            let btn = HostChipButton(chip: chip)
            stack.addArrangedSubview(btn)
            // Earlier chips (e.g. Runner) outrank later ones (e.g. Themes); all rank above the
            // passive info segments so actions survive longer as the island narrows.
            stack.setVisibilityPriority(.init(rawValue: P.chipBase - Float(i) * 30), for: btn)
            hostChipViews.append(btn)
        }
    }

    private static func makeLabel() -> NSTextField {
        let f = NSTextField(labelWithString: "")
        f.font = NSFont.monospacedDigitSystemFont(ofSize: NSFont.smallSystemFontSize, weight: .regular)
        f.textColor = .secondaryLabelColor
        return f
    }

    override var intrinsicContentSize: NSSize { NSSize(width: NSView.noIntrinsicMetric, height: 34) }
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
        case .huge:
            label.stringValue = "Large"
            label.textColor = .controlAccentColor
            layer?.backgroundColor = NSColor.controlAccentColor.withAlphaComponent(0.15).cgColor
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
        case .hugeText:
            label.stringValue = "Large"
            label.textColor = .controlAccentColor
            layer?.backgroundColor = NSColor.controlAccentColor.withAlphaComponent(0.15).cgColor
            isHidden = false
        case .image:
            label.stringValue = "Image"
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
