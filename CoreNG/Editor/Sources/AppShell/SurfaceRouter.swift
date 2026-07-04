import ProfileKit

public enum SurfaceRouter {
    public static func kind(for policy: Policy) -> SurfaceKind {
        if policy.viewMode == .image { return .image }
        switch policy.tier {
        case .rich: return .rich
        case .fast, .scan: return .viewport
        case .huge: return .hugeText
        }
    }
}
