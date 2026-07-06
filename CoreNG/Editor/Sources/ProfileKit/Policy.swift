public struct Policy: Sendable {
    public var tier: EngineTier
    public var capabilities: Capability
    public var viewMode: ViewMode
    public var render: RenderPolicy
    public var highlight: HighlightStrategy
    public var statusLabel: String

    public init(tier: EngineTier, capabilities: Capability, viewMode: ViewMode,
                render: RenderPolicy, highlight: HighlightStrategy, statusLabel: String) {
        self.tier = tier; self.capabilities = capabilities; self.viewMode = viewMode
        self.render = render; self.highlight = highlight; self.statusLabel = statusLabel
    }
}

public func resolvePolicy(for p: DocumentProfile) -> Policy {
    if p.kind == .image {
        // Images open hex-first — the byte/text dump shows first, exactly like any other
        // binary, and the P29 HexImageFeature adds a toggle-able rendered-picture overlay on
        // top. (Previously `viewMode: .image` short-circuited SurfaceRouter into a bare
        // NSImageView that never reached the hex tier or the picture toggle.) Byte-exact save
        // is preserved by EditorWindowController handing the untouched original bytes back.
        return Policy(
            tier: .scan,
            capabilities: Capability.scanDefaults.union([.hexView]),
            viewMode: .hex,
            render: RenderPolicy(softWrap: false, showInvisibles: false, charBudgetPerFrame: 4096),
            highlight: .none,
            statusLabel: "Image — hex view, picture available"
        )
    }
    if p.isBinary {
        return Policy(
            tier: .scan,
            capabilities: Capability.scanDefaults.union([.hexView]),
            viewMode: .hex,
            render: RenderPolicy(softWrap: false, showInvisibles: false, charBudgetPerFrame: 4096),
            highlight: .none,
            statusLabel: "Binary — hex view, read-mostly"
        )
    }
    if p.isOneHugeLine {
        return Policy(
            tier: .scan,
            capabilities: .scanDefaults,
            viewMode: .text,
            render: RenderPolicy(softWrap: false, showInvisibles: false, charBudgetPerFrame: 8192),
            highlight: .none,
            statusLabel: "Scan mode — one very long line, layout budgeted"
        )
    }
    // Huge-file streaming tier (fast/scan viewport) disabled per request — always use the
    // rich (NSTextView) component regardless of size.
    // if p.byteCount >= 1_000_000_000 {
    //     return refine(base: scanBase(p), profile: p)
    // }
    // let estimatedLines = p.byteCount / max(p.avgLineLength, 1)
    // if p.byteCount >= 50_000_000 || p.kind == .log || estimatedLines >= 200_000 {
    //     return refine(base: fastBase(p), profile: p)
    // }
    // Clean-room large-file tier (`LargeTextView`): non-binary, multi-line text at/above the
    // rich-tier strain threshold. Read-mostly, virtualized, no syntax highlighting. Separate
    // from the disabled fast/scan viewport above — routes to the `.hugeText` surface.
    if p.byteCount >= hugeTextByteThreshold {
        return hugeBase(p)
    }
    return refine(base: richBase(p), profile: p)
}

/// Byte size at which a plain-text document moves off the rich NSTextView (which loads the
/// whole file into one String/NSTextStorage and stalls in the tens-of-MB range) onto the
/// virtualized `LargeTextView`. 10 MB is comfortably below the confirmed rich-tier failure.
public let hugeTextByteThreshold = 10_000_000

private func hugeBase(_ p: DocumentProfile) -> Policy {
    Policy(
        tier: .huge,
        capabilities: .scanDefaults,
        viewMode: .text,
        render: RenderPolicy(softWrap: false, showInvisibles: false),
        highlight: .none,
        statusLabel: "Large file — virtualized text, read-mostly"
    )
}

private func richBase(_ p: DocumentProfile) -> Policy {
    let highlight: HighlightStrategy = p.kind == .diff ? .hunkColoring : .full
    return Policy(
        tier: .rich,
        capabilities: .richDefaults,
        viewMode: .text,
        render: RenderPolicy(softWrap: true, showInvisibles: false),
        highlight: highlight,
        statusLabel: "Rich mode"
    )
}

private func fastBase(_ p: DocumentProfile) -> Policy {
    Policy(
        tier: .fast,
        capabilities: .fastDefaults,
        viewMode: .text,
        render: RenderPolicy(softWrap: false, showInvisibles: false),
        highlight: .none,
        statusLabel: "Fast mode"
    )
}

private func scanBase(_ p: DocumentProfile) -> Policy {
    Policy(
        tier: .scan,
        capabilities: .scanDefaults,
        viewMode: .text,
        render: RenderPolicy(softWrap: false, showInvisibles: false, charBudgetPerFrame: 8192),
        highlight: .none,
        statusLabel: "Scan mode"
    )
}

private func refine(base: Policy, profile p: DocumentProfile) -> Policy {
    var pol = base
    switch p.kind {
    case .log:
        pol.capabilities.insert(.levelColoring)
        pol.highlight = .levelColoring
        pol.statusLabel = "Fast mode — log, follow + level coloring"
        pol.viewMode = p.isGrowing ? .follow : .text
        // if pol.tier == .rich { pol.tier = .fast; pol.render.softWrap = false }
    case .csv:
        pol.capabilities.insert(.columnView)
        pol.statusLabel = appendSuffix(pol.statusLabel, "Column view — CSV")
    case .json, .xml:
        pol.capabilities.insert(.folding)
        pol.capabilities.insert(.validate)
        pol.statusLabel = appendSuffix(pol.statusLabel, "Folding + validate available")
        if pol.tier == .fast { pol.highlight = .visibleOnly }
    case .sqlDump:
        pol.capabilities.insert(.statementNav)
        pol.highlight = pol.tier == .rich ? .visibleOnly : .none
        pol.statusLabel = "Fast mode — SQL dump, statement nav"
        // Fast/viewport demotion for huge SQL dumps disabled per request (always rich now).
        // NOTE: EditorWindowController's rich-tier open path does an UNBOUNDED
        // `read(byteRange: 0..<byteLength)` + single-String decode — a multi-hundred-MB SQL
        // dump can silently fail to open a window at all (confirmed 2026-07-03, 221MB file).
        // if pol.tier == .rich { pol.tier = .fast; pol.render.softWrap = false }
    case .diff:
        pol.capabilities.insert(.hunkColoring)
        pol.highlight = .hunkColoring
        pol.statusLabel = appendSuffix(pol.statusLabel, "Diff — hunk coloring")
    default:
        break
    }
    if p.isGrowing {
        pol.capabilities.insert(.tailFollow)
        pol.viewMode = .follow
        pol.statusLabel = appendSuffix(pol.statusLabel, "Following — tailing")
    }
    if !p.isWritable {
        pol.capabilities.remove(.editChrome)
        pol.capabilities.remove(.multiCursor)
        pol.capabilities.remove(.autoIndent)
        pol.capabilities.remove(.fullUndo)
        pol.statusLabel = appendSuffix(pol.statusLabel, "Read-only")
    }
    if p.isSlowVolume {
        pol.statusLabel = appendSuffix(pol.statusLabel, "Loading async (slow volume)")
    }
    if p.isGenerated {
        pol.capabilities.remove(.editChrome)
        pol.statusLabel = appendSuffix(pol.statusLabel, "Generated — read-mostly")
    }
    return pol
}

private func appendSuffix(_ base: String, _ suffix: String) -> String {
    base.isEmpty ? suffix : "\(base) — \(suffix)"
}
