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
    if p.byteCount >= 1_000_000_000 {
        return refine(base: scanBase(p), profile: p)
    }
    // Route to the streaming tier on size OR very high line count: a million-line
    // file is "large" even when its bytes are modest (NSTextView chokes on the line
    // count). estimatedLines = byteCount / avg line length (incl. newline).
    let estimatedLines = p.byteCount / max(p.avgLineLength, 1)
    if p.byteCount >= 50_000_000 || p.kind == .log || estimatedLines >= 200_000 {
        return refine(base: fastBase(p), profile: p)
    }
    return refine(base: richBase(p), profile: p)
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
        if pol.tier == .rich { pol.tier = .fast; pol.render.softWrap = false }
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
        // Forced to fast/viewport regardless of size: EditorWindowController's rich-tier open
        // path does an UNBOUNDED `read(byteRange: 0..<byteLength)` + single-String decode,
        // documented there as "Bounded read — only for files that resolve to rich tier
        // (small)" — an invariant, not a suggestion. SQL dumps are routinely hundreds of MB;
        // letting one reach rich tier hands RichTextSurface (NSTextView/TextKit) a
        // quarter-billion-character String, which silently fails to produce a window at all
        // (AppKit's exception handler swallows whatever throws — no crash, no error shown,
        // the file just never opens). Confirmed empirically 2026-07-03 with a real 221MB dump.
        if pol.tier == .rich { pol.tier = .fast; pol.render.softWrap = false }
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
