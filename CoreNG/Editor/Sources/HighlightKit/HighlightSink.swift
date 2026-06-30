/// Receiver of highlight updates. Typically the text view or its coordinator.
///
/// `apply(spans:theme:)` is called on the main actor so UI updates are safe.
public protocol HighlightSink: AnyObject, Sendable {
    @MainActor func apply(spans: [HighlightSpan], theme: Theme)
}
