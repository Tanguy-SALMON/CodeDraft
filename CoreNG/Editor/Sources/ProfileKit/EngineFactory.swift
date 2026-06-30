import BufferKit

public func makeEngine(buffer: DocumentBuffer, profile: DocumentProfile) -> any EditorEngine {
    let policy = resolvePolicy(for: profile)
    switch policy.tier {
    case .rich: return RichEngine(buffer: buffer, policy: policy)
    case .fast: return FastEngine(buffer: buffer, policy: policy)
    case .scan: return ScanEngine(buffer: buffer, policy: policy)
    }
}

public func makeEngine(forcingRich buffer: DocumentBuffer, profile: DocumentProfile) -> any EditorEngine {
    var policy = resolvePolicy(for: profile)
    policy.tier = .rich
    policy.capabilities = policy.capabilities.union(.richDefaults)
    policy.render.softWrap = true
    policy.statusLabel += " (forced Rich by user)"
    return RichEngine(buffer: buffer, policy: policy)
}
